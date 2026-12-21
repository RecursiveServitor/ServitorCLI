#!/usr/bin/env perl
use strict;
use warnings;
use File::Temp qw(tempdir);
use FindBin;
use lib "$FindBin::Bin/../lib","$FindBin::Bin";
use JSON::PP;
use Test::More;
use Time::HiRes qw(sleep);
use ProjectFixture;
use ResourceConfig ();

my $dir = tempdir(CLEANUP=>1);
END { chdir '/' }
delete @ENV{grep { /^(?:SERVITOR|GIT)_/ } keys %ENV};
local $ENV{XDG_STATE_HOME} = "$dir/state";
local $ENV{XDG_CONFIG_HOME} = "$dir/config";
local $ENV{PATH} = "$dir:$ENV{PATH}";
local $ENV{FIXTURE} = $dir;
chdir $dir or die $!;
# Run real scheduled jobs asynchronously, without depending on the host atd.
put('at',<<'AT',1);
#!/bin/sh
set -eu
file=$(mktemp "$FIXTURE/job.XXXXXX")
cat > "$file"
(sh "$file"; rm -f "$file") </dev/null >>"$FIXTURE/jobs.log" 2>&1 &
echo 'job 1 at now' >&2
AT
put('atq',"#!/bin/sh\necho '1 now'\n",1);
put('scripted',<<'PROVIDER',1);
#!/usr/bin/env perl
use strict;
use warnings;
use JSON::PP;
my $root = $ENV{FIXTURE};
open my $in,'<',$ENV{SERVITOR_EXECUTOR_REQUEST} or die $!;
my $r = do { local $/; decode_json(<$in>) };
my $answer;
if ($r->{visit} eq 'design') {
    die unless $ENV{SERVITOR_READ_ONLY} && $r->{read_only_deadline}{attempt_timeout_seconds} == 8;
    if (!-e "$root/resume") {
        open my $pid,'>',"$root/stalled" or die $!;
        print {$pid} "$$\n";
        close $pid or die $!;
        sleep 90; # no result or usage report before the supervisor stops us
        die "deadline missed";
    }
    $answer = {outcome=>'ready',refs=>{plan=>encode_json({selections=>['implementation'],rationale=>'Write and review.'})}};
} elsif ($r->{instance} eq 'second') {
    open my $pid,'<',"$root/stalled" or die $!;
    chomp(my $other=<$pid>);
    die "no concurrent Setup" unless kill 0,$other;
    $answer = {outcome=>'ask',refs=>{intent=>'Another guide',basis=>'New brief',question=>'Which audience?'}};
} elsif ($r->{visit} eq 'draft') {
    $answer = {outcome=>'propose',refs=>{draft=>'Write a field guide.'}};
} else {
    $answer = {outcome=>'ready',refs=>{intent=>'Field guide',basis=>'Brief',deliverables=>'Guide',
        authority=>'{"version":1,"decisions":[],"technical":[]}',contracts=>'{"version":1,"entities":[],"retired":[]}'}};
}
open my $usage,'>',$ENV{SERVITOR_USAGE_FILE} or die $!;
print {$usage} '{"credits":1}';
close $usage or die $!;
open my $out,'>',$ENV{SERVITOR_RESULT_FILE} or die $!;
print {$out} encode_json($answer);
PROVIDER

sub brief {
    my ($id) = @_;
    put('brief',{id=>$id,title=>$id,brief=>"Write the $id guide"});
    return one(qw(project brief --file brief))->{authorization_id};
}
sub balance { one(qw(authorization balance --id),$_[0])->{resources}{subscription} }

my $init = one(qw(init --provider scripted --executable scripted --subscription
    --setup-timeout-seconds 8 --setup-timeout-retries 1));
