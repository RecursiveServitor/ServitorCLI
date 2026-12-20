#!/usr/bin/env perl
use strict;
use warnings;
use File::Temp qw(tempdir);
use FindBin;
use lib "$FindBin::Bin/../lib";
use JSON::PP;
use Test::More;
use TelosTechnical ();
use WorkflowCheck ();

my $cli = "$FindBin::Bin/../bin/servitor";
my $dir = tempdir(CLEANUP=>1);
END { chdir '/' }
delete @ENV{grep { /^SERVITOR_/ } keys %ENV};
local $ENV{XDG_STATE_HOME} = "$dir/state";
local $ENV{PATH} = "$dir:$ENV{PATH}";
local $ENV{FIXTURE} = $dir;
my $json = JSON::PP->new->canonical;
chdir $dir or die $!;
sub put {
    my ($path,$body,$program) = @_;
    open my $fh,'>:raw',$path or die $!;
    print {$fh} ref $body ? encode_json($body) : $body;
    close $fh or die $!;
    chmod 0700,$path or die $! if $program;
}
sub rows {
    my ($status,$out,$err) = WorkflowCheck::command('',$cli,@_);
    die "@_: $err" if $status;
    return map { decode_json($_) } split /\n/,$out;
}
sub one { (rows(@_))[0] }
sub until_event {
    my ($event) = @_;
    for (1..100) {
        my $step = one('step');
        my $got = $step->{event}//$step->{status}//'';
        return $step if $got eq $event;
        die encode_json($step) if $got =~ /blocked|failed|recovery|idle|decision_requested/;
    }
    die "Never reached $event\n";
}

put('at',"#!/bin/sh\nsh || :\necho 'job 1 at now' >&2\n",1);
put('fixture',<<'SCRIPT',1);
#!/usr/bin/env perl
use strict;
use warnings;
use JSON::PP;
sub call {
    open my $cmd,'-|',$ENV{SERVITOR_CLI},@_ or die $!;
    local $/;
    my $out = <$cmd>;
    close $cmd or die "@_ failed";
    return $out;
}
my $ctx = decode_json(call(qw(executor context)));
my $visit = $ctx->{visit};
my $initial = $ctx->{initial_refs};
my $result;
if ($visit eq 'design') {
    $result = {outcome=>'ready',refs=>{plan=>encode_json({selections=>['implementation'],rationale=>'Check all labels.'})}};
} elsif ($visit eq 'write' || $visit eq 'review') {
    my $date = JSON::PP->new->decode($initial->{technical})->[0]{value};
    my $labels = "Studio C | $date\nBlue chalk\n";
    if ($visit eq 'write') {
        open my $out,'>',"$ENV{FIXTURE}/labels" or die $!;
        print {$out} $labels;
        close $out;
        open STDIN,'<',"$ENV{FIXTURE}/labels" or die $!;
        $result = {outcome=>'submitted',refs=>{candidate=>decode_json(call(qw(executor put)))->{ref}}};
    } else {
        my $candidate = $ctx->{refs}{candidate};
        die "Wrong edition" unless call(qw(executor get),$candidate) eq $labels;
        my $report = {version=>1,spec=>$initial->{spec},candidate=>$candidate,
            observations=>[map { +{obligations=>$ctx->{delivery_check}{obligations},entities=>[$_],
                outcome=>'pass',detail=>"$_ verified"} } qw(date room marker)]};
        $result = {outcome=>'verified',refs=>{verification=>encode_json($report)}};
    }
} else {
    open my $file,'<',"$ENV{FIXTURE}/result" or die $!;
    $result = decode_json(<$file>);
}
open my $out,'>',$ENV{SERVITOR_RESULT_FILE} or die $!;
print {$out} encode_json($result);
SCRIPT
one(qw(init --provider mock --executable fixture --subscription));
WorkflowCheck::git(qw(init -q --bare -b main Labels.Specification));
one(qw(telos spec track --repository Labels.Specification --branch main));
my $path = '.servitor/workflows.json';
open my $fh,'<',$path or die $!;
my $registry = decode_json(do { local $/; <$fh> });
close $fh;
$registry->{workflows}{implementation} = '.servitor/examples/document-delivery.json';
put($path,$registry);
ok(one(qw(workflow check spec))->{ok},'starter validates');
my $authority = {version=>1,decisions=>[
    {id=>'format',kind=>'delegated',value=>'Choose date notation.',basis=>'Explicit delegation.'}],
    technical=>[{id=>'format',value=>'8 March 2027',basis=>'Day first.'}]};
