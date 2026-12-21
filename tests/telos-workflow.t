#!/usr/bin/env perl
use strict;
use warnings;
use Cwd qw(abs_path);
use Encode ();
use Digest::SHA qw(sha256_hex);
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
    for (1..55) {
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
sub draft {
    my ($id) = @_;
    my $step = until_event('successor_started');
    my $dest = $step->{detail};
    my $head = one(qw(workflow instance show --id),$dest);
    is($head->{predecessor}{instance},$id,'draft links to the interview');
    is($head->{predecessor}{selection},'spec','project chooses the drafting workflow');
    is($head->{state},'draft','reaches drafting');
    until_event('transition_receipt');
    return context($dest,0);
}

# Deterministic adapter tests the information available at each invocation.
# No live inference or session memory. Each step runs in a new process.
put('at',<<'AT',1);
#!/bin/sh
sh || :
echo 'job 1 at now' >&2
AT
put('.servitor/providers/scripted',<<'PROVIDER',1);
#!/usr/bin/env perl
use strict;
use warnings;
use JSON::PP;
my $root = $ENV{FIXTURE};
my $prompt = do { local $/; <STDIN> };
open my $pipe,'-|',$ENV{SERVITOR_CLI},qw(executor context) or die $!;
my $request = decode_json(<$pipe>);
close $pipe or die $!;
my ($id,$seq,$initial,$history) = @$request{qw(instance sequence initial_refs history)};
open my $out,'>',"$root/$id-$seq.json" or die $!;
print {$out} encode_json({%$request,prompt=>$prompt,read_only=>$ENV{SERVITOR_READ_ONLY}});
close $out or die $!;
sub result {
    my ($outcome,%refs) = @_;
    $refs{contracts} = encode_json({version=>1,entities=>[],retired=>[]}) if $outcome eq 'ready';
    $refs{authority} = encode_json({version=>1,decisions=>[],technical=>[]}) if $outcome eq 'ready';
    open my $result,'>',$ENV{SERVITOR_RESULT_FILE} or die $!;
    print {$result} encode_json({outcome=>$outcome,refs=>\%refs});
    close $result or die $!;
    exit;
}
if ($request->{visit} eq 'draft' && exists $request->{outcomes}{propose}) {
    my $example = $seq || $initial->{previous_draft} ? "Three copies free two files' worth of bytes.\n" : '';
    result('propose',draft=>"# Scan \x{2014} read only\n\n$initial->{intent}\n$initial->{deliverables}\n$example",
        title=>'Forged title',spec_id=>'other',base_revision=>'9',delivery_target=>'unexpected');
}
if (defined $initial->{feedback}) {
    result('ready',intent=>$initial->{intent},basis=>$initial->{feedback},
        deliverables=>"$initial->{deliverables} Also produce a machine-readable report.");
}
result('written',draft=>'Fixture received the interview.') if $request->{visit} eq 'draft';
if ($initial->{brief} =~ /duplicates/) {
    open my $file,'<',"$root/USAGE" or die $!;
    chomp(my $command = <$file>);
    result('ready',intent=>'Group duplicates by content. Never modify inputs.',
        basis=>"USAGE names $command. Grouping by name would miss identical files.",
        deliverables=>"$command, instructions and a known-tree check of groups and recoverable bytes.");
}
if (!$seq) {
    result('ask',intent=>'Publish a field guide.',basis=>'The brief requests both complete coverage and an immediate release.',
        question=>'Publish a shorter guide now or wait for complete coverage?');
}
my $answer = $history->[1]{refs}{answer};
if ($seq == 2) {
    result('ask',intent=>'Publish the short version now.',basis=>$answer,
        question=>'Keep the map for navigation or use its space for more descriptions?');
}
result('ready',intent=>$history->[3]{refs}{correction},basis=>"Earlier answer: $answer The space tradeoff is superseded.",
    deliverables=>'Short guide with a separate map. Check that each entry links to it.');
PROVIDER

my $role = '.servitor/roles/telos-interpreter.md';
copy("$root/workflows/telos-interpreter-v2.md",$role) or die $!;
my $intake = decode_json(read_file("$root/workflows/telos.json"));
my $skill = '.servitor/skills/fold.md';
make_path('.servitor/skills');
my $fold = read_file("$root/workflows/skills/fold.md");
put($skill,$fold);
$intake->{policy}{states}{interpret}{tags} = ['fold'];
$intake->{policy}{states}{split_question}{handoff}{targets}[1]{selection} = 'discovery';
put('.servitor/workflows/intake.json',$intake);
put('.servitor/workflows.json',{version=>1,entry_points=>{brief=>'discovery'},workflows=>{
    discovery=>'.servitor/workflows/intake.json',spec=>'draft.json',explore=>'builtin:explore',work=>'builtin:work'}});
put('.servitor/executors.json',{version=>1,executors=>{default=>{providers=>[{provider=>'scripted'}]}}});
put('.servitor/resources.json',{version=>1,providers=>{scripted=>'plan'},resources=>{plan=>{}}});
put('.servitor/run-defaults.json',{version=>1,grants=>{plan=>{access=>'subscription'}}});
put('draft.json',{version=>1,id=>'independent-writer',
    definition=>{initial=>'draft',states=>[qw(draft done)],terminal=>['done'],transitions=>[
        {name=>'finish',from=>'draft',to=>'done',requires=>['draft']}]},
    policy=>{states=>{draft=>{executor_profile=>'default',include_history=>JSON::PP::true,
        recovery=>{read_only=>JSON::PP::true},outcomes=>{written=>'finish'}}}}});
ok(one(qw(workflow check discovery))->{ok},'Telos validates under a project selection');
my $brief = 'Recursively group duplicates by content, report recoverable bytes and never modify files. Use the existing command.';
put('USAGE',"scan-identical-$$\n");
my $first = submit('complete',$brief);
until_event('prepare');
my $instructions = read_file($role);
put($role,"Later role revision\n");
put($skill,"Later skill revision\n");
my $draft = draft($first);
put($role,$instructions);
put($skill,$fold);
my $initial = context($first,0);
is($initial->{initial_refs}{brief},$brief,'brief arrives intact');
is_deeply($initial->{history},[],'starts without invented history');
is($initial->{read_only},1,'adapter receives read-only request');
is($initial->{role_binding}{files}[0]{sha256},sha256_hex($instructions),'pins the Interpreter role');
is_deeply([map { $_->{path} } @{$initial->{role_binding}{files}}],[$role,$skill],
    'fold tag adds the skill after the common Interpreter role');
like($initial->{prompt},qr/\Q$instructions\E.*\Q$fold\E/s,'the executor receives both pinned files despite later edits');
ok($initial->{role_binding}{files}[1]{skill},'the pinned receipt identifies Fold as a skill');
like($initial->{prompt},qr/\[Skill: \Q$skill\E\].*foldeditor ctl locate Telos/s,'the tagged visit learns how to find Fold');
is_deeply([rows(qw(workflow decision list --id),$first)],[],'complete brief needs no question');
is($draft->{initial_refs}{brief},$brief,'draft receives original brief');
like($draft->{initial_refs}{basis},qr/USAGE names scan-identical-$$/,'discoverable fact inspected and attributed');
like($draft->{initial_refs}{deliverables},qr/known-tree/,'expected evidence accompanies deliverables');
ok($initial->{authorization_id},'composer starts a measured Run');
is($draft->{authorization_id},$initial->{authorization_id},'draft receives the same Run');
is_deeply([rows(qw(telos spec list))],[],'interpretation never publishes a Spec');

# Pin an attached revision, then advance the live Spec before interpretation.
put('guide.md',"Keep every species name in the index.\n");
my $base = one(qw(telos spec publish --title Guide --body-file guide.md));
my $change = 'Release the entire field guide immediately even though some sections are unfinished.';
my $guide = submit('amend',$change,"telos:spec:$base->{id}:1");
put('guide.md',"Unrelated later edit.\n");
one(qw(telos spec publish --id),$base->{id},qw(--expected 1 --body-file guide.md));
my $q = question($guide);
my $req = $q->{request};
is($req->{prompt},'Publish a shorter guide now or wait for complete coverage?','one tradeoff with consequences');
is($req->{subject},'sha256:'.sha256_hex($req->{prompt}),'decision binds the exact question');
like($req->{preview},qr/Publish a field guide.*coverage/s,'operator sees current understanding and basis');
my $trace = one(qw(executor trace),$guide);
my $round = $trace->{history}[0]{refs};
is($round->{question},$req->{prompt},'question is persisted separately');
unlike($round->{intent},qr/shorter|wait/,'no provisional option becomes a commitment');
is(one('step')->{status},'idle','no worker stays busy during a decision');
is_deeply(one(qw(workflow decision list --open --id),$guide),$q,'reconnecting recovers the open decision exactly');
my $reason = 'A short edition now because the migration season starts tomorrow.';
is(reply($q,'answer',$reason)->{status},'resolved','answer recorded');
my $next = question($guide);
isnt($next->{id},$q->{id},'new question has its own visit');
my $reconnected = context($guide,2);
is_deeply($reconnected->{history}[0]{refs},$round,'earlier interview snapshot available on restart');
is($reconnected->{history}[1]{refs}{answer},$reason,'answer and rationale available on restart');
is($reconnected->{initial_refs}{base_body},"Keep every species name in the index.\n",'interpreter sees the attached revision');
my $correction = 'Publish now. The map is a separate insert and takes no page space.';
my $receipt = reply($next,'correct',$correction);
is_deeply(reply($next,'correct',$correction),$receipt,'response replay is idempotent');
is_deeply([rows(qw(workflow decision list --open --id),$guide)],[],'correction immediately closes the stale question');
put('response',{expected=>$next->{visit},subject=>$next->{request}{subject},operation_id=>'stale',
    choice=>'answer',text=>'Omit the map.'});
ok(system($cli,qw(workflow decision respond --id),$next->{id},qw(--file response)) != 0,'late answer cannot revive a corrected premise');
my $amended = draft($guide);
my $refs = $amended->{initial_refs};
is($refs->{intent},$correction,'latest interpretation supersedes the obsolete choice');
like($refs->{basis},qr/\Q$reason\E.*superseded/,'handoff preserves earlier rationale and supersession');
is($refs->{brief},$change,'original change request remains distinct');
is_deeply([@$refs{qw(spec_id title base_revision base_body base_obligations)}],
    [$base->{id},'Guide','1',"Keep every species name in the index.\n",'[]'],'same pinned base reaches drafting');
ok(!exists($refs->{question}) && !exists($refs->{answer}),'pending fields do not leak into drafting inputs');
is_deeply([map { $_->{name} } @{one(qw(executor trace),$guide)->{history}}],
    [qw(ask answer ask correct ready send)],'trace preserves both rounds and the handoff');
is($amended->{authorization_id},$reconnected->{authorization_id},'same Run through both rounds and handoff');
is(one(qw(telos spec show --id),$base->{id})->{revision},2,'no approval or publication by the Interpreter');

my $partial = submit('partial',$change);
my $paused = question($partial);
reply($paused,'stop');
is(one('step')->{status},'idle','operator can stop without drafting');
my $stopped = one(qw(executor trace),$partial);
is($stopped->{instance}{outcome},'cancelled','partial interview does not declare success');
is_deeply([map { $_->{name} } @{$stopped->{history}}],[qw(ask stop)],'partial understanding remains available');

# Exercise both distributed artifacts in a fresh Project, including both paths out of review.
$ENV{XDG_STATE_HOME} = "$dir/scan-state";
copy("$root/workflows/telos.json",'.servitor/workflows/intake.json') or die $!;
copy("$root/workflows/spec.json",'.servitor/workflows/spec.json') or die $!;
copy("$root/workflows/spec-writer-v1.md",'.servitor/roles/spec-writer.md') or die $!;
put('.servitor/workflows.json',{version=>1,entry_points=>{brief=>'telos'},workflows=>{
    telos=>'.servitor/workflows/intake.json',spec=>'.servitor/workflows/spec.json',explore=>'builtin:explore',work=>'builtin:work'}});
ok(one(qw(workflow check spec))->{ok},'Spec artifact checks against the return selection');
ok(one(qw(workflow check telos))->{ok},'Telos checks against the Spec selection');
my @before = rows(qw(telos event list));
my $start = submit('full',$brief);
my $first_request = read_file('submission');
my $root_spec = one(qw(project specification));
is($root_spec->{state},'draft','the first intake reserves a draft without publishing');
is(one(qw(workflow instance show --id),$start)->{refs}{project_id},$root_spec->{project_id},'interview pins the Project');
my $title = one(qw(workflow instance show --id),$start)->{refs}{title};
my $writer = until_event('successor_started')->{detail};
my $review = question($writer);
my $writer_context = context($writer,0);
my $plain = context($start,0);
is_deeply([map { $_->{path} } @{$plain->{role_binding}{files}}],[$role],'default Telos pins the Interpreter alone');
unlike($plain->{prompt},qr/foldeditor|\.servitor\/skills\/fold/i,'default interview carries no Fold guidance');
my $prefix = "[Role: $role]\n$instructions\n\n";
is(index($plain->{prompt},$prefix),0,'plain Telos starts with the exact Interpreter prefix');
is(index($initial->{prompt},"${prefix}[Skill: $skill]\n"),0,
    'Fold begins immediately after the byte-identical Interpreter prefix at the provider');
my $run = $plain->{authorization_id};
is($writer_context->{authorization_id},$run,'Spec writer inherits the interview Run');
is($writer_context->{read_only},1,'writer receives read-only request');
my $writer_role = read_file('.servitor/roles/spec-writer.md');
like($writer_context->{prompt},qr/\Q$writer_role\E/,'writer role reaches executor');
like($plain->{prompt},qr/current delivery status.*operational evidence/,'interpreter separates status from commitments');
like($writer_context->{prompt},qr/live delivery status.*out of the proposed specification/,'writer keeps status out of the Spec');
is($review->{request}{subject},'sha256:'.sha256_hex(Encode::encode_utf8($review->{request}{preview})),
   'review binds the exact Markdown');
my $feedback = 'Give an example with three identical files.';
reply($review,'redraft',$feedback);
my $revised = question($writer);
my $second_request = context($writer,2);
is($second_request->{history}[1]{refs}{changes},$feedback,'redraft sees requested changes');
is($second_request->{history}[0]{refs}{draft},$review->{request}{preview},'redraft sees exact prior text');
is($second_request->{authorization_id},$run,'redraft keeps the Run');
isnt($revised->{request}{subject},$review->{request}{subject},'new draft requires fresh approval');
put('response',{expected=>$revised->{visit},subject=>$review->{request}{subject},operation_id=>'old',choice=>'approve'});
ok(system($cli,qw(workflow decision respond --id),$revised->{id},qw(--file response)) != 0,'stale approval rejected');
my $change_request = 'Add a machine-readable report as a deliverable.';
reply($revised,'reconsider',$change_request);
my $back = until_event('successor_started')->{detail};
isnt($back,$start,'return starts a fresh interview');
my $new_writer = until_event('successor_started')->{detail};
my $returned = context($back,0);
is($returned->{initial_refs}{previous_draft},$revised->{request}{preview},'Telos sees the reviewed draft verbatim');
is($returned->{initial_refs}{feedback},$change_request,'Telos sees the correction');
is($returned->{initial_refs}{intent},$writer_context->{initial_refs}{intent},'original intent survives review');
is($returned->{authorization_id},$run,'reopened interview retains the Run');
my $final = question($new_writer);
is(context($new_writer,0)->{initial_refs}{feedback},$change_request,'review feedback reaches the next writer');
like($final->{request}{preview},qr/machine-readable/,'reinterpreted deliverable reaches review');
is_deeply([rows(qw(telos event list))],\@before,'neither rejection published anything');
is_deeply([rows(qw(telos delivery list))],[],'rejection never starts implementation');
my $accepted = reply($final,'approve');
is_deeply(reply($final,'approve'),$accepted,'approval is replayable');
my $apply = until_event('effect_apply_intent');
my $action = one(qw(action show),$apply->{action});
is($action->{data}{authorization_id},$run,'publication is attributed to the same Run');
is($action->{data}{effect}{approval},$final->{id},'effect carries approval identity');
is_deeply($action->{data}{effect}{inputs},{title=>$title,body=>$final->{request}{preview},draft_id=>$root_spec->{spec_id},contracts=>'{"entities":[],"retired":[],"version":1}',authority=>'{"decisions":[],"technical":[],"version":1}'},
    'executor extras cannot change the approved text, title or destination');
my ($sqlite) = grep { -x $_ } map { "$_/sqlite3" } split /:/,$ENV{PATH};
mkdir 'cut' or die $!;
symlink "$FindBin::Bin/servitor-test-sqlite","$dir/cut/sqlite3" or die $!;
{
    local $ENV{PATH} = "$dir/cut:$ENV{PATH}";
    local @ENV{qw(SERVITOR_TEST_SQLITE SERVITOR_TEST_CUT SERVITOR_TEST_CUT_MARKER)} =
        ($sqlite,'effect_receipt',"$dir/killed");
    system($cli,'step');
}
ok(-e 'killed','interrupted after publishing and before the effect receipt');
is(one('step')->{event},'effect_receipt','fresh controller recovers publication');
until_event('transition_receipt');
my @events = rows(qw(telos event list));
is(scalar @events,1+@before,'only one new publication');
is($events[-1]{approval},$final->{id},'publication carries the exact approval');
is($events[-1]{instance},$new_writer,'publication identifies the approved workflow');
my ($spec_id) = $events[-1]{subject} =~ /^telos:spec:([^:]+):1$/;
is($spec_id,$root_spec->{spec_id},'the reviewed draft became revision one of the reserved root');
put('submission',$first_request);
is(one(qw(project composer --file submission))->{id},$start,'first submission replay finds the original interview');
my $approved = one(qw(telos spec show --id),$spec_id);
is($approved->{body},$final->{request}{preview},'exact reviewed Markdown published');
is($approved->{title},$title,'title pinned to original request');
is_deeply(reply($final,'approve'),$accepted,'approval replay still works after publication');
is(one('step')->{status},'idle','no extra launch after replay');
is_deeply([rows(qw(telos event list))],\@events,'replay does not republish');

# Project edits must not relabel an already completed visit.
my $selection = decode_json(read_file('.servitor/workflows/intake.json'));
$selection->{policy}{presentation} = {label=>'New intake'};
put('.servitor/workflows/intake.json',$selection);
my $graph = one(qw(telos graph));
my %nodes = map { $_->{key} => $_ } @{$graph->{nodes}};
my @chain = map { $nodes{"workflow:$_"} } ($start,$writer,$back,$new_writer);
is_deeply([map { $_->{workflow_step} } @chain],[1..4],'visit order follows receipts');
is_deeply([map { $_->{origin_brief} } @chain],[("brief:$start") x 4],'one original brief across corrections');
ok(!exists $nodes{"brief:$writer"} && !exists $nodes{"brief:$back"} && !exists $nodes{"brief:$new_writer"},
    'forwarding the brief produces no duplicate nodes');
is($chain[0]{workflow_label},'Telos','the original label is pinned');
ok(!exists $chain[1]{decision_history},'the overview omits transcripts');
my $published = $nodes{$events[-1]{subject}};
is($published->{publisher_key},"workflow:$new_writer",'revision links to its publisher without a subscriber');
is($published->{approval},$final->{id},'revision identifies the exact approval');
ok(!exists $published->{authorization_id},'shared revision does not inherit spending authority');
my $record = one(qw(telos graph --node),"workflow:$writer");
is_deeply([map { $_->{text} } @{$record->{decision_history}}],[$feedback,$change_request],
    'the two responses stay with their respective drafts');
is_deeply([map { $_->{preview} } @{$record->{decision_history}}],
    [$review->{request}{preview},$revised->{request}{preview}],'decision history preserves both reviewed texts');
my $account = one(qw(telos graph --node),"workflow:$start");
is_deeply([map { $_->{label} } @{$account->{fields}}],['Intent','Decisions and evidence','Deliverables'],
    'selected detail uses fields declared by the pinned policy');

my $amend = submit('revise',$brief);
is(context($start,0)->{initial_refs}{project_id},one(qw(workflow instance show --id),$amend)->{refs}{project_id},
   'an unattached follow-up finds the same Project after restart');
my $amend_writer = until_event('successor_started')->{detail};
my $amend_review = question($amend_writer);
my %later = map { $_->{key} => $_ } @{one(qw(telos graph))->{nodes}};
is($later{"workflow:$amend"}{workflow_label},'New intake','new visits use updated presentation');
is($later{"workflow:$amend_writer"}{base_ref},$events[-1]{subject},'review retains the exact base revision');
is(context($amend_writer,0)->{initial_refs}{base_body},$approved->{body},'Spec amendment sees the approved base');
put('concurrent.md',"A newer operator revision.\n");
one(qw(telos spec publish --id),$spec_id,qw(--expected 1 --body-file concurrent.md));
is(one(qw(project composer --file submission))->{id},$amend,'follow-up replay after advancement keeps its interview');
reply($amend_review,'approve');
until_event('publish_intent');
my $conflict = one('step');
like($conflict->{detail},qr/Spec advanced/,'publication refuses a changed base even after approval');
is(one(qw(telos spec show --id),$spec_id)->{body},"A newer operator revision.\n",'newer revision is intact');
done_testing;
