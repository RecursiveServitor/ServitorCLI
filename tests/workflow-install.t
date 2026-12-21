#!/usr/bin/env perl
use strict;
use warnings;
use Cwd qw(abs_path);
use File::Path qw(make_path);
use File::Temp qw(tempdir);
use FindBin;
use lib "$FindBin::Bin/../lib";
use JSON::PP;
use Test::More;
use POSIX ();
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
sub json { decode_json(read_file($_[0])) }
sub catalog { one(qw(workflow catalog)) }
sub install {
    my ($request,$expected) = @_;
    put('request',$request);
    open my $fh,'-|',$cli,qw(workflow install --file request) or die $!;
    my $receipt = decode_json(<$fh>);
    my $ok = close $fh;
    die explain $receipt unless !!$ok == !!$expected && !!$receipt->{ok} == !!$expected;
    return $receipt;
}
sub brief {
    my ($id) = @_;
    put('brief',{id=>$id,title=>'A new assignment',brief=>'Prepare the field guide.'});
    return one(qw(project brief --file brief));
}
sub head { one(qw(workflow instance show --id),$_[0]) }
sub transitions { [rows(qw(workflow transition history --id),$_[0])] }
my $path = '.servitor/workflows.json';
sub change {
    my ($edit) = @_;
    my $registry = json($path);
    $edit->($registry);
    put($path,$registry);
}
my $empty = catalog();
is_deeply($empty->{workflows},{},'no implicit selections');
my $example = $empty->{examples}{'draft-review'}{artifact};
is($example->{id},'draft-review','portable example available before initialization');
ok(!-e $path,'inspection does not create project files');
my $grant = {executor_profiles=>['default']};
put($path,{version=>1,workflows=>{},installation=>{writing=>$grant,other=>$grant}});
put('.servitor/executors.json',{version=>1,executors=>{map { $_=>{providers=>[{provider=>'scripted'}]} } qw(default extra)}});
put('.servitor/resources.json',{version=>1,providers=>{scripted=>'plan'},resources=>{plan=>{}}});
put('.servitor/run-defaults.json',{version=>1,grants=>{plan=>{access=>'subscription'}}});
put('at',"#!/bin/sh\nsh || :\necho 'job 1 at now' >&2\n",1);
put('.servitor/providers/scripted',<<'PROVIDER',1);
#!/bin/sh
set -eu
cat >/dev/null
"$SERVITOR_CLI" executor context > "$FIXTURE/context"
cp "$FIXTURE/result" "$SERVITOR_RESULT_FILE"
PROVIDER
put('candidate',$example);
my $report = one(qw(workflow check writing --file candidate));
ok($report->{ok} && !defined $report->{expected},'valid example is checkable for an absent selection');
ok(!-e '.servitor/installed','candidate check publishes nothing');

# Intercept only the registry rename, in the test child. Exercise the
# actual project writer and controller without a production fault switch.
put('Cut.pm',<<'CUT');
package Cut;
use POSIX ();
BEGIN { *CORE::GLOBAL::rename = sub {
    my ($from,$to) = @_;
    return CORE::rename($from,$to) unless $to eq "$ENV{FIXTURE}/.servitor/workflows.json";
    POSIX::_exit(73) if $ENV{CUT} eq 'before';
    CORE::rename($from,$to) or die $!;
    POSIX::_exit(74);
}; }
1;
CUT
sub interrupt {
    my ($when,@args) = @_;
    local $ENV{PERL5OPT} = "-I$dir -MCut";
    local $ENV{CUT} = $when;
    is(system($cli,@args)>>8,$when eq 'before' ? 73 : 74,"interrupted $when the registry switch");
}

my $request = {selection=>'writing',operation_id=>'first',expected=>undef,artifact=>$example};
put('request',$request);
{
    local $ENV{SERVITOR_EXECUTOR_REQUEST}='context';
    ok(system($cli,qw(workflow install --file request)) != 0,'executor context cannot issue operator writes directly');
}
interrupt('before',qw(workflow install --file request));
ok(-f ".servitor/installed/$report->{digest}.json",'artifact durable before pointer changes');
is_deeply(catalog()->{workflows},{},'no half-installed selection');
my $first = install($request,1);
is($first->{digest},$report->{digest},'installation uses checked content');
is_deeply(install($request,1),$first,'lost receipt replays');
require WorkflowInstall;
my $obstruction = 'Corrective Work is no longer open.';
my $unexpected_validation = sub { die 'unexpected installation validation' };
my $registry_before = read_file($path);
is_deeply(WorkflowInstall::apply($root,$unexpected_validation,$request,undef,$obstruction),
    $first,'obsolete continuation can recover its committed installation receipt');
