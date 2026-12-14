#!/usr/bin/env perl
use strict;
use warnings;
use FindBin;
use File::Temp qw(tempdir);
use Cwd qw(abs_path);
use JSON::PP;
use Test::More;
use Time::HiRes qw(sleep);

my $cli = abs_path("$FindBin::Bin/../bin/servitor");
my $dir = tempdir(CLEANUP=>1);
END { chdir '/' }
chdir $dir or die $!;
local $ENV{PATH} = "$dir:$ENV{PATH}";
local $ENV{XDG_STATE_HOME} = "$dir/state";
delete @ENV{qw(SERVITOR_GENERATION SERVITOR_COUNTDOWN SERVITOR_WORKER SERVITOR_CODEX_FALLBACK)};
sub put {
    open my $fh,'>',$_[0] or die $!;
    print {$fh} $_[1];
    close $fh or die $!;
}
sub script { put(@_); chmod 0700,$_[0] or die $! }
sub read_file { open my $fh,'<',$_[0] or die $!; local $/; scalar <$fh> }
sub query {
    open my $pipe,'-|',$cli,'resource',@_ or die $!;
    local $/;
    my $data = <$pipe>;
    close $pipe or die "@_ failed";
    return decode_json($data);
}
sub schedule {
    my ($provider,$mode,$id) = @_;
    local $ENV{MODE} = $mode;
    local $ENV{SERVITOR_ALPHA_FALLBACK} = 'beta' if $mode eq 'fallback';
    return system($cli,qw(schedule --provider),$provider,qw(--prompt example --generation 1 --countdown 0),
        (defined $id ? ('--shadow-authorization-id',$id) : ())) == 0;
}
mkdir '.servitor';
mkdir '.servitor/providers';
script('at',"#!/bin/sh\nexec /bin/sh\n");
script('sleep',"#!/bin/sh\nexit 0\n");
script('codex',<<'SH');
#!/bin/sh
echo '{"type":"turn.completed","usage":{"input_tokens":11,"cached_input_tokens":4,"output_tokens":3}}'
echo '{"type":"turn.completed","usage":{"input_tokens":2,"cached_input_tokens":0,"output_tokens":1}}'
SH
for my $provider (qw(alpha beta)) {
    script(".servitor/providers/$provider",<<'SH');
#!/bin/sh
set -eu
echo "$SERVITOR_RUN_ID $SERVITOR_ATTEMPT_ID $SERVITOR_RESOURCE_ID" >> calls
case "$MODE" in
  invalid) echo '{"credits":-5}' > "$SERVITOR_USAGE_FILE"; exit 0 ;;
  missing) exit 0 ;;
  partial) echo '{"tokens":7}' > "$SERVITOR_USAGE_FILE"; exit 0 ;;
  hold) touch started; while ! test -f release; do /bin/sleep .05; done ;;
esac
echo '{"credits":3}' > "$SERVITOR_USAGE_FILE"
case "$MODE:$SERVITOR_WORKER" in
  fallback:*/alpha)
    echo 'primary failure'
    ln -f "$(dirname "$SERVITOR_USAGE_FILE")/output" primary-output
    exit 42 ;;
  retry:*) if ! test -e retried; then touch retried; exit 75; fi ;;
esac
exit 0
SH
}
sub configure {
    my ($name,%rules) = @_;
    put('.servitor/resources.json',encode_json({version=>1,resources=>{$name=>\%rules},
        providers=>{alpha=>$name,beta=>$name,codex=>$name,'codex-sol-low'=>$name}}));
}
configure('plan',limits=>{credits=>6});
ok(schedule('alpha','fallback'),'fallback succeeds');
my ($run) = split ' ',read_file('calls');
my $usage = query('usage','--run',$run);
is_deeply([map { $_->{provider} } @{$usage->{entries}}],[qw(alpha beta)],'both attempts attributed');
is($usage->{resources}{plan}{used}{credits},6,'failed attempt counts toward run');
is(query('list')->{used}{credits},6,'shared usage');
my $calls = read_file('calls');
ok(!schedule('beta','ok'),'limit stops next entry');
is(read_file('calls'),$calls,'no new call');
put('.servitor/resources.json',encode_json({version=>1,resources=>{one=>{},two=>{}},
    providers=>{alpha=>'one',beta=>'two'}}));
