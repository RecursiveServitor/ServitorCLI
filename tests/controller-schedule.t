#!/usr/bin/env perl
use strict;
use warnings;
use FindBin;
use lib "$FindBin::Bin/../lib";
use ControllerSchedule ();
use JSON::PP;
use Test::More;

my $json = JSON::PP->new->canonical;
my $snapshot = {now=>10,actions=>[
    {id=>'later',state=>'running',retry_at=>11},
    {id=>'due',state=>'preparation_blocked',retry_at=>10},
    {id=>'first',state=>'prepared'},
    {id=>'done',state=>'applied'},
    {id=>'older',state=>'running',retry_at=>7},
    {id=>'second',state=>'running'},
    {id=>'same',state=>'failed',retry_at=>10},
]};
is_deeply(ControllerSchedule::decide({now=>10,actions=>[
    {id=>'busy',state=>'prepared'},
    {id=>'waiting',state=>'effect_observing',retry_at=>11},
    {id=>'receipt',state=>'effect_observing',retry_at=>10},
]})->{immediate},[qw(receipt busy)],'due receipt checks progress under continuous load');
my $before = $json->encode($snapshot);
my $plan = ControllerSchedule::decide($snapshot);
is_deeply($plan,{immediate=>[qw(first second)],retries=>[qw(older due same)],fallback=>'waiting'},
    'deadline is inclusive, ties preserve observation order, future retries wait');
is_deeply(ControllerSchedule::decide($snapshot),$plan,'same observation replays exactly');
$plan->{immediate}[0] = 'changed';
is($json->encode($snapshot),$before,'proposals do not alias or modify observed rows');
is_deeply(ControllerSchedule::decide({now=>9,actions=>[$snapshot->{actions}[0]]}),
    {immediate=>[],retries=>[],fallback=>'waiting'},'a delayed retry alone prevents idle');
is(ControllerSchedule::decide({now=>10,actions=>[map { +{state=>$_} } qw(applied superseded recorded)]})->{fallback},
    'idle','settled actions do not keep the controller busy');
eval { ControllerSchedule::decide({actions=>[]}) };
like($@,qr/Missing scheduling time/,'no implicit wall clock');

# Exhaust the three-action schedules across a clock tick. Each due action
# appears exactly once. Advancing time must only append newly due retries.
my @states = (
    {state=>'recorded'}, {state=>'prepared'},
    (map { +{state=>'running',retry_at=>$_} } 9,10,11,12),
);
my @errors;
for my $case (0..(@states ** 3)-1) {
    my $n = $case;
    my @rows = map {
        my $row = $states[$n % @states];
        $n = int($n / @states);
        +{%$row,id=>$_};
    } 0..2;
    my ($start,$end) = map { ControllerSchedule::decide({now=>$_,actions=>\@rows}) } 10,11;
    my @due = grep { $rows[$_]{state} ne 'recorded' && ($rows[$_]{retry_at} // 0) <= 10 } 0..2;
    my @actual = sort (@{$start->{immediate}},@{$start->{retries}});
    my @new = grep { ($rows[$_]{retry_at} // 0) == 11 } 0..2;
    my @expected = (@{$start->{retries}},@new);
    push @errors,$case unless "@actual" eq "@due"
        && "@{$start->{immediate}}" eq "@{$end->{immediate}}"
        && "@expected" eq "@{$end->{retries}}";
}
is_deeply(\@errors,[],'216 schedules preserve eligibility, uniqueness and retry order across a tick');

my $paused = ControllerSchedule::decide({now=>10,heads=>{a=>{sequence=>2}},actions=>[
    {id=>'failed',instance=>'a',sequence=>2,state=>'failed'},
    {id=>'blocked',instance=>'a',sequence=>2,state=>'recovery_blocked',retry_at=>10},
    {id=>'stale',instance=>'a',sequence=>1,state=>'failed'},
    {id=>'missing',instance=>'b',sequence=>1,state=>'recovery_blocked'},
    {id=>'decision',instance=>'a',sequence=>2,state=>'recovery_decision'},
]});
is_deeply($paused,{immediate=>[qw(stale missing decision)],retries=>[],fallback=>'waiting'},
    'only confirmed current parked visits skip reconciliation');

my $instances = [
    {id=>'a',sequence=>1,terminal=>0,state=>'blocked'},
    {id=>'b',sequence=>1,terminal=>1,state=>'blocked'},
    {id=>'c',sequence=>0,terminal=>0},
    {id=>'d',sequence=>0,terminal=>0},
];
my $actions = [{instance=>'a',sequence=>0,state=>'failed'},{instance=>'c',sequence=>0,state=>'recorded'}];
is_deeply(ControllerSchedule::preparations($instances,$actions),
    [{instance=>'a',sequence=>1},{instance=>'d',sequence=>0}],
    'only uncovered active visits in workflow order, including a new visit after failure');
eval { ControllerSchedule::preparations([{id=>'unknown',sequence=>0}],[]) };
like($@,qr/terminality/,'missing pinned lifecycle cannot authorize preparation');

for my $state (qw(running admission_reclaim recovery_running recovery_checkpoint failure_checkpoint result_recorded
                   queue_resolved execution_resolved delivered transition_requested discarding)) {
    my $action = {state=>$state,retry_at=>10};
    is(ControllerSchedule::drain_decision($action,{},9),'wait',"$state observes backoff");
    is(ControllerSchedule::drain_decision($action,{},10),'advance',"$state drains at deadline");
}
for my $state (qw(superseded failed admission_wait recovery_blocked recovery_decision recovery_queued)) {
    is(ControllerSchedule::drain_decision({state=>$state},{live=>1},10),'wait',"$state waits for live runner");
    is(ControllerSchedule::drain_decision({state=>$state},{live=>0},10),'ignore',"$state stays parked");
}
for my $state (qw(launch_requested recovery_queued)) {
    is(ControllerSchedule::drain_decision({state=>$state},{dispatched=>1},10),'advance',"$state reconciles receipt");
    is(ControllerSchedule::drain_decision({state=>$state},{dispatched=>0,live=>0},10),'ignore',"$state avoids fresh launch");
}
is(ControllerSchedule::drain_decision({state=>'prepared'},{},10),'ignore','no new dispatch while draining');
sub quiet {
    my ($state,$retry,%extra) = @_;
    my $actions = $state ? [{state=>$state,retry_at=>$retry}] : [];
    return ControllerSchedule::quiescence({actions=>$actions,now=>10,%extra})->{eligible};
}
ok(quiet(),'exhausted pass');
for my $reason (qw(paused draining ordinary changed writer live uncertain)) {
    ok(!quiet(undef,undef,$reason=>1),"$reason suppresses quiescence");
}
for my $state (qw(failed admission_wait recovery_blocked recovery_decision linked)) {
    ok(quiet($state),"parked $state");
    ok(!quiet($state,undef,live=>1),"live runner overrides $state");
}
for my $state (qw(launch_requested running admission_reclaim recovery_running effect_observing effect_applying transition_requested discarding unknown)) {
    ok(!quiet($state,20),"$state cannot be inferred quiet from backoff");
}
ok(quiet('preparation_blocked',11),'future retry');
ok(!quiet('preparation_blocked',10),'due retry wins');
done_testing();