my $graph = {version=>1,retired=>[],entities=>[
    {kind=>'system',id=>'date',operator=>'Show the full workshop date.',technical=>['format'],depends_on=>[]},
    {kind=>'feature',id=>'room',operator=>'Identify Studio C.',technical=>[],depends_on=>['date']},
    {kind=>'feature',id=>'marker',operator=>'Blue chalk.',technical=>[],depends_on=>[]}]};
sub intake {
    my ($id,$brief) = @_;
    put('brief',{id=>$id,title=>'Labels',brief=>$brief});
    put('result',{outcome=>'ready',refs=>{intent=>$brief,basis=>'Brief',deliverables=>'Labels',
        authority=>$json->encode($authority),contracts=>$json->encode($graph)}});
    one(qw(project brief --file brief));
    return until_event('successor_started')->{detail};
}
sub attempt {
    put('result',{outcome=>'technical',refs=>{topic=>'format'}});
}
sub adapter {
    my ($op,$intent) = @_;
    my ($status,$out,$err) = WorkflowCheck::command(encode_json($intent),$intent->{adapter},$op);
    die $err if $status;
    return decode_json($out);
}

my $first = intake('first','Make workshop labels.');
put('result',{outcome=>'propose',refs=>{draft=>"Workshop \x{2014} 8 March 2027.\n"}});
my $approval = until_event('decision_requested')->{decision};
my $review = one(qw(workflow decision show --id),$approval);
put('reply',{expected=>$review->{visit},subject=>$review->{request}{subject},operation_id=>'sign',choice=>'approve'});
one(qw(workflow decision respond --id),$approval,qw(--file reply));
my $publishing = until_event('effect_apply_intent');
{
    my ($git) = grep { -x $_ } map { "$_/git" } split /:/,$ENV{PATH};
    local $ENV{REAL_GIT} = $git;
    put('git',<<'SCRIPT',1);
#!/bin/bash
set -eu
if [[ " $* " == *" update-ref --no-deref "* ]]; then
    "$REAL_GIT" "$@"
    grep -aq '/telos' "/proc/$PPID/cmdline" || exit 78
    kill -KILL "$PPID"
    exit 1
fi
exec "$REAL_GIT" "$@"
SCRIPT
    is(one('step')->{event},'effect_observation_pending','lost Git acknowledgement enters observation');
    unlink 'git' or die $!;
}
my $pending_write = one(qw(telos spec tracking))->{pending};
is($pending_write->{operation_id},$publishing->{action},'prepared Git commit belongs to the reserved effect');
sleep 2;
until_event('idle');
is(one(qw(telos spec receipt --operation-id),$publishing->{action})->{git}{commit},
    $pending_write->{candidate},'the controller finishes the journaled publication during recovery');
my $before = one(qw(project deliveries));
is($before->{status},'verified','initial review and delivery');
my $spec = one(qw(project specification))->{spec_id};
$authority->{technical}[0] = {id=>'format',value=>'March 8, 2027',basis=>'Month first.'};
my $second = intake('second','Try another delegated notation.');
my $writer = one(qw(workflow instance show --id),$second);
attempt();
my $intent = until_event('effect_apply_intent');
my $effect = one(qw(action show),$intent->{action})->{data}{effect};
is($effect->{instance},$second,'direct technical route');
# Simulate an incomplete legacy publication. A real decision ID on
# the incoming effect cannot replace the missing stored approval.
my $db = "$ENV{XDG_STATE_HOME}/servitor/telos.sqlite3";
system('sqlite3',$db,'UPDATE publications SET approval=NULL WHERE revision=1') == 0 or die;
my ($failed,undef,$error) = WorkflowCheck::command(encode_json({%$effect,approval=>$approval}),
    $effect->{adapter},'apply');