ok(schedule('alpha','fallback'),'independent fallback pool');
my @lines = split /\n/,read_file('calls');
my ($split_run) = split ' ',$lines[-1];
my $split = query('usage','--run',$split_run);
is_deeply([map { $split->{resources}{$_}{used}{credits} } qw(one two)],[3,3],
    'units from independent accounts stay separate');
configure('retry',max_attempts=>1);
ok(!schedule('alpha','retry'),'retry checks attempt cap');
is(query('list')->{attempts},1,'retry refused before launch');
configure('stopped',paused=>JSON::PP::true);
ok(!schedule('beta','ok'),'paused');
my $first = query('usage')->{refusals}[-1];
is_deeply([@$first{qw(provider resource previous_attempt reasons)}],
    ['beta','stopped',undef,[{code=>'paused'}]],'first refusal has no previous attempt');
is_deeply(query('usage','--run',$first->{run})->{entries},[],'refusal creates no attempt');
configure('last-credit',limits=>{credits=>3});
ok(!schedule('alpha','fallback'),'primary fails and exhausts the shared pool before fallback');
my ($denied_run,$primary) = split ' ',(split /\n/,read_file('calls'))[-1];
my $denied = query('usage','--run',$denied_run);
is(scalar @{$denied->{entries}},1,'only the primary entered');
is(scalar @{$denied->{refusals}},1,'one denied fallback');
my $fallback = $denied->{refusals}[0];
is_deeply([@$fallback{qw(provider resource previous_attempt reasons)}],
    ['beta','last-credit',$primary,[{code=>'limit',unit=>'credits'}]],'fallback points to failed primary');
isnt($fallback->{entry},$primary,'distinct decision identity');
is(read_file('primary-output'),"primary failure\n",'denied fallback did not truncate failure evidence');
configure('codex-plan',limits=>{input_tokens=>14});
ok(schedule('codex','ok'),'codex events');
is_deeply(query('list')->{used},{input_tokens=>13,cached_input_tokens=>4,output_tokens=>4},'token categories summed separately');

ok(schedule('codex-sol-low','ok'),'another configuration shares the remaining allowance');
is(query('list')->{used}{input_tokens},26,'overshoot recorded in full');
ok(!schedule('codex','ok'),'next attempt blocked after overshoot');
configure('worktree',max_attempts=>1);
mkdir 'task';
{
    local $ENV{SERVITOR_PROVIDER_WORKSPACE} = "$dir/task";
    local $ENV{SERVITOR_PROVIDER_PROJECT} = $dir;
    chdir 'task' or die $!;
    ok(schedule('alpha','ok'),'task uses original project mapping');
    chdir $dir or die $!;
}
is(query('list')->{used}{credits},3,'usage charged to owning project');
ok(!schedule('beta','ok'),'shared cap enforced in project root');
put('.servitor/resources.json','{"version":1,"resources":{},"providers":{"alpha":"missing"}}');
ok(!schedule('alpha','ok'),'invalid mapping cannot silently bypass a control');

