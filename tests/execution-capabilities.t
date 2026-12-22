#!/usr/bin/env perl
use strict;
use warnings;
use Cwd qw(abs_path);
use File::Path qw(make_path);
use File::Temp qw(tempdir);
use FindBin;
use lib "$FindBin::Bin/../lib";
use ExecutionCapabilities ();
use ProjectScope ();
use ProviderAdapter ();
use Runs ();
use JSON::PP;
use Test::More;

my $root = abs_path("$FindBin::Bin/..");
my $dir = tempdir(CLEANUP=>1);
local %ENV = (HOME=>$dir,PATH=>"$dir:/usr/bin:/bin",XDG_STATE_HOME=>"$dir/state");
chdir $dir or die $!;
END { chdir '/' }
make_path('shared/.git','shared/plain');
chdir 'shared/plain' or die $!;
is(Runs::project(),"$dir/shared/plain",'empty sandbox marker cannot capture another Project');
is(ProviderAdapter::project_root(),Runs::project(),'adapter discovery agrees on non-Git Project');
is(ProjectScope::key(),"dir:$dir/shared/plain",'non-Git Project keeps its original identity');
chdir $dir or die $!;
system(qw(git init -q)) == 0 or die;
chdir 'shared/plain' or die $!;
is(Runs::project(),$dir,'find genuine enclosing checkout beyond an empty marker');
is(ProviderAdapter::project_root(),$dir,'adapter discovery keeps the enclosing checkout');
chdir $dir or die $!;
system(qw(git -c user.name=test -c user.email=test@example.org commit -qm base --allow-empty)) == 0 or die;
system(qw(git worktree add -q --detach linked)) == 0 or die;
make_path('linked/sub');
chdir 'linked/sub' or die $!;
is(Runs::project(),"$dir/linked",'linked worktree remains its own Project root');
is(ProviderAdapter::project_root(),"$dir/linked",'adapter discovery recognizes the Git file');
ok(!ExecutionCapabilities::writable_checkout("$dir/linked"),'grant does not expand into shared Git metadata');
chdir $dir or die $!;
my @index = stat '.git/index';
make_path('.servitor/providers');

sub put {
    my ($path,$body) = @_;
    open my $f,'>:raw',$path or die $!;
    print {$f} ref($body) ? encode_json($body) : $body;
    close $f or die $!;
    chmod 0700,$path or die $!;
}
sub routes {
    put('.servitor/executors.json',{version=>1,executors=>{default=>{providers=>[@_]}}});
}
sub check {
    my ($ok,@args) = @_;
    open my $p,'-|',"$root/bin/servitor",qw(workflow check implementation),@args or die $!;
    my $report = decode_json(scalar <$p>);
    my $success = close $p;
    is(!!$success,!!$ok,'exit status') or diag explain $report;
    is(!!$report->{ok},!!$ok,'report status');
    return $report;
}
sub producer {
    my ($report) = @_;
    return (grep { $_->{stage} eq 'implement' } @{$report->{stages}})[0];
}

put('.servitor/workflows.json',{version=>1,workflows=>{implementation=>'flow.json'},
    installation=>{implementation=>{executor_profiles=>['default']}}});
put('.servitor/providers/custom',"#!/bin/sh\ntouch '$dir/launched'\nexit 1\n");
open my $f,'<',"$root/workflows/software-delivery.json" or die $!;
my $flow = decode_json(do { local $/; <$f> });
close $f;
my $states = $flow->{policy}{states};
put('flow.json',$flow);
routes({provider=>'custom'});
is(producer(check(1))->{capabilities}[0]{checks}{git_commit},'unverified',
    'legacy custom adapter remains usable for inferred Git delivery');
$states->{implement}{requires_capabilities} = [qw(git_commit browser)];
put('flow.json',$flow);
check(1,qw(--file flow.json));
$states->{implement}{git_write} = JSON::PP::true;
put('flow.json',$flow);
like(check(0,qw(--file flow.json))->{error},qr/git_write/,'generated workflow cannot grant itself access');
delete $states->{implement}{git_write};
$states->{implement}{requires_capabilities} = ['unknown'];
put('flow.json',$flow);
like(check(0,qw(--file flow.json))->{error},qr/execution capabilities/,'generated workflow must name known capabilities');
$states->{implement}{requires_capabilities} = [qw(git_commit browser)];
put('flow.json',$flow);
my $failed = check(0);
like($failed->{error},qr/declared git_commit/,'explicit Git requires a declaration');
like($failed->{error},qr/operator-granted named check/,'browser remedy');
routes({provider=>'custom',capabilities=>['git_commit']},{provider=>'custom',capabilities=>['browser']});
like(check(0)->{error},qr/browser unavailable/,'requirements cannot be split across alternatives');
routes({provider=>'custom',capabilities=>['browser']},
    {provider=>'custom',capabilities=>[qw(git_commit browser)],model=>'second'});
