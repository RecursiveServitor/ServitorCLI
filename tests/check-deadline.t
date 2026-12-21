#!/usr/bin/env perl
use strict;
use warnings;
use File::Temp qw(tempdir);
use FindBin;
use lib "$FindBin::Bin/../lib";
use Test::More;
use JSON::PP;
use ExecutorProfiles ();
use Runs ();
use WorkflowDispatch ();
use WorkflowRecovery ();

my $root = tempdir(CLEANUP=>1);
local $ENV{SERVITOR_READ_ONLY} = 1;
delete $ENV{SERVITOR_RECOVERY};
my $request = {launch_id=>'example',executor_route=>{profile=>'default',provider=>'test'},
    executor_plan=>[{provider=>'test'}],delivery_check=>{attempt_timeout_seconds=>1}};
sub dispatch_plan {
    my ($launch,$provider) = @_;
    open my $out,'>',"$root/request" or die $!;
    print {$out} encode_json($request);
    close $out or die $!;
    my ($route,$plan) = split /\n/,ExecutorProfiles::request_route("$root/request",$launch//'example',$provider//'test',1);
    return decode_json($plan);
}
is(dispatch_plan()->{attempt_timeout_seconds},1,'deadline pinned with executor alternatives');
{
    local $ENV{SERVITOR_READ_ONLY}=0;
    ok(!eval { dispatch_plan() },'writable invocation cannot use the deadline');
}
{
    local $request->{task}='occupied';
    ok(!eval { dispatch_plan() },'workspace excluded');
}
$request->{provider} = 'test';
$request->{source_attempt} = 'old';
$request->{replacement} = {to=>'new',provider=>'alternate'};
WorkflowDispatch::reassign($request,undef);
my $policy = dispatch_plan('new','alternate');
is($policy->{attempt_timeout_seconds},1,'alternate provider inherits the bound deadline');
is_deeply($policy->{routes},[{provider=>'alternate'}],'retire previous provider alternatives');
ok(!exists $request->{source_attempt},'retire previous session');
{
    local $request->{executor_plan};
    delete $request->{executor_plan};
    ok(!eval { dispatch_plan('new','alternate') },'never launch a timed verifier without its policy');
}
delete $request->{delivery_check};
ok(!exists(dispatch_plan('new','alternate')->{attempt_timeout_seconds}),'no deadline inferred from elapsed time');

my $plain = {executor_profile=>'default',recovery=>{read_only=>JSON::PP::true}};
ok(!ExecutorProfiles::read_only_deadline($plain),'untimed by default');
my $stage = {%$plain,project_attempt_timeout_seconds=>10};
is_deeply(ExecutorProfiles::read_only_deadline($stage),{attempt_timeout_seconds=>10,timeout_retries=>0},
    'ceiling alone grants no extra attempts');
ok(!ExecutorProfiles::read_only_deadline($stage,{id=>'work'}),'no inherited deadline on workspace visits');
for my $excluded ({delivery_check=>{}},{recovery=>{read_only=>JSON::PP::false}},
        {recovery=>{read_only=>JSON::PP::true,verify=>'check'}},{executor_profile=>undef,provider=>'test'}) {
    ok(!ExecutorProfiles::read_only_deadline({%$stage,%$excluded}),'ineligible visits stay untimed');
}
my $timed = {%$stage,recovery=>{%{$stage->{recovery}},attempt_timeout_seconds=>4,timeout_retries=>2}};
my $limit = ExecutorProfiles::read_only_deadline($timed);
is_deeply($limit,{attempt_timeout_seconds=>4,timeout_retries=>2},'local deadline can shorten the ceiling');
for my $bad (undef,1.5,-1,'2',{},JSON::PP::true) {
    local $timed->{recovery}{timeout_retries} = $bad;
    ok(!eval { ExecutorProfiles::read_only_deadline($timed) },'strict integer retry count');
}
for my $bad ({delivery_check=>{}},{executor_profile=>undef},{effect=>{}},{job=>{}}) {
    ok(!eval { ExecutorProfiles::read_only_deadline({%$timed,%$bad}) },'explicit deadline on excluded stage rejected');
}
ok(!eval { ExecutorProfiles::read_only_deadline($timed,{id=>'work'}) },'workspace visit rejects explicit deadline');
{
    local $timed->{recovery}{verify} = 'check';
    ok(!eval { ExecutorProfiles::read_only_deadline($timed) },'explicit recovery verifier excluded');
}
{
    local $timed->{recovery}{read_only} = JSON::PP::false;
    ok(!eval { ExecutorProfiles::read_only_deadline($timed) },'no deadline on writable stages');
}
$request->{read_only_deadline} = $limit;
$request->{replacement} = {to=>'third',provider=>'another'};
WorkflowDispatch::reassign($request,undef);
is(dispatch_plan('third','another')->{attempt_timeout_seconds},4,'read-only deadline survives reassignment');
my $data = {%$request,scheduled=>1,attempt_id=>'one',recovery_policy=>$timed->{recovery}};
my $expired = {attempt_id=>'one',run_id=>'third',ended_at=>7,exit_status=>124,timed_out_after_seconds=>4};
is(WorkflowRecovery::timed_out($data,'failed',$expired),4,'specific failed attempt matches');
ok(!WorkflowRecovery::timed_out($data,'stopped',$expired),'operator stop takes precedence');
for my $mismatch ({ended_at=>undef},{attempt_id=>'two'},{run_id=>'other'},{timed_out_after_seconds=>5}) {
    ok(!WorkflowRecovery::timed_out($data,'failed',{%$expired,%$mismatch}),'mismatched timeout cannot trigger retry');
}
{
    my $review = {%$data,delivery_check=>{attempt_timeout_seconds=>4,timeout_retries=>1}};
    delete $review->{read_only_deadline};
    is(WorkflowRecovery::timed_out($review,'failed',$expired),4,'confirmed verification timeout');
    ok(!WorkflowRecovery::timed_out($review,'stopped',$expired),'a stopped review cannot consume a repeat');
    my %exit_only = %$expired;
    delete $exit_only{timed_out_after_seconds};
    ok(!WorkflowRecovery::timed_out($review,'failed',\%exit_only),'exit 124 alone is insufficient');
}
$data->{source_attempt} = 'interrupted';
$data->{failure} = {timed_out_after_seconds=>4};
WorkflowDispatch::restart($data,'fresh');
ok(!exists $data->{source_attempt},'discard previously selected session on timeout');

my $marker = "$root/marker";
my $worker = "$root/adapter";
sub run {
    my ($script) = @_;
    open my $out,'>',$worker or die $!;
    print {$out} "#!/bin/sh\n$script\n";
    close $out or die $!;
    chmod 0700,$worker or die $!;
    return system($^X,"$FindBin::Bin/../lib/check-deadline",1,$marker,$worker) >> 8;
}
is(run('exit 0'),0,'ordinary adapter exit');
is(run('exit 124'),124,'preserve provider status');
ok(!-e $marker,'a matching provider code alone cannot establish timeout');
is(run("sleep 30 & echo \$! > '$root/child'; wait"),124,'overdue adapter interrupted');
ok(-f $marker,'deadline recorded separately');
open my $child,'<',"$root/child" or die $!;
chomp(my $pid=<$child>);
for (1..100) { last unless Runs::identity($pid); select undef,undef,undef,.01 }
ok(!Runs::identity($pid),'provider process group stopped');
done_testing;
