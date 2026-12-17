#!/usr/bin/env perl
use strict;
use warnings;
use Cwd qw(abs_path);
use File::Copy qw(copy);
use File::Path qw(make_path);
use File::Temp qw(tempdir);
use FindBin;
use JSON::PP;
use Test::More;
use Time::HiRes qw(sleep);

my $root = abs_path("$FindBin::Bin/..");
my $cli = "$root/bin/servitor";
my $dir = tempdir(CLEANUP=>1);
END { chdir '/' }
chdir $dir or die $!;
delete @ENV{grep { /^SERVITOR_/ } keys %ENV};
local $ENV{XDG_STATE_HOME} = "$dir/state";
local $ENV{FIXTURE} = $dir;
local $ENV{PATH} = "$dir:$ENV{PATH}";
make_path(qw(.servitor/providers .servitor/roles .servitor/workflows));

sub put {
    my ($path,$body,$executable) = @_;
    open my $fh,'>:raw',$path or die $!;
    print {$fh} ref($body) ? encode_json($body) : $body;
    close $fh or die $!;
    chmod 0700,$path or die $! if $executable;
}
sub read_file {
    open my $fh,'<:raw',$_[0] or die "$_[0]: $!";
    local $/;
    return <$fh>;
}
sub rows {
    open my $fh,'-|',$cli,@_ or die $!;
    my @out = map { decode_json($_) } <$fh>;
    close $fh or die "@_ failed\n";
    return @out;
}
sub one { return (rows(@_))[0] }
sub until_event {
    my ($event) = @_;
    for (1..85) {
        my $step = one('step');
        my $got = $step->{event} // '';
        return $step if $got eq $event;
        die encode_json($step) if $got =~ /blocked|failed|recovery/;
        sleep .03 if $step->{status};
    }
    die "Never reached $event\n";
}
sub submit {
    my ($id,$brief,$spec) = @_;
    my ($trigger) = @{one(qw(project composer))->{triggers}};
    put('submission',{(map { $_=>$trigger->{$_} } qw(selection trigger revision)),
        operation_id=>$id,text=>$brief,defined($spec) ? (spec=>$spec) : ()});
    my $queued = one(qw(project composer --file submission));
    is($queued->{state},'queued','accepted in the composer');
    is(until_event('composer_started')->{instance},$queued->{id},'starts the selected workflow');
    return $queued->{id};
}
sub question {
    my ($id) = @_;
    until_event('decision_requested');
    return one(qw(workflow decision list --id),$id,'--open');
}
sub reply {
    my ($q,$choice,$text) = @_;
    put('response',{expected=>$q->{visit},subject=>$q->{request}{subject},operation_id=>"$choice-$q->{id}",
        choice=>$choice,defined($text) ? (text=>$text) : ()});
    return one(qw(workflow decision respond --id),$q->{id},qw(--file response));
}
sub context { decode_json(read_file("$_[0]-$_[1].json")) }