for my $mode (qw(missing invalid partial)) {
    configure($mode,limits=>{credits=>10});
    ok(schedule('alpha',$mode),"$mode does not invalidate provider result");
    like(query('list')->{blocked}[0],qr/unknown credits/,'absent counter is unknown');
    ok(!schedule('beta','ok'),'unknown limited usage stops another provider');
    my @ids = split /\n/,read_file('calls');
    my (undef,$attempt) = split ' ',$ids[-1];
    put('actual','{"credits":2}');
    is(query('reconcile',$attempt,'--file','actual')->{metrics}{credits},2,'explicit correction');
    ok(system($cli,'resource','reconcile',$attempt,'--file','actual') != 0,'cannot overwrite existing metric');
    ok(schedule('beta','ok'),'reconciled budget permits work');
}
sub auth {
    open my $pipe,'-|',$cli,'authorization',@_ or die $!;
    my $receipt=decode_json(scalar <$pipe>);
    close $pipe or die "@_ failed";
    return $receipt;
}
sub trial {
    put('trial',encode_json({operation_id=>$_[0],objective=>'Trial',
        allocations=>[{resource=>'shared',unit=>'credits',amount=>5}]}));
    return auth(qw(create --file trial))->{authorization_id};
}
sub balance { auth('balance','--id',$_[0])->{resources}{shared} }
my ($a,$b)=map { trial($_) } qw(a b);
configure('shared',max_parallel=>1);
my $pid = fork // die $!;
if (!$pid) { exit(schedule('alpha','hold',$a) ? 0 : 1) }
for (1..200) { last if -f 'started'; sleep .025 }
ok(-f 'started','first entered');
is(query('list')->{pending},1,'visible pending slot');
my @calls = split /\n/,read_file('calls');
my (undef,$active) = split ' ',$calls[-1];
ok(system($cli,'resource','reconcile',$active,'--file','actual') != 0,'cannot release live reservation');
is(balance($a)->{pending},1,'pending attempt visible to A');
is(balance($a)->{units}{credits}{remaining},undef,'pending leaves final balance uncertain');
ok(!schedule('beta','ok',$b),'B shares the same resource slot');
is(balance($b)->{attempts},0,'refusal does not debit B');
put('release','');
waitpid($pid,0);
is($?,0,'first finished');
is(query('list')->{pending},0,'slot released');
is(balance($a)->{units}{credits}{remaining},2,'A paid for one invocation');
my $entry=auth('launches','--id',$a);
is_deeply([@$entry{qw(resource usage_state metrics)}],['shared','reported',{credits=>3}],'attempt shows recorded pool and counters');
is(balance($b)->{units}{credits}{remaining},5,'B retains its own grant');
ok(schedule('alpha','fallback',$b),'B can now enter and fall back');
my $used=balance($b)->{units}{credits};
is_deeply([@$used{qw(reported remaining overrun reports)}],[6,0,1,2],'failed and fallback attempts count once');
ok(schedule('alpha','partial',$b),'shadow overrun does not prevent dispatch');
my $partial=balance($b);
is($partial->{units}{credits}{unknown},1,'missing counter is unknown');
is($partial->{units}{credits}{remaining},undef,'unknown is not zero');
is($partial->{units}{tokens}{reported},7,'extra provider units visible without a grant');
is($partial->{units}{tokens}{unknown},2,'other attempts lack this unit');
is_deeply(auth('balance','--id',$b)->{unmetered_attempts},[],'metered attempts excluded from unmapped list');
my (undef,$late)=split ' ',(split /\n/,read_file('calls'))[-1];
auth('close','--id',$b,qw(--expected 1 --operation-id retire));
configure('remapped');
put('late-zero','{"credits":0}');
query('reconcile',$late,'--file','late-zero');
my $settled=balance($b);
is($settled->{reconciled},1,'late report follows original resource after closure');
is($settled->{units}{credits}{unknown},0,'known zero resolves uncertainty');
is($settled->{units}{credits}{reported},6,'no duplicate debit');
is(balance($a)->{units}{credits}{remaining},2,'other Run unaffected');
ok(schedule('beta','missing',$a),'missing report retains successful result');
is(auth('balance','--id',$a)->{resources}{remapped}{attempts},1,'unallocated resource usage recorded');
auth('increase','--id',$a,qw(--expected 1 --operation-id add --resource remapped --unit credits --amount 7));
is(auth('balance','--id',$a)->{resources}{remapped}{units}{credits}{unknown},1,
    'new allocation accounts for earlier missing report');
configure('interrupted',limits=>{credits=>100});
# Simulate a scheduler that died after admission but before settlement.
my $owner = fork // die $!;
if (!$owner) {
    open STDOUT,'>','reserved' or die $!;
    exec $^X,"$FindBin::Bin/../lib/resource",'_begin',$dir,'alpha','lost-run','lost-attempt',$$;
    die $!;
}
waitpid($owner,0);
is($?,0,'reservation recorded');
is(query('list')->{interrupted},1,'owner disappeared');
ok(!schedule('beta','ok'),'unresolved reservation blocks a metered budget');
is(query('reconcile','lost-attempt','--file','actual')->{metrics}{credits},2,'settle interrupted reservation');
is(query('list')->{pending},0,'settled reservation released');
mkdir 'other';
chdir 'other' or die $!;
mkdir '.servitor';
configure('shared',max_parallel=>1);
is(query('list')->{attempts},0,'separate projects can reuse names');
is_deeply(query('usage','--run',$run)->{entries},[],'cannot query another project by run id');
is_deeply(query('usage','--run',$denied_run)->{refusals},[],'refusals scoped to project');
done_testing;
