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
local $ENV{SERVITOR_CONTROL_PROJECT} = 'scope';
require ProjectWorkflows;
my $db = "$dir/servitor/servitor.sqlite3";
my $schemas = {7=>"$FindBin::Bin/../lib/servitor.sql",8=>"$FindBin::Bin/../lib/servitor-v8.sql"};
sub rows { StateDB::query($db,shift,1) }
sub head { rows(shift)->[0] }
sub migrate { StateDB::init($_[0],$schemas,8,1) }
migrate("$dir/fresh");
is(StateDB::query("$dir/fresh",'PRAGMA user_version',1)->[0]{user_version},8,'fresh install');
StateDB::init($db,$schemas->{7},7,1);
my $pub = 'telos.spec.published';
my $quiet = 'project.quiescent';
sub artifact {
    my ($type,$field,$extra) = @_;
    return ProjectWorkflows::normalize_artifact({version=>1,id=>'example',definition=>{},policy=>{states=>{}},
        subscriptions=>[{id=>'wake',version=>1,event=>$type,inputs=>{input=>$field},%{$extra // {}}}]},'.','fixture');
}
no warnings 'once';
local *ProjectWorkflows::install_definition = sub {};
my $frontier = 40;
local *TelosObligations::publication_frontier = sub { $frontier };
my $validate = sub { $_[1] };
my $ordinary = artifact($pub,'subject');
my $watch = artifact($quiet,'snapshot',{optional_inputs=>{observed=>'digest'}});
for my $case ([$quiet,'snapshot',{optional_inputs=>{input=>'digest'}}],
    [$quiet,'snapshot',{optional_inputs=>{extra=>'unknown'}}],[$quiet,'snapshot',{optional_inputs=>[]}],
    [$quiet,'approval'],[$pub,'snapshot'],[$quiet,'digest',{version=>2}],
    [$quiet,'digest',{prepare=>{operation=>'telos.delivery'}}],['unknown','id']) {
    eval { artifact(@$case) };
    ok($@,'invalid subscription rejected');
}
sub activate { ProjectWorkflows::activate({workflows=>{@_}},$validate) }
activate(a=>$ordinary);
StateDB::transaction($db,q{
    INSERT INTO workflow_subscription_receipts(subscription,sequence,state) VALUES(1,40,'ignored');
    INSERT INTO workflow_composer_starts(project,operation,instance,definition,request,inputs,state)
        VALUES('scope','op','old','test','{}','{}','started');
});
is((ProjectWorkflows::receipts())[0]{state},'ignored','read-only history before upgrade');
migrate($db);
migrate($db);
is(head('PRAGMA user_version')->{user_version},8,'upgrade from 7 is repeatable');
is(head('SELECT state FROM workflow_composer_starts')->{state},'started','existing composer data survives');
is(head('SELECT state FROM workflow_subscription_receipts')->{state},'ignored','receipt survives');
is(head('SELECT cursor FROM workflow_subscriptions')->{cursor},40,'cursor survives');

$frontier = 43;
activate(a=>$watch,b=>$watch);
is(head('SELECT through_sequence FROM workflow_subscriptions WHERE id=1')->{through_sequence},43,
    'retired publication subscription closes at publication frontier');
is(head('SELECT cursor FROM workflow_subscriptions WHERE id=2')->{cursor},0,'new source starts independently');
my $snapshot = {purpose=>'P',evidence=>['E']};
my $event = ProjectWorkflows::offer_quiescence($snapshot);
is($event->{id},'quiescence:1','first quiet event');
my $pending = rows("SELECT * FROM workflow_subscription_receipts WHERE state='pending'");
is(scalar @$pending,2,'two subscriber receipts');
isnt($pending->[0]{instance},$pending->[1]{instance},'distinct workflow identities');
is(decode_json($pending->[0]{detail})->{refs}{input},$event->{snapshot},'snapshot mapped into workflow inputs');
is(decode_json($pending->[0]{detail})->{refs}{observed},$event->{digest},'available optional input mapped');
is_deeply(decode_json(head('SELECT body FROM project_snapshots')->{body}),$snapshot,'immutable input stored');
ok(!ProjectWorkflows::offer_quiescence({evidence=>['E'],purpose=>'P'}),'unchanged projection suppressed');
activate(a=>$watch,b=>$watch,c=>$watch);
is(ProjectWorkflows::offer_quiescence($snapshot)->{sequence},2,'late subscriber receives the current snapshot');
is(head('SELECT count(*) AS n FROM quiescence_bindings')->{n},3,'existing subscriptions skip duplicate');
is(head('SELECT cursor FROM workflow_subscriptions WHERE id=2')->{cursor},2,'duplicate advances cursor');
{
    local *TelosObligations::publication_events = sub { return () };
    local *ProjectWorkflows::dispatch = sub { die 'unexpected dispatch' };
    ProjectWorkflows::reconcile({workflows=>{a=>$watch,b=>$watch,c=>$watch}},$validate);
    is(head("SELECT count(*) AS n FROM workflow_subscription_receipts WHERE state='pending'")->{n},3,
        'ordinary reconciliation leaves quiet receipts pending');
}
activate(a=>$ordinary);
is(head('SELECT through_sequence FROM workflow_subscriptions WHERE id=2')->{through_sequence},2,
    'retired quiet subscription closes at quiet frontier');
is(head('SELECT cursor FROM workflow_subscriptions WHERE through_sequence IS NULL')->{cursor},43,
    'publication reactivation ignores quiet frontier');
activate(a=>$watch);
ok(!ProjectWorkflows::offer_quiescence($snapshot),'same subscription identity survives reactivation');
{
    local $ENV{SERVITOR_CONTROL_PROJECT} = 'other';
    activate(a=>$watch);
    is(ProjectWorkflows::offer_quiescence($snapshot)->{sequence},1,'independent project frontier');
}
StateDB::transaction($db,q{CREATE TRIGGER interrupt BEFORE INSERT ON quiescence_bindings
    BEGIN SELECT RAISE(ABORT,'cut'); END;});
eval { ProjectWorkflows::offer_quiescence({purpose=>'changed'}) };
like($@,qr/cut/,'interrupted binding');
is(head("SELECT count(*) AS n FROM project_snapshots WHERE project='scope'")->{n},1,'snapshot rolled back');
StateDB::transaction($db,'DROP TRIGGER interrupt;');
is(ProjectWorkflows::offer_quiescence({purpose=>'changed'})->{sequence},3,'event and receipt replay together');
is_deeply(rows('PRAGMA foreign_key_check'),[],'bindings reference valid receipts');
$schemas->{9}="$FindBin::Bin/../lib/servitor-v9.sql";
StateDB::init($db,$schemas,9,1) for 1..2;
is(head('PRAGMA user_version')->{user_version},9,'upgrade from 8 is repeatable');
is(head('SELECT count(*) AS n FROM reflection_followups')->{n},0,'no retroactive followups');
is(head("SELECT count(*) AS n FROM project_snapshots WHERE project='scope'")->{n},2,'snapshots survive upgrade');
$schemas->{10}="$FindBin::Bin/../lib/servitor-v10.sql";
StateDB::init($db,$schemas,10,1) for 1..2;
is(head('PRAGMA user_version')->{user_version},10,'proposal migration from 9 is repeatable');
is(head('SELECT count(*) AS n FROM workflow_proposals')->{n},0,'no retroactive proposals');
is(head("SELECT count(*) AS n FROM project_snapshots WHERE project='scope'")->{n},2,'proposal migration preserves snapshots');
$schemas->{11}="$FindBin::Bin/../lib/servitor-v11.sql";
StateDB::init($db,$schemas,11,1) for 1..2;
is(head('PRAGMA user_version')->{user_version},11,'comparison migration is repeatable');
is(head('SELECT count(*) AS n FROM workflow_comparisons')->{n},0,'no retroactive comparisons');
$schemas->{12}="$FindBin::Bin/../lib/servitor-v12.sql";
StateDB::init($db,$schemas,12,1) for 1..2;
is(head('PRAGMA user_version')->{user_version},12,'assessment migration is repeatable');
is(head('SELECT count(*) AS n FROM workflow_assessments')->{n},0,'no retroactive judgments');
$schemas->{13}="$FindBin::Bin/../lib/servitor-v13.sql";
StateDB::init($db,$schemas,13,1) for 1..2;
is(head('PRAGMA user_version')->{user_version},13,'brief attribution migration is repeatable');
done_testing();
