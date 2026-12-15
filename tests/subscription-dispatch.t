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

# Routing is pinned per event range. A delayed old reader can finish,
# and an explicit observer can still follow every approved publication.
{
    local *ProjectWorkflows::install_definition = sub {};
    my $head = 50;
    local *TelosObligations::publication_frontier = sub { $head };
    local $ENV{SERVITOR_CONTROL_PROJECT} = 'routes';
    my $type = 'telos.spec.published';
    my $artifact = sub {
        my (%extra) = @_;
        return ProjectWorkflows::normalize_artifact({version=>1,id=>'example',definition=>{},policy=>{states=>{}},
            subscriptions=>[{id=>'receive',event=>$type,version=>1,inputs=>{spec=>'subject'},%extra}]},'.','fixture');
    };
    my $consumer = $artifact->(consumer=>'choice',routing=>'exclusive',require=>[qw(approval instance)],
        unless_present=>['admission'],inputs=>{text=>'body'});
    my $ordinary = $artifact->();
    my $observer = $artifact->(routing=>'independent');
    my $legacy = $artifact->(require=>['admission']);
    $legacy->{compatibility}=1;
    my $config = {workflows=>{old=>$ordinary,watch=>$observer,legacy=>$legacy}};
    my $validate = sub { $_[1] };
    ProjectWorkflows::activate($config,$validate);
    $head = 51;
    $config->{workflows}{chooser} = $consumer;
    ProjectWorkflows::activate($config,$validate);
    my $readers = StateDB::query($db,"SELECT * FROM workflow_subscriptions WHERE subscription='receive' ORDER BY id",1);
    my ($old) = grep { $_->{selection} eq 'old' && defined $_->{through_sequence} } @$readers;
    is($old->{through_sequence},51,'old subscriber owns its final publication');
    my %live = map { $_->{selection}=>$_ } grep { !defined $_->{through_sequence} } @$readers;
    is($live{chooser}{cursor},51,'no historical replay when the exclusive consumer activates');
    my $deliver = sub {
        my ($reader,$n,%extra) = @_;
        my $event = {id=>"publication:$n",sequence=>$n,subject=>"rev:$n",body=>"body $n",
            approval=>'yes',instance=>'publisher',%extra};
        StateDB::transaction($db,ProjectWorkflows::receipt_sql($reader,decode_json($reader->{body}),$event));
        return StateDB::query($db,"SELECT state FROM workflow_subscription_receipts
            WHERE subscription=$reader->{id} AND sequence=$n",1)->[0]{state};
    };
    is($deliver->($old,51),'pending','delayed old event stays on its original route');
    is_deeply([map { $deliver->($live{$_},52) } qw(old chooser legacy watch)],
        [qw(ignored pending ignored pending)],'approved revision goes only to chooser and explicit observer');
    is_deeply([map { $deliver->($live{$_},53,admission=>'accepted') } qw(chooser legacy)],
        [qw(ignored pending)],'admission uses compatibility delivery without starting the chooser');
    is_deeply([map { $deliver->($live{$_},54,approval=>undef) } qw(old chooser)],
        [qw(pending ignored)],'unmatched publication retains its ordinary subscriber');
    $config->{workflows}{competing} = $artifact->(consumer=>'other',routing=>'exclusive');
    eval { ProjectWorkflows::activate($config,$validate) };
    like($@,qr/Conflicting exclusive/,'competing owners cannot activate');
}
done_testing();
