#!/usr/bin/env perl
use strict;
use warnings;
use FindBin;
use lib "$FindBin::Bin/../lib";
use StructuredResult;
use File::Temp qw(tempdir);
use JSON::PP;
use Test::More;

my $cli = "$FindBin::Bin/../bin/servitor";
my $tmp = tempdir(CLEANUP=>1);
chdir $tmp or die $!;
system(qw(git init -q)) == 0 or die;
system(qw(git -c user.name=test -c user.email=test@localhost commit -qm base --allow-empty)) == 0 or die;
local $ENV{PATH} = "$tmp:$ENV{PATH}";
local $ENV{XDG_STATE_HOME} = "$tmp/state";
sub put { open my $f,'>',$_[0] or die $!; print {$f} $_[1]; close $f or die $! }
sub rows {
    open my $f,'-|',$cli,@_ or die $!;
    my @rows = map { decode_json($_) } <$f>;
    close $f or die "@_ failed\n";
    return @rows;
}
sub one { my ($row) = rows(@_); return $row }
system('git','init','-q','--bare',"$tmp/upstream.git") == 0 or die;
system('git','remote','add','upstream',"$tmp/upstream.git") == 0 or die;
mkdir '.servitor' or die $!;
put('.servitor/workspace.json',encode_json({provider=>'git',options=>{remote=>'upstream'}}));
put('at', "#!/bin/sh\nexec /bin/sh\n");
put('codex', <<'MOCK');
#!/usr/bin/env perl
use strict;
use warnings;
use JSON::PP;
local $/;
my $input = <STDIN>;
my ($line) = $input =~ /^(\{"contracts".*\})$/m;
my $r = decode_json($line);
open my $ctx,'-|',$ENV{SERVITOR_CLI},qw(executor context) or die $!;
my $visit = decode_json(<$ctx>);
close $ctx or die "No scheduled context";
die "Wrong dispatch context" unless $visit->{launch_id} eq $r->{launch_id} && $visit->{sequence} == $r->{sequence};
open my $trace,'-|',$ENV{SERVITOR_CLI},qw(executor trace),$visit->{instance} or die $!;
my $view = decode_json(<$trace>);
close $trace or die "No task trace";
die "Wrong task trace" unless $view->{instance}{sequence} == $r->{sequence};
my $id = '003399ac-7682-46ac-b442-60e94efd549c';
die "scheduled provider ran outside the task workspace" unless -f '.git' && $r->{task} eq $r->{work}{id};
if (!$r->{sequence}) {
    open my $draft,'>','uncommitted-draft' or die $!;
    print {$draft} "original draft\n";
    close $draft;
} else {
    die "lost on-disk work during handoff" unless -s 'uncommitted-draft';
}
my $resume = grep { $_ eq 'resume' } @ARGV;
die "missing or unexpected resume" if !!$resume != ($r->{sequence} == 2);
if ($resume) {
    open my $draft,'>','uncommitted-draft' or die $!;
    print {$draft} "revised draft\n";
    close $draft;
}
my $result = $r->{visit} eq 'review' ? {outcome=>'reject',refs=>{candidate=>$r->{refs}{candidate},findings=>'review-42'}}
    : $resume ? {outcome=>'done',refs=>{}}
    : {outcome=>'ready',refs=>{}};