my $obsolete = WorkflowInstall::apply($root,$unexpected_validation,
    {%$request,operation_id=>'obsolete',expected=>$first->{revision}},undef,$obstruction);
ok(!$obsolete->{ok},'obsolete continuation cannot commit a new installation');
is($obsolete->{error},$obstruction,'rejected installation retains the Work obstruction');
is(read_file($path),$registry_before,'replay and rejection preserve the registry');
is(catalog()->{workflows}{writing}{revision},$first->{revision},'catalog provides expected revision');
ok(one(qw(workflow check writing))->{ok},'installed example checks normally');
my $copy = decode_json(encode_json($example));
$copy->{policy}{states}{draft}{prompt} = "Write a concise guide. \x{2603}";
like(install({%$request,artifact=>$copy},0)->{error},qr/Conflicting/,'same operation cannot replace different content');
like(install({%$request,expected=>$first->{revision}},0)->{error},qr/Conflicting/,'operation binds prior revision');
like(install({%$request,operation_id=>'overwrite'},0)->{error},qr/conflict/,'creation cannot overwrite');
like(install({%$request,selection=>'protected',operation_id=>'unknown'},0)->{error},qr/not authorized/,'selection requires an explicit grant');
my $edit = {%$request,expected=>$first->{revision},operation_id=>'edit',artifact=>$copy};
my $before = read_file($path);
for my $bad (
    sub { delete $_[0]{expected} },
    sub { $_[0]{run_overrides} = {} },
    sub { $_[0]{artifact}{definition}{initial} = 'gone' },
    sub { $_[0]{artifact}{policy}{states}{draft}{outcomes}{written} = 'nowhere' },
    sub { delete $_[0]{artifact}{policy}{states}{review} },
    sub { $_[0]{artifact}{policy}{children} = {} },
    sub { $_[0]{artifact}{children} = {hidden=>$example} },
    sub { $_[0]{artifact}{policy}{states}{draft}{executor_profile} = 'extra' },
    sub { $_[0]{artifact}{policy}{states}{draft}{recovery} = {verify=>'/bin/true'} },
    sub { $_[0]{artifact}{subscriptions} = [{id=>'autostart'}] },
    (map { my $k=$_; sub { $_[0]{artifact}{policy}{states}{review}{$k}='untrusted' } }
        qw(provider executor provider_ref effect publish_ref publish_ref_input followups handoff workflow_install workflow_catalog))
) {
    my $candidate = decode_json(encode_json($edit));
    $bad->($candidate);
    ok(install($candidate,0)->{error},'rejects invalid candidate or additional authority');
}
is(read_file($path),$before,'all rejections leave the registry untouched');
my $edited = install($edit,1);
is_deeply(json($edited->{previous}),$example,'exact previous artifact retained');
is_deeply(catalog()->{workflows}{writing}{artifact},$copy,'edited workflow portable including Unicode');
is_deeply(install($request,1),$first,'old result survives a newer installation');
is(catalog()->{workflows}{writing}{revision},$edited->{revision},'replay never rolls back the live pointer');

my $new = {version=>1,id=>'handmade',definition=>{initial=>'choose',states=>[qw(choose done)],
    terminal=>['done'],transitions=>[{name=>'accept',from=>'choose',to=>'done'}]},
    policy=>{states=>{choose=>{decision=>{prompt=>'Original?',choices=>[{id=>'ok',label=>'Yes',edge=>'accept'}]}}}}};
my $invalid = decode_json(encode_json($new));
$invalid->{policy}{states}{choose}{decision}{choices}[0]{bind_subject}='missing';
like(install({%$edit,operation_id=>'bad-choice',expected=>$edited->{revision},artifact=>$invalid},0)->{error},qr/Missing decision subject/,'invalid decision binding rejected');
my $create = {selection=>'other',expected=>undef,operation_id=>'new',artifact=>$new};
my $fresh = install($create,1);
change(sub { $_[0]{entry_points}{brief}='other' });
my $old = brief('old');
is($old->{definition},$fresh->{definition},'newly authored workflow starts');
my @pids;
for my $i (1..2) {
    my $r = decode_json(encode_json($create));
    $r->{expected} = $fresh->{revision};
    $r->{operation_id} = "race-$i";
    $r->{artifact}{policy}{states}{choose}{decision}{prompt} = "Changed $i?";
    put("race$i",$r);
    my $pid = fork() // die $!;
    if (!$pid) {
        open STDOUT,'>',"response$i" or POSIX::_exit(2);
        exec $cli,qw(workflow install --file),"race$i" or POSIX::_exit(3);
    }
    push @pids,$pid;
}
my @statuses = map { waitpid($_,0); $?>>8 } @pids;
is_deeply([sort @statuses],[0,1],'exactly one competing writer wins');
my ($winner) = grep { $_->{ok} } map { json("response$_") } 1..2;
is($winner->{revision},catalog()->{workflows}{other}{revision},'winning revision is current');
is($winner->{definition},$old->{definition},'policy-only changes retain the same state machine');
my $pending = until_event('decision_requested');
is(one(qw(workflow decision show --id),$pending->{decision})->{request}{prompt},'Original?','running visit retains its pinned policy');
brief('next');
$pending = until_event('decision_requested');
like(one(qw(workflow decision show --id),$pending->{decision})->{request}{prompt},qr/^Changed/,'new visit uses replacement');