ok($failed && $error =~ /No reviewed Project publication/,'missing approval cannot come from the effect');
is(one(qw(project specification))->{current_revision},1,'failed publication has no side effects');
system('sqlite3',$db,"UPDATE publications SET approval='$approval' WHERE revision=1") == 0 or die;
my $receipt = adapter('apply',$effect);
is($receipt->{release},"telos:spec:$spec:2",'technical publication');
is_deeply(adapter('apply',$effect),$receipt,'replay after lost acknowledgement');
until_event('idle');
my @events = rows(qw(telos event list));
is(scalar @events,2,'two publications');
is(scalar rows(qw(workflow decision list)),1,'only the original approval');
is($events[1]{approval},$approval,'approval preserved');
is($events[1]{instance},$second,'new publisher');
is($events[1]{publication},$effect->{operation_id},'new operation');
my $head = one(qw(telos spec show --id),$spec);
is($head->{body},$review->{request}{preview},'unchanged reviewed bytes');
is_deeply($head->{authority},$authority,'new technical value under original decisions');
# Identical approved Markdown does not imply identical technical content.
{
    my @snapshots;
    for my $rev (1,2) {
        my $root = "$dir/export-$rev";
        my $copy = one(qw(telos spec export --root),$root,'--revision',$rev);
        my $read = one(qw(telos spec read --root),$root,'--expect-digest',$copy->{digest});
        my $source = one(qw(telos spec show --id),$spec,'--revision',$rev);
        is_deeply([@$read{qw(body authority contracts)}],[@$source{qw(body authority contracts)}],
            "portable revision $rev preserves the original review and its technical choices");
        my $inspection = one(qw(telos spec inspect --root),$root);
        is_deeply($inspection->{snapshot},$read,"inspection preserves revision $rev");
        is_deeply($inspection->{review},{status=>$rev==1 ? 'approved' : 'delegated',approval=>$approval,
            reviewed_revision=>1,reviewed_digest=>($rev==1 ? $read : $snapshots[0])->{digest}},
            "revision $rev resolves the same original approval and decision scope");
        push @snapshots,$read;
    }
    is($snapshots[0]{body},$snapshots[1]{body},'both snapshots keep identical reviewed bytes');
    isnt($snapshots[0]{digest},$snapshots[1]{digest},'technical publications have distinct identities');
    # The publishing checkout supplies authority even when reading an
    # explicit root. A clean clone has only the reconstructible index.
    my $repo = "$dir/implementation";
    my $root = "$repo/specification";
    my @inspect = (qw(telos spec inspect --root),$root);
    local $ENV{GIT_CONFIG_GLOBAL} = '/dev/null';
    WorkflowCheck::git('init','-q','-b','main',$repo);
    my $git = sub { WorkflowCheck::git('-C',$repo,'-c','user.name=Test','-c','user.email=test@example.invalid',@_) };
    one(qw(telos spec export --root),$root,'--revision',2);
    $git->('add','specification');
    $git->(qw(commit -qm specification));
    my $published = one(@inspect);
    is($published->{review}{status},'delegated','moving the snapshot preserves local review');
    $git->(qw(branch external));
    put("$repo/code",'implementation change');
    $git->(qw(add code));
    $git->(qw(commit -qm implementation));
    is_deeply(one(@inspect),$published,'an unrelated implementation commit changes no authority');
    $git->('clone','-q','--no-local','.','../clone');
    {
        chdir "$dir/clone" or die $!;
        my $copy = one(qw(telos spec inspect));
        is($copy->{review}{status},'unverified','same SQLite directory cannot confer a different checkout approval');
        local $ENV{XDG_STATE_HOME} = "$dir/empty-state";
        is_deeply(one(qw(telos spec inspect)),$copy,'offline clone gives the same inspection');
        is_deeply($copy->{index},$published->{index},'rebuild the entire index from Git alone');
        is_deeply($copy->{index}{entities}[0]{required_by},[{id=>'room',revision=>1}],'reverse edge rebuilt');
        is($copy->{index}{entities}[0]{technical}[0]{value},'March 8, 2027','technical choice rebuilt');
        ok(!-e $ENV{XDG_STATE_HOME},'inspection creates no state');
        chdir $dir or die $!;
    }
    $git->(qw(switch -q external));
    put("$root/features/marker.md",'Red chalk.');
    my $edit = one(@inspect);
    is($edit->{review}{status},'modified','edited text has no authority');
    like($edit->{snapshot}{body},qr/Red chalk/,'edited prose remains readable');
    my ($rejected) = WorkflowCheck::command('',$cli,qw(telos spec read --root),$root);
    ok($rejected,'strict read still refuses a stale digest');
    $git->(qw(commit -qam external));
    $git->(qw(switch -q main));
    $git->(qw(merge -q --no-ff --no-edit external));
    is_deeply(one(@inspect),$edit,'merging the edit does not bless it');
    $git->(qw(restore --source=HEAD^ -- specification));
    my $path = "$root/specification.json";
    open my $manifest,'<:raw',$path or die $!;
    my $bytes = do { local $/; <$manifest> };
    close $manifest;
    for my $case (
        ['dependency',sub { $_[0]{contracts}{entities}[1]{depends_on} = ['date'] }],
        ['technical choice',sub { $_[0]{authority}{technical}[0]{value} = 'March 08' }]
    ) {
        my $doc = decode_json($bytes);
        $case->[1]->($doc);
        put($path,$doc);
        $doc->{digest} = one(@inspect)->{snapshot}{digest};
        put($path,$doc);
        is(one(qw(telos spec read --root),$root)->{body},$published->{snapshot}{body},
            "edited $case->[0] preserves the operator preview and passes the file check");
        is_deeply(one(@inspect)->{review},{status=>'modified'},"recomputed digest cannot approve an edited $case->[0]");
    }
    put($path,$bytes);
    my $workflow = "$ENV{XDG_STATE_HOME}/servitor/workflow.sqlite3";
    for my $field (['operator_decisions','id',$approval],['instance_refs','name','contracts'],
                   ['transition_refs','name','topic']) {
        my ($table,$key,$value) = @$field;
        system('sqlite3',$workflow,"UPDATE $table SET $key='hidden' WHERE $key='$value'") == 0 or die;
        is_deeply(one(@inspect),{%$published,review=>{status=>'unverified'}},
            "missing $table leaves the delegated publication readable without authority");
        system('sqlite3',$workflow,"UPDATE $table SET $key='$value' WHERE $key='hidden'") == 0 or die;
    }
    is_deeply(one(@inspect),$published,'restoring the records recovers the original review');
}
my ($original,$current) = rows(qw(project deliveries));
is_deeply($original,$before,'original delivery unchanged');
is($current->{status},'verified','new delivery verified independently');
ok(!exists $original->{approval_spec},'first review keeps the ordinary delivery format');
is($current->{approval_spec},$original->{spec},'identify the publication that obtained approval');
is_deeply(one(qw(project deliveries --spec),$current->{spec}),$current,
    'an exact filter retains the original approval link');
