#!/usr/bin/env perl
use strict;
use warnings;
use File::Temp qw(tempdir);
use FindBin;
use lib "$FindBin::Bin/../lib";
use Test::More;
use JSON::PP;

my $dir = tempdir(CLEANUP=>1);
local $ENV{XDG_STATE_HOME} = $dir;
local $ENV{SERVITOR_CONTROL_PROJECT} = 'dispatch-test';
require ProjectWorkflows;
require Actualization;
my $db = "$dir/servitor/servitor.sqlite3";
StateDB::init($db,"$FindBin::Bin/../lib/servitor.sql",7,1);
StateDB::transaction($db,q{
    INSERT INTO workflow_subscriptions(id,project,selection,subscription,digest,body,cursor)
    VALUES(1,'dispatch-test','delivery','published','digest','{}',0);
});

my $detail = encode_json({subscription=>{prepare=>{operation=>'telos.delivery'}},
    definition=>'delivery',policy=>{},refs=>{}});
my $sequence = 0;
sub seed {
    ++$sequence;
    StateDB::transaction($db,"INSERT INTO workflow_subscription_receipts
        (subscription,sequence,instance,state,detail) VALUES(1,$sequence,'new','pending',"
        . Runs::quote_sql($detail) . ");");
}
sub row {
    return StateDB::query($db,"SELECT * FROM workflow_subscription_receipts WHERE sequence=$sequence",1)->[0];
}
my ($result,$error,@starts);
no warnings 'once';
local *Actualization::configuration = sub { return {} };
local *Actualization::prepare_subscription = sub { die $error if $error; return $result };
local *TelosInterview::rows = sub { push @starts, [@_]; return () };

seed();
my $before = row();
my $event = ProjectWorkflows::dispatch($before);
is($event,undef,'a busy lane emits no event');
is_deeply(row(),$before,'waiting retains the pending receipt and pinned inputs');

for my $case (
    [{skip=>1},'ignored',undef],
    [{existing=>'original'},'started','original'],
    [{skip=>1,receipt=>{event=>'satisfied'}},'ignored',undef],
) {
    seed();
    my ($answer,$state,$instance) = @$case;
    $result = $answer;
    my $out = ProjectWorkflows::dispatch(row());
    is_deeply($out,$answer->{receipt},"$state returns only the preparation receipt");
    is_deeply([@{row()}{qw(state instance detail error retry_at)}],
        [$state,$instance,undef,undef,undef],"$state is final with the correct instance");
}
is(scalar @starts,0,'no workflow started for waiting, ignored or existing deliveries');

seed();
$error = "preparation unavailable\n";
is(ProjectWorkflows::dispatch(row())->{event},'subscription_blocked','real errors block');
is(row()->{error},$error,'error retained');
is(row()->{detail},$detail,'inputs survive failure');
ok(row()->{retry_at},'retry scheduled');
$error = undef;
$result = undef;
$event = ProjectWorkflows::dispatch(row());
is($event,undef,'a retry may have to wait');
is_deeply([@{row()}{qw(state detail error retry_at)}],['pending',$detail,undef,undef],
    'a recovered preparer clears the old error while waiting');
$result = {refs=>{spec=>'pinned'}};
is(ProjectWorkflows::dispatch(row())->{event},'planning_requested','ready delivery starts');
is(row()->{state},'started','start persisted');
is(scalar @starts,1,'only one start was requested');

# Older dispatchers overwrote a settled disposition with an empty error.
for my $instance (undef,'original') {
    seed();
    StateDB::transaction($db,"UPDATE workflow_subscription_receipts SET state='blocked',
        instance=" . Runs::quote_sql($instance) . ",detail=NULL,error='',retry_at=1 WHERE sequence=$sequence;");
    $event = eval { ProjectWorkflows::dispatch(row()) };
    is($@,'','legacy receipt does not break reconciliation');
    is($event,undef,'repair does not announce a new start');
    is_deeply([@{row()}{qw(state instance error retry_at)}],
        [$instance ? 'started' : 'ignored',$instance,undef,undef],'original disposition recovered');
}
is(scalar @starts,1,'repair does not invoke the workflow');
done_testing();