is_deeply($init->{setup_recovery},{attempt_timeout_seconds=>8,timeout_retries=>1},'timed starter installed');
my $registry = ResourceConfig::read_object('.servitor/workflows.json');
$registry->{workflows}{implementation} = '.servitor/examples/draft-review.json';
put('.servitor/workflows.json',$registry);
my $first = brief('first');
my $writer = until_event('successor_started')->{detail};
until_event('decision_requested');
my $q = one(qw(workflow decision list --id),$writer,'--open');
put('answer',{expected=>$q->{visit},subject=>$q->{request}{subject},operation_id=>'accepted',choice=>'approve'});
one(qw(workflow decision respond --id),$q->{id},qw(--file answer));
my $setup = until_event('subscription_started')->{instance};
my $action = until_event('launch_dispatched')->{action};
for (1..200) { last if -s 'stalled'; sleep .025 }
ok(-s 'stalled','Setup provider entered');
my $second = brief('second');
isnt($second,$first,'separate Project Runs');
until_event('decision_requested');
is(one(qw(workflow decision list --id second --open))->{request}{preview},"Another guide\n\nNew brief",
    'second interview requested clarification while Setup was running');
is(balance($second)->{attempts},1,'second Run pays only for its interview');

is(until_event('timeout_retry')->{action},$action,'automatic retry of first action');
my $event = until_event('timeout_exhausted');
is($event->{action},$action,'bounded retries');
my $failed = one(qw(action show),$action);
is($failed->{instance},$setup,'same Setup visit');
is($failed->{data}{usage_state},'missing','latest timeout has unknown usage');
is($failed->{data}{previous_attempts}[0]{usage_state},'missing','first timeout has unknown usage');
my $retry = $failed->{retry};
is_deeply($event->{retry},$retry,'controller prints the same retry');
is($retry->{attempt},$failed->{data}{launch_id},'retry token is the launch');
isnt($retry->{attempt},$failed->{data}{attempt_id},'provider attempt is distinct');
is_deeply(one(qw(action list --state failed))->{retry},$retry,'list offers the same retry');
my ($blocked) = grep { $_->{id} eq $action } @{one('status')->{actions}};
is_deeply($blocked->{retry},$retry,'status offers the same retry');
is_deeply(one(qw(trace --instance),$setup)->{visits}[0]{retry},$retry,'trace agrees');
like($retry->{command},qr/^servitor action retry --id $action --expected 0 --attempt $retry->{attempt} --operation-id [a-f0-9-]{36}$/,'copyable command');
put('resume','yes');
my (undef,@args) = split / /,$retry->{command};
my $receipt = one(@args);
is_deeply(one(@args),$receipt,'replay returns the original receipt');
ok(!one(qw(action show),$action)->{retry},'no command while retry pending');
until_event('selection_receipt');
until_event('selection_activated');
until_event('transition_receipt');
my $head = one(qw(workflow instance show --id),$setup);
is($head->{state},'ready','Setup completed');
is($head->{refs}{approval},$q->{id},'original approval');
is($head->{authorization_id},$first,'original Run');
my $done = one(qw(action show),$action);
ok(!$done->{retry},'no command after transition');
is_deeply([map { $_->{usage_state} } @{$done->{data}{previous_attempts}}],[qw(missing missing)],
    'success preserves both gaps');
my $pool = balance($first);
is($pool->{attempts},5,'two authoring calls and three Setup calls');
is($pool->{pending},0,'no pending attempts');
is($pool->{units}{credits}{unknown},2,'two missing reports remain unknown');
is($pool->{units}{credits}{reported},3,'only successful reports counted');
put('late-report',{credits=>2});
one(qw(resource reconcile),$done->{data}{previous_attempts}[0]{attempt_id},qw(--file late-report));
my $updated = one(qw(action show),$action)->{data}{previous_attempts};
is_deeply([map { $_->{usage_state} } @$updated],[qw(reconciled missing)],'late report updates only its attempt');
is(balance($first)->{units}{credits}{unknown},1,'one unknown remains after reconciliation');
done_testing;
