#!/usr/bin/env perl
use strict;
use warnings;
use File::Temp qw(tempdir);
use FindBin;
use lib "$FindBin::Bin/../lib";
use JSON::PP;
use Test::More;

my $dir = tempdir(CLEANUP=>1);
END { chdir '/' }
delete @ENV{grep { /^SERVITOR_/ } keys %ENV};
local $ENV{XDG_CONFIG_HOME} = "$dir/config";
local $ENV{XDG_STATE_HOME} = "$dir/state";
chdir $dir or die $!;
require ProjectReconciliation;
require SubscriptionSources;
require WorkflowCheck;
my $cli = "$FindBin::Bin/../bin/servitor";
my $project = TelosObligations::project();
my $json = JSON::PP->new->canonical;
sub sql { TelosObligations::quote($_[0]) }
sub reconcile {
    my ($rev) = @_;
    return ProjectReconciliation::report("$dir/empty",$project,'accounts',$rev);
}
sub work {
    my ($report,$id,$revision) = @_;
    $revision //= 1;
    return (grep { $_->{work} eq "telos:work:$id:$revision" } @{$report->{work}})[0];
}
my $prior = TelosContracts::empty();
my $prior_auth = TelosAuthority::empty();
my $authority = {version=>1,decisions=>[],technical=>[{id=>'decimal',value=>'Decimal128',basis=>'Exact money'}]};
my $ledger = {kind=>'system',id=>'ledger',operator=>'Store balances.',technical=>['decimal'],depends_on=>[]};
my $report = {kind=>'feature',id=>'report',operator=>'Report totals.',technical=>[],depends_on=>['ledger']};
my $theme = {kind=>'feature',id=>'theme',operator=>'Dark mode.',technical=>[],depends_on=>[]};
my $graph = {version=>1,entities=>[$ledger,$report,$theme],retired=>[]};
my $body = "Invoice totals \x{2014} keep all records.";
my $rev = 0;
sub publish {
    ++$rev;
    my $snapshot = TelosContracts::snapshot($json->encode($graph),$authority,$prior,$prior_auth,0);
    my $text = sql($body . TelosContracts::appendix($snapshot) . TelosAuthority::appendix($authority));
    my ($a,$c) = map { sql($json->encode($_)) } ($authority,$snapshot);
    my $root = $rev == 1 ? "INSERT INTO project_specifications VALUES($project,'test','accounts');
        INSERT INTO specs VALUES('accounts',$project,'Accounts',1,1);" :
        "UPDATE specs SET current_revision=$rev WHERE id='accounts';";
    TelosObligations::transact("$root
        INSERT INTO spec_revisions VALUES('accounts',$rev,$text,$rev);
        INSERT INTO spec_authority VALUES('accounts',$rev,$a);
        INSERT INTO spec_contracts VALUES('accounts',$rev,$c);
        INSERT INTO publications(project,spec_id,revision,operation_id,instance,visit,approval)
        VALUES ($project,'accounts',$rev,'op-$rev','publisher-$rev',1,'approve-$rev');");
    $prior = $snapshot;
    $prior_auth = $json->decode($json->encode($authority));
}
my @history = qw(telos spec diff --from 1);
my ($failed,$stdout,$stderr) = WorkflowCheck::command('',$cli,@history);
ok($failed && !length($stdout) && $stderr =~ /unbound/,'no comparison in an unbound directory');
ok(!-e "$dir/state/servitor/telos.sqlite3",'no Telos database created by comparison');
my ($status) = WorkflowCheck::command('',$cli,qw(project reconcile));
ok($status,'inspection does not adopt an unbound Project');
publish();
eval { TelosWork::publication('accounts',1) };
like($@,qr/No reviewed Project publication/,'a historical publication ID alone cannot authorize new Work');
# Rebuild existing requests from the archived rows without creating a new approval.
my $pub = SpecificationReview::work_basis(SpecificationReview::history('accounts',1)->[0]);
for my $id (qw(report theme whole manual edited quote)) {
    my $entities = $id eq 'whole' ? [] : [$id eq 'report' ? 'report' : 'theme'];
    my $request = TelosWork::derive($pub,{kind=>'investigation',instructions=>'Inspect',criteria=>'Check',
        quote=>$id eq 'quote' ? 'Report totals.' : 'Invoice totals',basis=>'Test',entities=>$entities});
    my $record = sql($json->encode($request));
    TelosObligations::transact("INSERT INTO work_items VALUES('$id','accounts',1,1,1,'open',NULL);
        INSERT INTO work_revisions VALUES('$id',1,'Inspect','Check',1);" .
        ($id eq 'manual' ? '' : "INSERT INTO work_requests VALUES('$id',$record);"));
}
TelosObligations::transact("INSERT INTO work_revisions VALUES('edited',2,'Changed','Check',2);
    UPDATE work_items SET current_revision=2 WHERE id='edited';
    INSERT INTO draft_snapshots VALUES('accounts','draft','{}');
    INSERT INTO work_items VALUES('preview','accounts',NULL,1,1,'open','draft');
    INSERT INTO work_revisions VALUES('preview',1,'Prototype','See',1);
    INSERT INTO executions(seq,project,id,work_id,work_revision,status) VALUES(1,$project,'run','theme',1,'running');");
$authority->{technical}[0]{value} = 'Integer cents';
publish();
my $second = reconcile(2);
is_deeply([map { [$_->{id},$_->{reason}] } @{$second->{affected}}],
    [['ledger','changed'],['report','dependency']],'technical change affects only the cited System and its consumer');
is_deeply($second->{affected}[0]{changes},[{kind=>'technical',id=>'decimal',change=>'changed',fields=>['value']}],
    'explain a local technical edit even when the approval text is identical');
ok(!exists $second->{affected}[1]{changes},'a dependent has no direct edits');
is_deeply(work($second,'report')->{changed_pins},['ledger'],'names the changed dependency');
is(work($second,'theme')->{applicability},'unchanged','unrelated contract retained');
is(scalar @{$second->{work}},7,'each prior Work revision included once, no draft');
for my $id (qw(manual whole edited)) {
    is(work($second,$id)->{applicability},'recheck',"no implicit carry-over for $id");
}
is_deeply(work($second,'edited',2)->{reasons},['unscoped'],'revised instructions do not inherit scope');
TelosObligations::transact("INSERT INTO evidence VALUES('proof',1,'note','theme-test','ok');
    UPDATE executions SET status='succeeded' WHERE seq=1;
    UPDATE work_items SET state='accepted' WHERE id='theme';
    INSERT INTO acceptances VALUES('theme',1,3,'OK');
    INSERT INTO acceptance_evidence VALUES('theme','proof');");
publish();
my $third = reconcile(3);
is_deeply($third->{affected},[],'no change since previous publication');
is(work($third,'report')->{applicability},'recheck','an intervening no-op cannot erase drift');
is(work($third,'theme')->{state},'accepted','preserve original acceptance');
is_deeply(work($third,'theme')->{evidence},[{execution=>'run',id=>'proof',kind=>'note',ref=>'theme-test'}],
    'inspect evidence arriving after publication');
$graph->{entities} = [$ledger,$theme];
$graph->{retired} = ['report'];
publish();
my $fourth = reconcile(4);
is($fourth->{affected}[0]{reason},'retired','retired feature included');
is_deeply(work($fourth,'report')->{changed_pins},[qw(ledger report)],'retirement removes direct and inherited pins');
is_deeply(work($fourth,'quote')->{reasons},['quote'],'removed citation invalidates otherwise unchanged scope');
is(work($fourth,'theme')->{applicability},'unchanged','generated retirement notice is local');
$body .= ' Store everything offline.';
publish();
ok(reconcile(5)->{project_changed},'Project prose affects all contracts');
is_deeply($second->{project_changes},[],'a scoped technical edit leaves the Project unchanged');
is_deeply(reconcile(5)->{project_changes},[{kind=>'prose',change=>'changed'}],
    'report a prose edit separately from generated text');
is_deeply(work(reconcile(5),'theme')->{reasons},['project'],'even accepted Work is reassessed');
push @{$authority->{technical}},{id=>'host',value=>'Local',basis=>'Offline'};
publish();
ok(reconcile(6)->{project_changed},'unscoped technical change has Project scope');
push @{$authority->{decisions}},{id=>'locale',value=>'da',basis=>'Audience',kind=>'requirement'};
publish();
ok(reconcile(7)->{project_changed},'authority changes have Project scope');
is_deeply(reconcile(6)->{project_changes},[{kind=>'technical',id=>'host',change=>'added'}],
    'identify a newly unscoped technical choice');
is_deeply(reconcile(7)->{project_changes},[{kind=>'decision',id=>'locale',change=>'added'}],
    'name the new operator topic without repeating the authority appendix');
# Both endpoints are historical. No Workspace, conversation or provider exists.
{
    my ($rc,$out,$err) = WorkflowCheck::command('',$cli,@history,qw(--to 4 --json));
    is($rc,0,'compare nonconsecutive revisions without a Workspace') or diag $err;
    my $delta = decode_json($out);
    is_deeply([@$delta{qw(from_revision to_revision)}],[1,4],'current revision seven excluded');
    like($delta->{from_digest},qr/^sha256:[0-9a-f]{64}$/,'portable source digest');
    isnt($delta->{from_digest},$delta->{to_digest},'endpoints carry distinct digests');
    my $changes = $delta->{changes};
    ok(!exists $changes->{narrative} && !@{$changes->{decisions}},'later prose and decision excluded');
    is_deeply([map { $_->{id} } @{$changes->{technical}}],['decimal'],'only the earlier technical change');
    is_deeply([map { [$_->{id},$_->{change}] } @{$changes->{contracts}}],
        [['ledger','changed'],['report','retired']],'direct change and retirement survive intervening no-op');
    ($rc,$out,$err) = WorkflowCheck::command('',$cli,@history,qw(--to 1 --json));
    is($rc,0,'same endpoint allowed') or diag $err;
    my $same = decode_json($out);
    is($same->{to_digest},$delta->{from_digest},'source and target use the same portable identity');
    is_deeply($same->{changes},{decisions=>[],technical=>[],contracts=>[]},'no changes on equal revisions');
    ok(!-e "$dir/config/servitor/workspaces",'comparison created no Workspace');
}
# As in the StallClose trial, keep changes to the explanation distinct
# from changes to the actual value. Neither difference is waived.
{
    my $base = {decisions=>[map { +{kind=>'requirement',id=>$_,value=>'old',basis=>'first'} } qw(fee card)],
        technical=>[{id=>'storage',value=>'local',basis=>'Offline'}]};
    my $amend = $json->decode($json->encode($base));
    $_->{basis} = 'next' for @{$amend->{decisions}};
    $amend->{decisions}[0]{value} = 'new';
    @{$amend->{decisions}} = reverse @{$amend->{decisions}};
    $amend->{technical} = [];
    my @snapshots = map { ProjectReconciliation::snapshot({body=>'Terms',authority=>$json->encode($_)}) }
        ($base,$amend);
    is_deeply(ProjectReconciliation::project_changes(@snapshots),[
        {kind=>'decision',id=>'card',change=>'changed',fields=>['basis']},
        {kind=>'decision',id=>'fee',change=>'changed',fields=>[qw(basis value)]},
        {kind=>'decision',change=>'reordered'},
        {kind=>'technical',id=>'storage',change=>'removed'}],
        'report exact fields, reordering and retirement of an unscoped choice');
}
my $old = ProjectReconciliation::snapshot({body=>'Terms',contracts=>$json->encode($prior),
    authority=>$json->encode($authority)});
push @{$theme->{depends_on}},'palette';
push @{$graph->{entities}},{id=>'palette',kind=>'system',operator=>'High contrast.',technical=>[],depends_on=>['ledger']};
my $expanded = TelosContracts::snapshot($json->encode($graph),$authority,$prior,$prior_auth,0);
my $new = ProjectReconciliation::snapshot({body=>'Terms',contracts=>$json->encode($expanded),
    authority=>$json->encode($authority)});
my $probe = TelosWork::derive({spec=>'source',approval=>'ok',spec_body=>'Terms',contracts=>$json->encode($prior)},
    {kind=>'investigation',instructions=>'Inspect',criteria=>'Check',quote=>'Terms',basis=>'Test',entities=>['theme']});
my $delta = ProjectReconciliation::assess_work({spec=>'source',ref=>'work',revision=>1,current_revision=>1,
    state=>'open',record=>$json->encode($probe),evidence=>'[]'},$old,$new);
is_deeply($delta->{changed_pins},[qw(ledger palette theme)],'a new edge brings its transitive dependencies into scope');
is_deeply([map { $_->{reason} } @{ProjectReconciliation::affected($old,$new,0)}],
    [qw(added changed)],'new System and modified Feature both require inspection');
is_deeply(ProjectReconciliation::affected($old,$new,0)->[1]{changes},
    [{kind=>'dependency',id=>'palette',change=>'added'}],'identify the new edge');
{
    my ($updated,$choices) = map { $json->decode($json->encode($_)) } ($graph,$authority);
    my ($entry) = grep { $_->{id} eq 'theme' } @{$updated->{entities}};
    $entry->{operator} = 'Support bright mode too.';
    $entry->{depends_on} = [];
    $entry->{technical} = ['decimal','host'];
    $choices->{technical}[0]{basis} = 'Revised explanation';
    my $published = TelosContracts::snapshot($json->encode($updated),$choices,$expanded,$authority,0);
    my $next = ProjectReconciliation::snapshot({body=>'Terms',contracts=>$json->encode($published),
        authority=>$json->encode($choices)});
    my $edits = ProjectReconciliation::affected($new,$next,0);
    is_deeply($edits->[0]{changes},[{kind=>'technical',id=>'decimal',change=>'changed',fields=>['basis']}],
        'a change to the explanation of a shared choice stays separate from a value edit');
    is_deeply($edits->[-1]{changes},[
        {kind=>'operator',change=>'changed'},
        {kind=>'dependency',id=>'palette',change=>'removed'},
        {kind=>'technical',id=>'decimal',change=>'added'},
        {kind=>'technical',id=>'host',change=>'added'}],
        'compare references within each contract even when another System shares the choice');
    is_deeply(ProjectReconciliation::affected($next,$new,0)->[-1]{changes}[-1],
        {kind=>'technical',id=>'host',change=>'removed'},'distinguish removing a reference from changing its value');
}
{
    no warnings qw(once redefine);
    local *ProjectDeliveries::reports = sub {
        my $instances = $_[3];
        $instances->{test}{refs}{technical} = '[]';
        return {spec=>'source',workflows=>[{instance=>'test',status=>'verified',requested_work=>'w',
            checks=>[{requested_work=>'w',kind=>'artifact',candidate=>'missing'}]}]};
    };
    my @input = ('unused',$project,{source=>$old},{w=>{spec=>'source',applicability=>'unchanged'}});
    is(ProjectReconciliation::deliveries(@input)->[0]{reason},'unavailable','missing output requires another check');
    local *DeliveryEvidence::available = sub { 1 };
    is(ProjectReconciliation::deliveries(@input)->[0]{reason},'technical_override',
        'an implementation choice differing from the approved snapshot needs review');
}
# Explicit manual scope is local to one Work revision. Create from v1
# after the Feature has been retired and the head has moved to v7.
sub telos {
    my ($exit,$out,$err) = WorkflowCheck::command('',$cli,'telos',@_);
    die "@_: $err" if $exit;
    return decode_json($out);
}
open my $text,'>','manual.txt' or die $!;
print {$text} "Verify the output.\n";
close $text or die $!;
my $manual = 'f302c225-eec7-438c-a861-1a039525a4bc';
my @files = qw(--instructions-file manual.txt --criteria-file manual.txt);
my @create = (qw(work create --spec-id accounts --spec-revision 1 --id),$manual,@files);
my $created = telos(@create,qw(--entity theme --entity report));
is_deeply($created->{contract_scope}{pins},[
    {id=>'ledger',revision=>1,relation=>'dependency'},{id=>'report',revision=>1,relation=>'direct'},
    {id=>'theme',revision=>1,relation=>'direct'}],'manual Work pins the selected publication');
is_deeply(telos(@create,qw(--entity report --entity theme)),$created,'reordered creation replay');
is_deeply(work(reconcile(2),$manual)->{changed_pins},['ledger'],'manual evidence follows transitive changes');
for my $args ([],[qw(--entity report)],[qw(--entity other)],[qw(--entity theme --entity theme)]) {
    ($status) = WorkflowCheck::command('',$cli,'telos',@create,@$args);
    ok($status,'omitted, different, unknown or duplicate scope cannot mutate the request');
}
my $resolved = telos(qw(resolve --ref),$created->{ref});
is_deeply($resolved->{contract_scope},$created->{contract_scope},'scope at dispatch');
is($resolved->{spec_authority}{technical}[0]{value},'Decimal128','executor sees historical technical decision');
is($resolved->{spec_contracts}{entities}[0]{revision},1,'contract snapshot is pinned at dispatch');
my ($code,$out,$err) = WorkflowCheck::command('',$cli,qw(trace --work),$created->{ref});
die $err if $code;
is_deeply(decode_json($out)->{work}{contract_scope},$created->{contract_scope},'trace exposes exact manual scope');
telos(qw(execution create --id manual-attempt --ref),$created->{ref});
my $evidence = telos(qw(evidence add --execution-id manual-attempt --kind test --ref sample));
is_deeply($evidence->{contract_scope},$created->{contract_scope},'evidence follows its exact Work revision');
my @revise = (qw(work revise --id),$manual,@files);
my $revised = telos(@revise,qw(--expected 1 --entity theme));
is_deeply($revised->{contract_scope}{entities},['theme'],'revision can narrow scope');
is(work(reconcile(2),$manual,2)->{applicability},'unchanged','narrowed scope reconciles independently');
is_deeply(telos(qw(evidence list --work-id),$manual),$evidence,'revising instructions cannot rebind old results');
ok(!exists telos(@revise,qw(--expected 2))->{contract_scope},'omitted scope never inherits old pins');
is_deeply(work(reconcile(2),$manual,3)->{reasons},['unscoped'],'manual revision without scope needs inspection');
my $reader = SubscriptionSources::source({event=>'telos.spec.published',version=>1})->{read};
my $first = $reader->("$dir/empty",$project,{cursor=>0,through_sequence=>1},{inputs=>{impact=>'reconciliation'}});
is_deeply($json->decode($first->{reconciliation}),reconcile(1),'required input exists for first publication');
my $cursor = {cursor=>1,through_sequence=>2};
my $event = $reader->("$dir/empty",$project,$cursor,{inputs=>{spec=>'subject'}});
ok(!exists $event->{reconciliation},'replacement workflow can omit reconciliation');
$event = $reader->("$dir/empty",$project,$cursor,{inputs=>{impact=>'reconciliation'}});
is_deeply($json->decode($event->{reconciliation}),reconcile(2),'delayed consumer compares its own publication');
for my $bad (0,8,'1;select') {
    ($status) = WorkflowCheck::command('',$cli,qw(project reconcile --revision),$bad);
    ok($status,"invalid or absent revision $bad rejected");
}
done_testing;