my ($a,$b) = map { $_->{workflows}[0] } ($original,$current);
isnt($a->{authorization_id},$b->{authorization_id},'distinct Runs');
is($b->{authorization_id},$writer->{authorization_id},'Setup inherits the new Run');
isnt($a->{checks}[-1]{candidate},$b->{checks}[-1]{candidate},'different output');
my $setup = one(qw(workflow instance show --id),$b->{source});
my $impact = $json->decode($setup->{refs}{reconciliation});
is_deeply($impact,one(qw(project reconcile)),'Setup receives the pinned reconciliation');
is_deeply([map { $_->{applicability} } @{$impact->{deliveries}[0]{coverage}}],
    [qw(recheck recheck unchanged)],'only the independent marker remains applicable');
# Recheck the same stored request through the write path, including a
# lost receipt and a changed candidate. Neither may append a revision.
my @write = (qw(telos spec revise-technical --id),$spec,qw(--expected 1 --source-instance),$second,
    qw(--source-visit 1 --operation-id),$effect->{operation_id},'--candidate');
is(one(@write,$effect->{candidate})->{revision},2,'exact replay at the write boundary');
my ($bad) = WorkflowCheck::command('',$cli,@write,'sha256:wrong');
ok($bad,'substituted candidate refused');
($bad) = WorkflowCheck::command('',$cli,@write,$effect->{candidate},'--source-approval',$approval);
ok($bad,'no caller-supplied approval on the technical route');