my $ready = producer(check(1));
is_deeply($ready->{capabilities}[1]{checks},{git_commit=>'declared',browser=>'declared'},'reports operator claims');
is($ready->{startup},'not_exercised','claims do not indicate startup');
my $binding = ExecutionCapabilities::preflight($flow->{policy},{state=>'implement',sequence=>0});
is_deeply($binding->{executor_plan},[{provider=>'custom',model=>'second'}],'pin only the complete route and strip metadata');
$states->{review}{requires_capabilities} = ['git_commit'];
put('flow.json',$flow);
like(check(0)->{error},qr/read-only stage/,'verifier may never gain write permission');
eval { ExecutionCapabilities::preflight($flow->{policy},{state=>'implement',sequence=>0}) };
like($@,qr/review.*read-only/,'future stage blocks delivery before first visit');
delete $states->{review}{requires_capabilities};
delete $states->{implement}{requires_capabilities};
put('flow.json',$flow);

for my $invalid (
    {provider=>'custom',capabilities=>[]},
    {provider=>'custom',capabilities=>[qw(browser browser)]},
    {provider=>'custom',capabilities=>['unknown']},
    {provider=>'custom',git_write=>JSON::PP::true},
    {provider=>'codex',git_write=>1},
    {provider=>'codex',capabilities=>['browser']},
) {
    routes($invalid);
    like(check(0)->{error},qr/capabilities|git_write|local Git probe/,'invalid grant rejected');
}
put('codex',<<'CODEX');
#!/bin/sh
if test "$1" != sandbox; then touch "$HOME/launched"; exit 1; fi
test "$PWD" != "$HOME" || exit 1
echo "$PWD" >> "$HOME/probes"
exit 0
CODEX
routes({provider=>'codex',git_write=>JSON::PP::true});
my $plain = ExecutorProfiles::bind('default');
ok(!exists $plain->{executor_route}{git_write} && !exists $plain->{executor_plan}[0]{git_write},
    'ordinary dispatch through writable profile gets no Git grant');
$states->{implement}{requires_capabilities} = ['browser'];
put('flow.json',$flow);
check(1,qw(--file flow.json));
ok(!-e 'probes','proposal validation does not start sandbox');
delete $states->{implement}{requires_capabilities};
put('flow.json',$flow);
like(check(0)->{error},qr/did not retain/,'sandbox exit zero alone cannot prove a commit');
open my $probes,'<','probes' or die $!;
my @paths = <$probes>;
chomp @paths;
is(scalar @paths,1,'one sandbox probe for the producer');
ok(!-e $paths[0],'disposable checkout removed');
ok(!-e 'probe','no Project probe file');
is_deeply([ (stat '.git/index')[1,7,9] ],[ @index[1,7,9] ],'Project index untouched');
ok(!-e 'launched','no adapter or model invocation');
routes({provider=>'agy'});
like(check(0)->{error},qr/explicit Git grant/,'agy does not silently enable writes');
SKIP: {
    skip 'requires setpriv with Landlock',5
        if system('setpriv','--no-new-privs','--landlock-access','fs:write-file,truncate','true');
    mkdir '.gemini' or die $!;
    routes({provider=>'agy',git_write=>JSON::PP::true});
    is(producer(check(1))->{capabilities}[0]{checks}{git_commit},'exercised','agy disposable commit');
    ExecutionCapabilities::annotate($flow->{policy},$flow->{definition});
    my $plan = ExecutionCapabilities::preflight($flow->{policy},{state=>'implement',sequence=>0});
    ok($plan->{executor_route}{git_write},'commit producer receives the grant');
    ok(!ExecutorProfiles::bind('default')->{executor_route}{git_write},'ordinary agy visit omits grant');
}
done_testing;