die "missing rework context" if $resume && ($r->{refs}{findings} ne 'review-42' || $r->{work}{instructions} !~ /original task/);
my ($schema_path) = map { $ARGV[$_+1] } grep { $ARGV[$_] eq '--output-schema' } 0..$#ARGV;
open my $schema,'<',$schema_path or die "missing output schema";
my $branches = decode_json(<$schema>)->{properties}{result}{anyOf};
my %branches = map { %{$_->{properties}} } @$branches;
die "wrong allowed outcomes" unless join(',',sort keys %branches) eq join(',',sort keys %{$r->{outcomes}});
for my $outcome (keys %branches) {
    my $edge = $r->{outcomes}{$outcome};
    my $required = defined $edge ? $r->{contracts}{$edge} : [];
    my $refs = $branches{$outcome}{properties}{refs};
    die "schema disagrees with resolved contract" unless join(',',sort @$required) eq join(',',sort @{$refs->{required}});
}
die "worker asked for controller-issued candidate" if $r->{visit} eq 'worker' && @{$branches{ready}{properties}{refs}{required}};
my ($path) = map { $ARGV[$_+1] } grep { $ARGV[$_] eq '--output-last-message' } 0..$#ARGV;
open my $out,'>',$path or die $!;
print {$out} encode_json({result=>{$result->{outcome}=>{refs=>$result->{refs},extra_refs=>[{key=>'note',value=>'additional evidence'}]}}});
close $out or die $!;
print encode_json({type=>'thread.started',thread_id=>$id}),"\n";
MOCK
chmod 0700, 'at','codex' or die $!;
put('md','original task');
my $spec = one(qw(telos spec publish --title Task --body-file md));
my $work = one(qw(telos work create --spec-id),$spec->{id},qw(--spec-revision 1 --instructions-file md --criteria-file md));
put('def',encode_json({initial=>'worker',states=>[qw(worker review done)],terminal=>['done'],transitions=>[
    {from=>'worker',name=>'submit',to=>'review',requires=>['candidate']},
    {from=>'review',name=>'reject',to=>'worker',requires=>[qw(findings candidate)]},
    {from=>'worker',name=>'finish',to=>'done',requires=>[]}]}));
one(qw(workflow definition publish --id flow --expected 0 --file def));
my $dependency = one(qw(queue submit --ref input --provider other));
put('policy',encode_json({definition=>'flow',states=>{
    worker=>{provider=>'codex',candidate_transition=>'submit',tags=>['implementation'],prerequisites=>[$dependency->{id}],outcomes=>{ready=>'submit',done=>'finish',hold=>undef}},
    review=>{provider=>'codex',outcomes=>{reject=>'reject'}}}}));
sub start { one(qw(workflow instance start --id),$_[0],qw(--definition flow --revision 1 --ref),"work=$_[1]") }
start('a-broken','invalid-work-reference');
start('b-delivery',$work->{ref});
sub step { one(qw(step --policy policy)) }
is(step()->{state},'preparation_blocked','bad reference has its own durable blocker');
for (1..5) {step()}
my ($first) = rows(qw(action list --instance b-delivery));
is($first->{state},'linked','independent visit waits for its prerequisite');
my $item = one(qw(queue first --id),$first->{data}{queue_id});
my $broken = one(qw(trace --instance a-broken))->{visits}[0];
my $failed = one(qw(action list --instance a-broken));
is($broken->{next}{kind},'preparation','preparation failure named');
is($broken->{next}{actor},'servitor','technical failure stays with Servitor');
is($broken->{next}{reason},$failed->{blocker},'original blocker retained');
is($broken->{action}{retry_at},$failed->{retry_at},'controller retry time from action');
is_deeply([@{$broken->{retry}}{qw(action visit attempt available)}],
    [$failed->{id},0,$failed->{id},JSON::PP::true],'retry identifies the exact current attempt');
my $trace = one(qw(trace --work),$work->{ref});
is($trace->{visits}[0]{action}{id},$first->{id},'Work resolves to current dispatch');
is($trace->{visits}[0]{next}{queue_id},$item->{id},'dispatch waits for its own queue item');
my ($waiting) = grep { $_->{id} eq $item->{id} } @{$trace->{queue}};
is_deeply($waiting->{prerequisites},[{id=>$dependency->{id},state=>'pending'}],'names unresolved queue input');
is_deeply($item->{tags},['implementation'],'handoff preserves tags');
my $claim = one(qw(queue claim --id),$dependency->{id});
one(qw(queue complete --id),$dependency->{id},'--token',$claim->{token},qw(--result ready));
my $ready = one(qw(trace --instance b-delivery));
is_deeply($ready->{queue}[0]{prerequisites},[],'settled input no longer blocks this visit');
ok($ready->{queue}[0]{ready},'queue item ready before controller wakes');
for (1..65) {
    step();
    last if one(qw(workflow instance show --id b-delivery))->{state} eq 'done';
}
my @actions = sort { $a->{sequence} <=> $b->{sequence} } rows(qw(action list --instance b-delivery));
is_deeply([map { $_->{state} } @actions],[('applied') x 3],'provider results drive the review loop');
my ($original,$review,$rework) = map { $_->{data} } @actions;
is($review->{result}{refs}{note},'additional evidence','provider extras survive normalization');
my $candidate = $original->{result}{refs}{candidate};
is($candidate,$original->{workspace_revision},'submission takes candidate from the checkpoint receipt');
ok($candidate ne $rework->{workspace_revision},'later edits produce a distinct checkpoint');
is(qx(git show $candidate:uncommitted-draft),"original draft\n",'reviewed revision retains the submitted file');
is(qx(git --git-dir="$tmp/upstream.git" for-each-ref --format='%(objectname)' refs/tags/servitor/candidates),"$candidate\n",
    'project provider configuration syncs the immutable submission');