my $initial = $writer->{refs};
my $base = {spec=>$before->{spec},approval=>$approval,spec_body=>$review->{request}{preview},
    authority=>$initial->{base_authority},contracts=>$initial->{base_contracts}};
my $change = TelosTechnical::change($base,$initial,'format');
is($change->{candidate},$effect->{candidate},'digest binds the proposal to its publication and approval');
for my $case (
    ['new text',sub { $_[0]{base_body} .= ' More.' }],
    ['parallel Work needs amendment review',sub { $_[0]{parallel_request} = '{}' }],
    ['previous feedback',sub { $_[0]{feedback} = 'Redraft' }],
    ['different decision',sub { $_[1]{decisions}[0]{basis} = 'Different' }],
    ['new topic',sub { push @{$_[1]{technical}},{id=>'colour',value=>'Blue',basis=>'New'} }],
    ['unrelated operator wording',sub { $_[2]{entities}[1]{operator} = 'Red chalk.'; ++$_[2]{entities}[1]{revision} }],
    ['new dependency',sub { $_[2]{entities}[1]{depends_on} = ['date']; ++$_[2]{entities}[1]{revision} }],
    ['incorrect revision',sub { ++$_[2]{entities}[0]{revision} }],
    ['new binding',sub { $_[2]{entities}[1]{technical} = ['format']; ++$_[2]{entities}[1]{revision} }],
    ['no change',sub { $_[1]{technical} = $json->decode($base->{authority})->{technical} }]
) {
    my $copy = {%$initial};
    my ($a,$g) = map { $json->decode($_) } @$copy{qw(authority contracts)};
    $case->[1]->($copy,$a,$g);
    @$copy{qw(authority contracts)} = map { $json->encode($_) } ($a,$g);
    eval { TelosTechnical::change($base,$copy,'format') };
    ok($@,"reject $case->[0]");
}
for my $kind (qw(preference observation requirement)) {
    my $prior = $json->decode($base->{authority});
    $prior->{decisions}[0]{kind} = $kind;
    $prior->{decisions}[0]{value} = $prior->{technical}[0]{value};
    my $record = $json->encode($prior);
    eval { TelosTechnical::change({%$base,authority=>$record},{%$initial,base_authority=>$record},'format') };
    like($@,qr/explicitly delegated/,"$kind grants no authority to revise");
}
for my $count (0,2) {
    my $prior = $json->decode($base->{contracts});
    $prior->{entities}[0]{technical} = [] unless $count;
    $prior->{entities}[1]{technical} = ['format'] if $count;
    my $record = $json->encode($prior);
    eval { TelosTechnical::change({%$base,contracts=>$record},{%$initial,base_contracts=>$record},'format') };
    like($@,qr/exactly one System/,"reject $count owners");
}
eval { TelosTechnical::interpret($writer,{topic=>'format',approval=>$approval}) };
like($@,qr/only the delegated topic/,'executor cannot supply approval');
eval { TelosTechnical::interpret({%$writer,sequence=>2},{topic=>'format'}) };
like($@,qr/Use review/,'no bypass of an operator redraft request');