# A scheduled designer can see the catalog. Only a separate, project-owned
# stage can apply the specific proposal from the immediately preceding edge.
my $designer = {version=>1,id=>'designer',
    definition=>{initial=>'inspect',states=>[qw(inspect adopt done)],terminal=>['done'],transitions=>[
        {name=>'offer',from=>'inspect',to=>'adopt',requires=>['proposal']},
        {name=>'keep',from=>'adopt',to=>'done',requires=>['installation']},
        {name=>'revise',from=>'adopt',to=>'inspect',requires=>['installation']},
    ]},policy=>{states=>{
        inspect=>{workflow_catalog=>JSON::PP::true,executor_profile=>'default',outcomes=>{ready=>'offer'}},
        adopt=>{workflow_install=>{selections=>['writing'],request_ref=>'proposal',installed=>'keep',rejected=>'revise'}},
    }}};
put('design.json',$designer);
change(sub { $_[0]{workflows}{design}='design.json'; $_[0]{entry_points}{brief}='design' });
{
    local $designer->{definition}{transitions}[1]{requires}=['unavailable'];
    put('design.json',$designer);
    ok(system($cli,qw(workflow check design)) != 0,'invalid receipt transition fails static check');
}
put('design.json',$designer);
ok(one(qw(workflow check design))->{ok},'designer checks with explicit installation scope');
sub propose {
    my ($selection,$expected,$artifact) = @_;
    my $proposal = {selection=>$selection,expected=>$expected,artifact=>$artifact};
    put('result',{outcome=>'ready',refs=>{proposal=>JSON::PP->new->encode($proposal)}});
    until_event('transition_receipt');
    return until_event('installation_intent');
}
my $run = brief('author')->{authorization_id};
ok($run,'designer runs under a measured grant');
propose('other',$winner->{revision},$example);
my $ctx = json('context');
is($ctx->{authorization_id},$run,'scheduled visit retains the Run');
is($ctx->{workflow_catalog}{workflows}{writing}{revision},$edited->{revision},'executor sees the expected selection');
is_deeply($ctx->{workflow_catalog}{examples}{'draft-review'}{artifact},$example,'executor sees the example');
until_event('installation_rejected');
until_event('transition_receipt');
my $feedback = decode_json(transitions('author')->[-1]{refs}{installation});
like($feedback->{error},qr/outside pinned/,'project grant alone does not grant another workflow permission');
is(head('author')->{state},'inspect','rejection routes back to the executor');
is(catalog()->{workflows}{other}{revision},$winner->{revision},'out-of-scope proposal did not mutate selection');

# Expanding a project grant later must not enlarge an earlier visit's scope.
change(sub { push @{$_[0]{installation}{writing}{executor_profiles}},'extra' });
my $wider = decode_json(encode_json($example));
$wider->{policy}{states}{draft}{executor_profile} = 'extra';
propose('writing',$edited->{revision},$wider);
until_event('installation_rejected');
until_event('transition_receipt');
like(decode_json(transitions('author')->[-1]{refs}{installation})->{error},qr/Unauthorized executor/,'grant expansion does not leak into pinned policy');

propose('writing',$edited->{revision},$example);
change(sub { $_[0]{installation}{writing}{executor_profiles}=[] });
until_event('installation_rejected');
until_event('transition_receipt');
like(decode_json(transitions('author')->[-1]{refs}{installation})->{error},qr/Unauthorized executor/,'revoked profile is refused before writing');
change(sub { $_[0]{installation}{writing}=$grant });
my $intent = propose('writing',$edited->{revision},$example);
my $op = $intent->{action};
is(one(qw(workflow transition reservation --id author --expected 7))->{operation_id},$op,'installation reserves the originating visit');
interrupt('after','step');
my $committed = json($path)->{installations}{$op};
ok($committed->{ok},'selection and receipt survive interruption together');
isnt($committed->{revision},$first->{revision},'restoring identical content still advances the revision');
is($committed->{revision},catalog()->{workflows}{writing}{revision},'commit points to intended workflow');