sub json { decode_json(read_file($_[0])) }
sub catalog { one(qw(workflow catalog)) }
sub instance { one(qw(workflow instance show --id),$_[0]) }
sub history { [rows(qw(workflow transition history --id),$_[0])] }
sub result {
    my ($outcome,%refs) = @_;
    put('result',{outcome=>$outcome,refs=>{map { $_=>ref($refs{$_}) ? JSON::PP->new->encode($refs{$_}) : $refs{$_} } keys %refs}});
}
sub approve {
    my ($op,$body) = @_;
    result('ready',contracts=>{version=>1,entities=>[],retired=>[]},authority=>{version=>1,decisions=>[],technical=>[]},intent=>$body,basis=>'Explicit brief',deliverables=>'Field guide');
    my $origin = submit($op,"Produce guide $op");
    my $writer = until_event('successor_started')->{detail};
    result('propose',draft=>$body);
    my $q = question($writer);
    is($q->{request}{preview},$body,'writer supplied the exact draft');
    reply($q,'approve');
    until_event('transition_receipt');
    my $event = (rows(qw(telos event list)))[-1];
    is($event->{approval},$q->{id},'publication carries the approval');
    return {%$event,body=>$body,run=>instance($origin)->{authorization_id}};
}
sub start {
    my ($event) = @_;
    my $id = until_event('subscription_started')->{instance};
    my $head = instance($id);
    is($head->{authorization_id},$event->{run},'Run inherited from publication');
    is($head->{refs}{spec},$event->{subject},'exact revision');
    is($head->{refs}{spec_body},$event->{body},'exact approved text');
    is($head->{refs}{approval},$event->{approval},'exact operator decision');
    is($head->{refs}{publisher},$event->{instance},'publishing workflow');
    is($head->{refs}{trigger},$event->{id},'publication identity');
    return $id;
}
sub propose {
    my ($name,$artifact,$expected) = @_;
    result('change',proposal=>{selection=>$name,expected=>$expected,artifact=>$artifact});
    until_event('transition_receipt');
    until_event('installation_receipt');
    until_event('transition_receipt');
}
sub choose {
    result('ready',plan=>{selections=>[@_],rationale=>'The requested work fits these workflows.'});
    until_event('transition_receipt');
}
sub finish {
    my ($id,$names) = @_;
    my $selected = until_event('selection_receipt');
    my $registry = '.servitor/workflows.json';
    my $before = json($registry);
    if (@$names > 1) {
        # The selections may be removed before the controller installs the
        # pinned definitions. Restart from the action alone.
        my $changed = json($registry);
        delete @{$changed->{workflows}}{@$names};
        put($registry,$changed);
        one('pause');
        one('step');
        is(one(qw(action show),$selected->{action})->{state},'selection_recorded','paused before activation');
        one('resume');
    }
    until_event('selection_activated');
    if (@$names > 1) {
        is(scalar(grep { ($_->{predecessor}{instance}//'') eq $id } rows(qw(workflow instance list))),0,
            'activation alone has no children');
        local $ENV{PATH} = "$dir/cut:$ENV{PATH}";
        my ($sqlite) = grep { -x $_ && !-l $_ } map { "$_/sqlite3" } split /:/,$ENV{PATH};
        local @ENV{qw(SERVITOR_TEST_SQLITE SERVITOR_TEST_CUT SERVITOR_TEST_CUT_MARKER)} =
            ($sqlite,'transition_receipt',"$dir/started");
        system($cli,'step');
        ok(-f 'started','interrupted after successor commit');
        is(scalar(grep { ($_->{predecessor}{instance}//'') eq $id } rows(qw(workflow instance list))),2,
            'both starts visible atomically before acknowledgement');
    }
    until_event('transition_receipt');
    put($registry,$before) if @$names > 1;
    my $receipt = decode_json(history($id)->[-1]{refs}{selection});
    ok($receipt->{ok},'workflow choice recorded');
    is(history($id)->[-1]{refs}{rationale},'The requested work fits these workflows.','rationale available to the canvas');
    is_deeply([map { $_->{selection} } @{$receipt->{workflows}}],$names,'choices retained in order');
    is(instance($id)->{state},'ready','Setup has finished');
    my $children = decode_json(history($id)->[-1]{refs}{successors});
    is_deeply([map { $_->{selection} } @$children],$names,'starts match the ordered receipt');
    my $origin = instance($id);
    for my $member (@$children) {
        my $child = instance($member->{instance});
        is($child->{predecessor}{instance},$id,'child links to the design visit');
        is($child->{authorization_id},$origin->{authorization_id},'same Run for each selection');
        is_deeply($child->{refs},{technical=>'[]',map { $_=>$origin->{refs}{$_} }
            qw(spec spec_body title approval publisher publication authority contracts)},'exact approved inputs forwarded');
    }
    for (1..100) {
        my $step = one('step');
        die encode_json($step) if ($step->{event}//'') =~ /blocked|failed|recovery/;
        last if ($step->{status}//'') eq 'idle';
        sleep .02 if $step->{status};
    }
    for my $member (@$children) {
        my $child = instance($member->{instance});
        ok($child->{terminal},'selected workflow completed');
        is(context($child->{id},0)->{refs}{spec_body},$origin->{refs}{spec_body},'executor received the original text');
    }
    is(scalar(grep { ($_->{predecessor}{instance}//'') eq $id } rows(qw(workflow instance list))),scalar @$names,
        'no extra starts');
    return $receipt;
}
put('at',"#!/bin/sh\nsh || :\necho 'job 1 at now' >&2\n",1);
put('.servitor/providers/scripted',<<'PROVIDER',1);
#!/usr/bin/env perl
use strict;
use warnings;
use JSON::PP;
use File::Copy qw(copy);
my $root = $ENV{FIXTURE};
my $prompt = do { local $/; <STDIN> };
open my $pipe,'-|',$ENV{SERVITOR_CLI},qw(executor context) or die $!;
my $request = decode_json(<$pipe>);
close $pipe or die $!;
open my $out,'>',"$root/$request->{instance}-$request->{sequence}.json" or die $!;
print {$out} encode_json({%$request,prompt=>$prompt,read_only=>$ENV{SERVITOR_READ_ONLY}});
close $out or die $!;
my %work = (
    draft=>{outcome=>'written',refs=>{document=>'Field guide'}},
    review=>{outcome=>'accepted',refs=>{assessment=>'Matches the brief'}},
    check=>{outcome=>'verified',refs=>{evidence=>'All entries found'}},
);
if ($request->{definition} =~ /^(?:draft-review|index-check)-/ && (my $answer = $work{$request->{visit}})) {
    open my $file,'>',$ENV{SERVITOR_RESULT_FILE} or die $!;
    print {$file} encode_json($answer);
    close $file or die $!;
} else {
    copy("$root/result",$ENV{SERVITOR_RESULT_FILE}) or die $!;
}
PROVIDER
for my $file (qw(telos spec setup)) {
    copy("$root/workflows/$file.json",".servitor/workflows/$file.json") or die $!;
}
for my $file (qw(telos-interpreter-v2 spec-writer-v1 workflow-designer-v1)) {
    (my $role = $file) =~ s/-v[0-9]+$//;
    copy("$root/workflows/$file.md",".servitor/roles/$role.md") or die $!;
}
# An existing delivery subscriber would otherwise dispatch immediately,
# even before the designer had decided which work to start.
my $legacy = json("$root/workflows/draft-review.json");
$legacy->{subscriptions} = [{id=>'issue',event=>'telos.spec.published',version=>1,
    require=>['approval'],inputs=>{spec=>'subject'}}];
put('.servitor/workflows/old.json',$legacy);
my $registry = '.servitor/workflows.json';
put($registry,{version=>1,entry_points=>{brief=>'telos'},workflows=>{
    telos=>'.servitor/workflows/telos.json',spec=>'.servitor/workflows/spec.json',
    custom=>'.servitor/workflows/setup.json',old=>'.servitor/workflows/old.json'},
    installation=>{map { $_=>{executor_profiles=>['default']} } qw(implementation supplement improvement)}});
put('.servitor/executors.json',{version=>1,executors=>{default=>{providers=>[{provider=>'scripted'}]}}});
put('.servitor/resources.json',{version=>1,providers=>{scripted=>'plan'},resources=>{plan=>{}}});
put('.servitor/run-defaults.json',{version=>1,grants=>{plan=>{access=>'subscription'}}});
put('README.md',"An editorial project.\n");
my $source = '.servitor/workflows/setup.json';
my $setup = json($source);
for my $invalid (
    sub { $_[0]{policy}{states}{select}{workflow_select}{handoff}{inputs}{run_overrides}='initial.spec' },
    sub { $_[0]{definition}{transitions}[-1]{to}='design' },
    sub { $_[0]{subscriptions}[0]{unless_present}=['bogus'] },
    sub { delete $_[0]{policy}{states}{design}{workflow_catalog} },
    sub { $_[0]{policy}{states}{select}{workflow_select}{selections}=['same','same'] },
    sub { $_[0]{policy}{states}{select}{workflow_select}{selected}='other' },
    sub { $_[0]{subscriptions}[0]{consumer}='' },
    sub { $_[0]{policy}{states}{select}{workflow_select}{request_ref}='wrong' }
) {
    my $bad = decode_json(encode_json($setup));
    $invalid->($bad);
    put($source,$bad);
    open my $reader,'-|',$cli,qw(workflow check custom) or die $!;
    my $report = decode_json(<$reader>);
    ok(!close($reader) && !$report->{ok},'invalid selection or subscription rejected before activation');
}
put($source,$setup);
ok(one(qw(workflow check custom))->{ok},'Setup checks under a project-owned selection');
is(one('step')->{status},'idle','subscription starts at the current frontier');
put('direct.md',"Directly published.\n");
my $existing = one(qw(telos spec publish --title Unreviewed --body-file direct.md));
one('step');
is(one(qw(project subscriptions))->{state},'ignored','unapproved publication ignored');
is(scalar rows(qw(workflow instance list)),0,'no work authorized by direct publication');

my $first = approve('first',"Create a guide to the \x{f8}resund region.\n");
my $spec_id = $existing->{id};
is($first->{subject},"telos:spec:$spec_id:2",'first brief adopts the sole existing Spec');
one(qw(telos spec publish --id),$spec_id,qw(--expected 2 --body-file direct.md));
# Interrupt after the workflow was created and before the subscription ack.
my ($sqlite) = grep { -x $_ } map { "$_/sqlite3" } split /:/,$ENV{PATH};
mkdir 'cut' or die $!;
symlink "$FindBin::Bin/servitor-test-sqlite","$dir/cut/sqlite3" or die $!;
{
    local $ENV{PATH} = "$dir/cut:$ENV{PATH}";
    local @ENV{qw(SERVITOR_TEST_SQLITE SERVITOR_TEST_CUT SERVITOR_TEST_CUT_MARKER)} =
        ($sqlite,'subscription_started',"$dir/killed");
    system($cli,'step');
}
ok(-f 'killed','interrupted subscription after start');
my $id = start($first);
my $draft = catalog()->{examples}{'draft-review'}{artifact};
propose('implementation',$draft,undef);
is(scalar(grep { $_->{definition} =~ /^draft-review-/ } rows(qw(workflow instance list))),0,
    'installation and the old publication subscriber do not start implementation');
my $ctx = context($id,0);
my $view = $ctx->{workflow_catalog};
is($ctx->{read_only},1,'designer uses read-only dispatch');
like($ctx->{prompt},qr/Workflow Designer/,'designer role reaches the executor');
is($ctx->{initial_refs}{spec_body},$first->{body},'context retains approved revision after a newer publication');
is($view->{run}{authorization_id},$first->{run},'catalog is scoped to the same Run');
is($view->{run}{resources}{plan}{grant}{access},'subscription','applicable subscription grant');
is($view->{profiles}{default}{routes}[0]{resource},'plan','existing executor routes visible');
ok(grep({ $_ eq 'README.md' } @{$view->{project}{entries}}),'existing files visible');
is_deeply($view->{selectable},[qw(implementation supplement)],'only allowed execution slots');
is_deeply($view->{writable}{improvement}{executor_profiles},['default'],'can customize Improvement separately');
is_deeply($view->{examples}{'draft-review'}{artifact},$draft,'optional example is available');
my $revision = catalog()->{workflows}{implementation}{revision};
choose('implementation');
my $chosen = finish($id,['implementation']);
is($chosen->{workflows}[0]{revision},$revision,'recorded the installed revision');
is(scalar rows(qw(workflow decision list --open)),0,'no routine operator decision after approval');
is(one('step')->{status},'idle','no extra work after execution');

# A repeated scan and a copy under a different selection consume one event.
my $db = "$dir/state/servitor/servitor.sqlite3";
my $project = json($registry);
$project->{workflows}{another}=$project->{workflows}{custom};
put($registry,$project);
one('step');
is(system('sqlite3',$db,'UPDATE workflow_subscriptions SET cursor=0'),0,'simulate replaying the source');
one('step') for 1..4;
is(scalar(grep { $_->{state} eq 'started' } rows(qw(project subscriptions))),1,'one durable receipt for the approved publication');
is(scalar(grep { $_->{refs}{trigger} && $_->{refs}{trigger} eq $first->{id} } rows(qw(workflow instance list))),1,'replay and alias do not duplicate Setup');

my $second = approve('second','Make a short guide for visitors.');
is($second->{subject},"telos:spec:$spec_id:4",'subsequent unattached brief continues the exact intervening head');
my $reuse = start($second);
my $before = read_file($registry);
choose('implementation');
my $again = finish($reuse,['implementation']);
is($again->{workflows}[0]{revision},$revision,'second Spec reuses existing revision');
is(read_file($registry),$before,'reuse writes nothing');
isnt($second->{run},$first->{run},'distinct objectives retain distinct Runs');

my $third = approve('third','Write the guide and verify a machine-readable index.');
my $more = start($third);
my $extra = {version=>1,id=>'index-check',definition=>{initial=>'check',states=>[qw(check done)],
    terminal=>['done'],transitions=>[{name=>'verified',from=>'check',to=>'done',requires=>['evidence']}]},
    policy=>{states=>{check=>{executor_profile=>'default',prompt=>'Verify the index against the guide.',
        outcomes=>{verified=>'verified'}}}}};
propose('supplement',$extra,undef);
my $additional = catalog()->{workflows}{supplement};
is_deeply($additional->{artifact},$extra,'third Spec installs a newly authored selection');
my $strategy = decode_json(encode_json($draft));
$strategy->{id}='improve';
$strategy->{policy}{states}{draft}{prompt}='Propose a change from the project evidence.';
propose('improvement',$strategy,undef);
my $adapted = catalog()->{workflows}{improvement};
$strategy->{policy}{states}{review}{prompt}='Compare the strategy to prior outcomes.';
propose('improvement',$strategy,$adapted->{revision});
is_deeply(catalog()->{workflows}{improvement}{artifact},$strategy,'Setup can customize a separately writable strategy');
choose('improvement');
until_event('selection_rejected');
until_event('transition_receipt');
my $error = decode_json(history($more)->[-1]{refs}{selection});
like($error->{error},qr/out-of-scope/,'a writable strategy is not selectable for execution');
is(instance($more)->{state},'design','a corrected choice needs no operator');
choose('implementation','supplement');
my $combined = finish($more,[qw(implementation supplement)]);
is($combined->{workflows}[1]{revision},$additional->{revision},'new workflow included in the decision');
is($combined->{workflows}[0]{revision},$revision,'prior work reused alongside new work');
is(scalar rows(qw(workflow decision list --open)),0,'no additional approval after installation');
my $report = one(qw(project deliveries --spec),$third->{subject});
is($report->{status},'incomplete','completed workflows alone do not prove delivery');
is_deeply([map { $_->{selection} } @{$report->{workflows}}],[qw(implementation supplement)],
    'each selection must account for its output');

# Queue two genuine approvals before the next controller pass. This small
# independent publisher uses the same approval and reservation contracts.
put('publisher',{initial=>'review',states=>[qw(review release done)],terminal=>['done'],transitions=>[
    {from=>'review',name=>'accept',to=>'release',requires=>['candidate']},
    {from=>'release',name=>'publish',to=>'done'}]});
one(qw(workflow definition publish --id proof --expected 0 --file publisher));
for my $index (1..2) {
    my $who = "parallel-$index";
    my $run = ($index==1 ? $first : $second)->{run};
    one(qw(workflow instance start --definition proof --revision 1 --id),$who,'--authorization-id',$run);
    my $body = "Additional work $index";
    put('review',{prompt=>'Approve?',subject=>$body,preview=>$body,choices=>[
        {id=>'approve',label=>'Publish',edge=>'accept',bind_subject=>'candidate'}]});
    my $q = one(qw(workflow decision request --id),$who,qw(--expected 0 --file review));
    reply($q,'approve');
    my @visit = ('--id',$who,qw(--expected 1 --operation-id),$who,qw(--name publish));
    one(qw(workflow transition reserve),@visit);
    put('text',$body);
    my $base = one(qw(project specification))->{current_revision};
    one(qw(telos spec publish --body-file text --id),$spec_id,'--expected',$base,'--source-instance',$who,
        qw(--source-visit 1 --source-approval),$q->{id},'--operation-id',$who);
    one(qw(workflow transition apply),@visit);
}
my @parallel = map { until_event('subscription_started')->{instance} } 1..2;
isnt($parallel[0],$parallel[1],'one live designer per publication');
choose('implementation');
my ($working) = grep { -f "$_-0.json" } @parallel;
my $active = context($working,0)->{workflow_catalog}{active};
ok(grep({ $_->{id} ne $working && $_->{spec} && !exists $_->{refs} } @$active),'designer sees other active work without its private inputs');
# Race the design result with a different writer before recording selection.
my $change = decode_json(encode_json($draft));
$change->{policy}{states}{draft}{prompt}='Use the revised style guide.';
put('replacement',{selection=>'implementation',operation_id=>'manual',expected=>$revision,artifact=>$change});
my $updated = one(qw(workflow install --file replacement));
isnt($updated->{revision},$revision,'intervening project edit');
my $conflicts = 0;
for (1..220) {
    my $step = one('step');
    my $event = $step->{event} // '';
    die encode_json($step) if $event =~ /blocked|failed|recovery/;
    $conflicts++ if $event eq 'selection_rejected';
    last if ($step->{status}//'') eq 'idle';
    sleep .02 if $step->{status};
}
ok($conflicts,'stale observed choices are returned to design');
like(decode_json(history($working)->[1]{refs}{selection})->{error},qr/selection conflict/,'executor receives a concrete conflict');
is(context($working,2)->{workflow_catalog}{workflows}{implementation}{revision},$updated->{revision},'corrective visit sees new revision');
for my $parallel (@parallel) {
    my $answer = decode_json(history($parallel)->[-1]{refs}{selection});
    is($answer->{workflows}[0]{revision},$updated->{revision},'both designers use the intervening edit');
    is(instance($parallel)->{state},'ready','both designers finish independently');
}
is_deeply(catalog()->{workflows}{implementation}{artifact},$change,'no intervening project edit lost');
is(scalar(grep { $_->{state} eq 'started' } rows(qw(project subscriptions))),5,'exactly one Setup per approved publication');
is(scalar(grep { $_->{selection} eq 'old' && $_->{state} ne 'ignored' } rows(qw(project subscriptions))),0,
    'no duplicate delivery through the old subscriber');

# A copied U13 policy still records the selection without starting work.
my $prior = json($registry);
delete @{$prior->{workflows}}{qw(old another)};
put($registry,$prior);
delete $setup->{policy}{states}{select}{workflow_select}{handoff};
delete @{$setup->{subscriptions}[0]}{qw(routing unless_present)};
$setup->{definition}{transitions}[-1]{requires} = [qw(selection rationale)];
put($source,$setup);
is(one('step')->{status},'idle','pre-handoff policy activated without replay');
my $old = start(approve('legacy','Record a strategy only.'));
choose('implementation');
until_event('selection_receipt');
until_event('transition_receipt');
ok(!exists history($old)->[-1]{refs}{successors},'record-only choice has no successor receipt');
is(one('step')->{status},'idle','old policy does not launch a workflow');
done_testing;