# Two briefs pinned to the same head. Keep one at review, allow another
# technical proposal through and attempt the older approval afterwards.
$graph->{entities}[2]{operator} = 'Red chalk.';
$authority->{technical}[0] = {id=>'format',value=>'2027-03-08',basis=>'Year first.'};
my $amend = intake('red','Change the bin marker.');
attempt();
until_event('transition_receipt');
my $diagnostic = (rows(qw(workflow transition history --id),$amend))[-1]{refs};
like($diagnostic->{diagnostic},qr/Use review/,'a change in operator text returns to the writer');
put('result',{outcome=>'reuse_prose',refs=>{reuse_revision=>'2'}});
my $pending = until_event('decision_requested')->{decision};
my $question = one(qw(workflow decision show --id),$pending);
like($question->{request}{preview},qr/Red chalk/,'new commitment requires its own review');
$graph->{entities}[2]{operator} = 'Blue chalk.';
my $third = intake('third','Another format.');
attempt();
until_event('effect_receipt');
is(one(qw(telos spec show --id),$spec)->{revision},3,'second delegated change advances the same Spec');
is((rows(qw(telos event list)))[-1]{approval},$approval,'approval survives successive amendments');
is_deeply(adapter('observe',$effect),$receipt,'old operation remains observable on a later head');
is(one(qw(project deliveries --spec),"telos:spec:$spec:3")->{approval_spec},$original->{spec},
    'successive amendments link directly to the reviewed revision');
put('reply',{expected=>$question->{visit},subject=>$question->{request}{subject},operation_id=>'sign-old',choice=>'approve'});
one(qw(workflow decision respond --id),$pending,qw(--file reply));
until_event('publish_intent');
like(one('step')->{detail},qr/Spec advanced/,'concurrent review cannot overwrite the delegated change');
is(one(qw(telos spec show --id),$spec)->{body},$review->{request}{preview},'winning revision is intact');

# Pin an older approved publication explicitly. The current head must
# defeat the stale technical writer at both observation and commit.
my ($trigger) = grep { $_->{selection} eq 'telos' } @{one(qw(project composer))->{triggers}};
put('submission',{(map { $_=>$trigger->{$_} } qw(selection trigger revision)),
    operation_id=>'stale-edition',text=>'Try another date format.',spec=>$before->{spec}});
put('result',{outcome=>'ready',refs=>{intent=>'Alternate date',basis=>'Brief',deliverables=>'Labels',
    authority=>$json->encode($authority),contracts=>$json->encode($graph)}});
one(qw(project composer --file submission));
until_event('composer_started');
my $stale = until_event('successor_started')->{detail};
attempt();
my $reserved = until_event('publish_intent');
my $old = one(qw(action show),$reserved->{action})->{data}{effect};
is($old->{instance},$stale,'older edition reached the technical publication boundary');
is(adapter('observe',$old)->{state},'conflict','stale technical proposal is visible before a write');
my ($status,undef,$err) = WorkflowCheck::command('',$cli,qw(telos spec revise-technical --id),$spec,
    qw(--expected 1 --source-instance),$stale,qw(--source-visit 1 --operation-id),$old->{operation_id},
    '--candidate',$old->{candidate});
ok($status && $err =~ /spec_revision_conflict/,'transaction rejects stale technical publication independently');
is(scalar rows(qw(telos event list)),3,'no duplicate or stale publication');
one(qw(telos spec export --root export-3));
WorkflowCheck::git(qw(clone -q --no-local Labels.Specification published));
is_deeply(one(qw(telos spec read --root published)),one(qw(telos spec read --root export-3)),
    'the Git branch contains the complete technical amendment');
is(one(qw(telos spec inspect --root published))->{review}{status},'delegated',
    'the committed contracts still resolve the operator approval');
is(WorkflowCheck::git(qw(-C published rev-list --count HEAD)),"3\n",
    'one commit per publication despite replay and stale proposals');
is(one(qw(telos spec inspect --root export-3))->{review}{reviewed_revision},1,
    'successive delegated changes retain the original review');
done_testing;