# A different writer can advance before the interrupted controller returns.
my $later = install({%$edit,operation_id=>'later',expected=>$committed->{revision}},1);
until_event('installation_receipt');
until_event('transition_receipt');
is(head('author')->{state},'done','controller acknowledges installation without another design visit');
is_deeply(decode_json(transitions('author')->[-1]{refs}{installation}),$committed,'exact original receipt handed to workflow');
is(catalog()->{workflows}{writing}{revision},$later->{revision},'recovery leaves intervening update intact');
is(head('author')->{authorization_id},$run,'no new Run or grant created by installation');

# Mutable project files and the optional example catalog use the same
# portable artifact format, without redirecting the original source.
put('local.json',$new);
change(sub {
    $_[0]{workflows}{local} = 'local.json';
    $_[0]{examples} = {editable=>'local.json'};
    $_[0]{installation}{local} = $grant;
});
my $local = catalog();
is_deeply($local->{examples}{editable}{artifact},$new,'project can select its own examples');
my $replace = {selection=>'local',artifact=>$example,operation_id=>'manual',expected=>$local->{workflows}{local}{revision}};
$new->{policy}{states}{choose}{decision}{prompt}='Edited between inspection and submission?';
put('local.json',$new);
like(install($replace,0)->{error},qr/conflict/,'hand edit without a path change invalidates the expectation');
$replace->{expected} = catalog()->{workflows}{local}{revision};
my $replacement = install($replace,1);
put('local.json',$example);
is_deeply(json($replacement->{previous}),$new,'prior snapshot survives changes to the original path');
is_deeply(catalog()->{workflows}{local}{artifact},$example,'live selection resolves independently');

# Change the state machine while a review is still open. The old decision
# must remain applicable under its original definition and Run.
my $changed = install({%$create,operation_id=>'new-structure',expected=>$winner->{revision},artifact=>$example},1);
isnt($changed->{definition},$old->{definition},'different state machine gets a separate definition');
my $question = one(qw(workflow decision list --id old --open));
put('answer',{expected=>0,operation_id=>'finish-old',choice=>'ok'});
one(qw(workflow decision respond --id),$question->{id},qw(--file answer));
is(head('old')->{definition},$old->{definition},'old instance still owns its definition');
is(head('old')->{state},'done','old decision still resolves after replacement');
change(sub { $_[0]{entry_points}{brief}='other' });
my $replacement_run = brief('new-start');
is($replacement_run->{definition},$changed->{definition},'fresh instance starts the replacement');
put('result',{outcome=>'written',refs=>{document=>'Field guide'}});
until_event('transition_receipt');
is(head('new-start')->{state},'review','installed workflow dispatches via the existing executor profile');
is(json('context')->{authorization_id},$replacement_run->{authorization_id},'new dispatch retains its own Run');
put('result',{outcome=>'accepted',refs=>{assessment=>'Matches the brief'}});
until_event('transition_receipt');
is(head('new-start')->{state},'done','installed example completes');
# The budget belongs to the Project. Neither installation nor a subsequent
# edit should copy the resolved limit back into the portable artifact.
my $doc = $empty->{examples}{'document-delivery'}{artifact};
my $rule = $doc->{policy}{states}{review}{delivery_check};
sub review_budget {
    my ($check) = @_;
    my ($review) = grep { $_->{stage} eq 'review' } @{$check->{stages}};
    return $review->{attempt_timeout_seconds};
}
put('candidate',$doc);
my $plain = one(qw(workflow check writing --file candidate));
is(review_budget($plain),undef,'no time limit by default');
put('parent.json',{%$example,children=>{guide=>$doc}});
change(sub { $_[0]{workflows}{parent} = 'parent.json' });
my $parent_revision = catalog()->{workflows}{parent}{revision};
change(sub { $_[0]{verification} = {attempt_timeout_seconds=>30} });
isnt(catalog()->{workflows}{parent}{revision},$parent_revision,'nested check changes the selection revision');
my ($child) = grep { $_->{workflow} eq 'parent/guide' && $_->{stage} eq 'review' }
    @{one(qw(workflow check parent))->{stages}};