my $queue = one(qw(queue first --id),$original->{queue_id});
open my $evidence,'<',$queue->{result} or die $!;
is(decode_json(scalar <$evidence>)->{refs}{candidate},$candidate,'queue result includes controller-issued candidate');
close $evidence;
is($rework->{source_attempt},$original->{attempt_id},'rework selects the candidate-producing worker');
my $attempt = one('run','sessions',$rework->{run_id});
is($attempt->{session_mode},'resumed','scheduler reports confirmed provider resumption');
is(one('run','show',$rework->{run_id})->{attempt_id},$attempt->{attempt_id},'durable result identifies its producing attempt');
start('c-cancel',$work->{ref});
my $action;
for (1..12) {
    step();
    ($action) = rows(qw(action list --instance c-cancel));
    last if $action && $action->{state} eq 'launch_requested';
}
# Freeze a real dispatch before scheduling. Probe it in fresh processes while
# the visit and queue token stay valid but controller ownership changes.
my $data = $action->{data};
my $gate = $data->{workspace_gate};
mkdir $gate or die $!;
my $request = {map { $_=>$data->{$_} } qw(instance sequence visit task queue_id launch_id cwd work)};
put("$gate/request.json",encode_json($request));
my $guard = "$FindBin::Bin/../lib/servitor-launch-guard";
sub allowed {
    my $status = system($guard,$data->{launch_id});
    die "Unexpected launch guard status $status" unless $status == 0 || $status == (1 << 8);
    return $status == 0;
}
sub change {
    system('sqlite3',"$tmp/state/servitor/servitor.sqlite3",$_[0]) == 0 or die;
}
ok(allowed(),'current dispatch eligible before scheduler receipt');
change("UPDATE task_workspaces SET owner='other' WHERE task='$data->{task}'");
ok(!allowed(),'live queue token cannot authorize a different workspace owner');
change("UPDATE task_workspaces SET owner='$action->{id}' WHERE task='$data->{task}'");
change("UPDATE task_workspaces SET state='removing' WHERE task='$data->{task}'");
ok(!allowed(),'removing workspace refuses entry');
change("UPDATE task_workspaces SET state='open' WHERE task='$data->{task}'");
put("$gate/request.json",encode_json({%$request,queue_id=>'missing'}));
ok(!allowed(),'missing queue claim declines cleanly');
put("$gate/request.json",encode_json({%$request,launch_id=>'different'}));
ok(!allowed(),'request identity must match the launch directory');
put("$gate/request.json",encode_json($request));
change("UPDATE actions SET state='reassigning' WHERE id='$action->{id}'");
ok(!allowed(),'outgoing dispatch fenced before claim transfer');
change("UPDATE actions SET state='running' WHERE id='$action->{id}'");
ok(allowed(),'scheduled run remains eligible after launch receipt');
change("UPDATE actions SET state='launch_requested' WHERE id='$action->{id}'");
one(qw(workflow transition apply --id c-cancel --expected 0 --operation-id external --name finish));
ok(!allowed(),'superseded workflow visit declines entry');
for (1..5) { step() }
my ($closed) = grep { $_->{id} eq $action->{id} } rows(qw(telos execution list --work-id),$work->{id});
is($closed->{status},'cancelled','superseded launch closes its Telos execution');
chdir '/' or die $!;
for my $case (
    ['missing required ref', {refs=>{},extra_refs=>[]}],
    ['extra shadows required ref', {refs=>{candidate=>'a'},extra_refs=>[{key=>'candidate',value=>'b'}]}],
    ['duplicate extra ref', {refs=>{candidate=>'a'},extra_refs=>[({key=>'reason',value=>'b'}) x 2]}],
) {
    my ($label,$fields) = @$case;
    ok(!eval { StructuredResult::decode_result({done=>['candidate']},{result=>{done=>$fields}}) }, $label);
}
done_testing();
