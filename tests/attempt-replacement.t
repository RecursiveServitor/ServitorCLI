#!/usr/bin/env perl
use strict;
use warnings;
use FindBin;
use lib "$FindBin::Bin/../lib";
use Test::More;
use WorkflowDispatch ();
use WorkflowRecovery ();

sub attempt {
    return {launch_id=>'old',queue_id=>'Q',execution_id=>'E',submission_key=>'K',
        work=>{ref=>'work:1'},task=>'T',role_binding=>{digest=>'role'},policy_digest=>'P',
        run_id=>'run',attempt_id=>'attempt',provider=>'p',actual_provider=>'fallback',
        source_attempt=>'session',retry_token=>'stale',retry_receipts=>{operation=>'receipt'},
        workspace_gate=>'old-dir',control_project=>'project',request=>{launch_id=>'old'},spawned_at=>10};
}

my $d = attempt();
$d->{workspace_revision} = 'checkpoint';
$d->{failure} = {reason=>'failed',checkpoint=>'checkpoint'};
$d->{result} = {outcome=>'executor_error'};
$d->{evidence} = 'prior';
$d->{recovery} = {id=>'investigation'};
my $action = {id=>'action',data=>$d};
my $plan = WorkflowDispatch::retirement($action,1);
is_deeply($plan->{queue},[qw(fail --id Q --token old --reason failed)],'retire with the outgoing token');
is_deeply($plan->{telos},[qw(execution update --id E --queue-id Q --run-id run --provider fallback --status failed)],
    'close the actual outgoing execution');
is_deeply(WorkflowDispatch::retirement($action,0),{telos=>$plan->{telos}},'lost claim cannot fail a new owner');
is_deeply(WorkflowDispatch::retirement({data=>{}},0),{},'no queue work before handoff');

WorkflowDispatch::restart($d,'new','other');
is_deeply([@$d{qw(launch_id execution_id provider required_workspace_revision)}],
    [qw(new new other checkpoint)],'restart pins checkpoint and issues a new execution');
is_deeply([@{$d->{previous_attempts}[0]}{qw(launch_id provider actual_provider workspace_revision evidence)}],
    [qw(old p fallback checkpoint prior)],'prior evidence retains its original identities');
is($d->{investigations}[0]{id},'investigation','investigation archived');
for my $key (qw(queue_id submission_key source_attempt workspace_gate control_project failure result evidence
    workspace_revision recovery run_id attempt_id actual_provider request spawned_at retry_token)) {
    ok(!exists $d->{$key},"restart clears $key");
}
is($d->{retry_receipts}{operation},'receipt','replay identity preserved');
is($d->{role_binding}{digest},'role','role pin preserved');
is($d->{policy_digest},'P','policy pin preserved');

my $transfer = attempt();
$transfer->{replacement} = {from=>'old',to=>'next',provider=>'other'};
WorkflowDispatch::reassign($transfer,'next-dir');
is_deeply([@$transfer{qw(launch_id execution_id queue_id submission_key workspace_gate control_project provider)}],
    [qw(next E Q K next-dir project other)],'reassign transfers claim and keeps current workspace');
is($transfer->{reassignments}[0]{from},'old','reassignment replay retains old token');
is(WorkflowRecovery::descriptor({%$action,state=>'launch_requested',sequence=>1,blocker=>'blocked',data=>$transfer},1)->{attempt},
    'next','retry descriptor cannot resurrect a pre-transfer retry token');
for my $key (qw(source_attempt run_id attempt_id actual_provider request spawned_at replacement)) {
    ok(!exists $transfer->{$key},"reassignment clears $key");
}
my $local = attempt();
$local->{replacement} = {from=>'old',to=>'local',executor=>'path',executor_digest=>'digest'};
WorkflowDispatch::reassign($local,'local-dir');
is_deeply([@$local{qw(executor executor_digest)}],[qw(path digest)],'local executor and pin change together');
my $effect = {launch_id=>'first',effect=>{operation_id=>'stable'},reserved=>1,failure=>{reason=>'absent'}};
WorkflowDispatch::restart($effect,'second');
is($effect->{effect}{operation_id},'stable','retry preserves external effect identity');
ok($effect->{reserved},'retry retains publication reservation');
my $failed = {id=>'20261221-aabb-4fee-8123-123456789abc',sequence=>3,state=>'failed',
    data=>{launch_id=>'20261221-aabb-4fee-8123-123456789abd',retry_token=>'20261221-aabb-4fee-8123-123456789abe'}};
my $command = WorkflowRecovery::descriptor($failed,1)->{command};
like($command,qr/--expected 3 --attempt $failed->{data}{retry_token} /,'current retry token takes priority');
ok(!exists WorkflowRecovery::descriptor($failed,0)->{command},'no command for an ended visit');
ok(!exists WorkflowRecovery::descriptor({%$failed,state=>'recovery_running'},1)->{command},'investigation still running');
delete $failed->{data}{retry_token};
isnt(WorkflowRecovery::descriptor($failed,1)->{command},$command,'replacement changes the retry command');
$failed->{data}{launch_id} .= ' && echo bad';
ok(!exists WorkflowRecovery::descriptor($failed,1)->{command},'only UUID arguments can enter a command');
done_testing();