is($child->{attempt_timeout_seconds},30,'nested check inherits the ceiling');
my $timed = one(qw(workflow check writing --file candidate));
is(review_budget($timed),30,'candidate check sees the project limit');
is($timed->{digest},$plain->{digest},'same portable candidate digest across budget changes');
is($timed->{expected},$plain->{expected},'unrelated workflow keeps its revision');
ok(!grep({ $_->{stage} eq 'write' && exists $_->{attempt_timeout_seconds} } @{$timed->{stages}}),
    'writing has no deadline');
my $created = install({selection=>'writing',operation_id=>'delivery',expected=>$timed->{expected},artifact=>$doc},1);
is(review_budget(one(qw(workflow check writing))),30,'installed workflow resolves the same deadline');
is_deeply(catalog()->{workflows}{writing}{artifact},$doc,'no deadline written into original');
my $before_retry = catalog()->{workflows}{writing}{revision};
change(sub { $_[0]{verification}{timeout_retries}=0 });
isnt(catalog()->{workflows}{writing}{revision},$before_retry,'explicit zero changes the selection revision');
my ($zero) = grep { $_->{stage} eq 'review' } @{one(qw(workflow check writing))->{stages}};
is($zero->{timeout_retries},0,'workflow inspection reports explicit zero');
change(sub { delete $_[0]{verification}{timeout_retries} });
change(sub { $_[0]{verification}{attempt_timeout_seconds} = 20 });
my $update = {selection=>'writing',operation_id=>'update-budget',expected=>$created->{revision},artifact=>$doc};
like(install($update,0)->{error},qr/conflict/,'a stale delivery revision cannot overwrite changed policy');
$update->{expected} = catalog()->{workflows}{writing}{revision};
$rule->{attempt_timeout_seconds} = 40;
install($update,1);
is(review_budget(one(qw(workflow check writing))),20,'revision cannot extend the Project budget');
is_deeply(catalog()->{workflows}{writing}{artifact},$doc,'the longer declared limit remains portable');
$rule->{attempt_timeout_seconds} = 5;
put('candidate',$doc);
is(review_budget(one(qw(workflow check writing --file candidate))),5,'stricter workflow deadline wins');
$rule->{attempt_timeout_seconds} = '40';
like(install({%$update,operation_id=>'invalid-time',expected=>catalog()->{workflows}{writing}{revision}},0)->{error},
    qr/attempt_timeout_seconds/,'Project limit cannot hide invalid workflow input');
my $reader = decode_json(encode_json($example));
$reader->{policy}{states}{review}{recovery} = {read_only=>JSON::PP::true,timeout_retries=>1,
    attempt_timeout_seconds=>80};
my $read_request = {selection=>'writing',operation_id=>'read-only',artifact=>$reader,
    expected=>catalog()->{workflows}{writing}{revision}};
my $installed = install($read_request,1);
is(review_budget(one(qw(workflow check writing))),80,'read-only policy separate from verification limit');
put('parent.json',{%$example,children=>{guide=>$reader}});
my $before_limit = catalog()->{workflows}{parent}{revision};
change(sub { $_[0]{read_only} = {attempt_timeout_seconds=>12} });
my $with_limit = catalog();
isnt($with_limit->{workflows}{parent}{revision},$before_limit,'nested read-only workflow revision tracks ceiling');
is_deeply($with_limit->{workflows}{writing}{artifact},$reader,'portable artifact unchanged');
my ($design) = grep { $_->{workflow} eq 'parent/guide' && $_->{stage} eq 'review' }
    @{one(qw(workflow check parent))->{stages}};
is_deeply([@$design{qw(attempt_timeout_seconds timeout_retries)}],[12,1],'child inherits ceiling with own retries');
like(install({%$read_request,operation_id=>'stale-read',expected=>$installed->{revision}},0)->{error},
    qr/conflict/,'changed Project ceiling invalidates stale replacement');
change(sub { $_[0]{read_only}{timeout_retries} = 4 });
ok(system($cli,qw(workflow catalog)) != 0,'Project cannot grant retries');
change(sub { delete $_[0]{read_only} });
for my $bad (undef,{},[],{attempt_timeout_seconds=>0},{attempt_timeout_seconds=>'2'},
        {attempt_timeout_seconds=>3,followups=>5},{timeout_retries=>0},
        map { {attempt_timeout_seconds=>3,timeout_retries=>$_} }
            (undef,-1,1.5,'0',1000000000,JSON::PP::true)) {
    change(sub { $_[0]{verification} = $bad });
    ok(system($cli,qw(workflow catalog)) != 0,'reject malformed Project verification policy');
}
done_testing;
