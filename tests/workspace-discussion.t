#!/usr/bin/env perl
use strict;
use warnings;
use utf8;
use Cwd qw(abs_path);
use Encode qw(encode_utf8 decode_utf8);
use File::Temp qw(tempdir);
use FindBin;
use lib "$FindBin::Bin/../lib";
use JSON::PP;
use Test::More;
use WorkflowCheck ();
use TelosObligations ();

my $cli = abs_path("$FindBin::Bin/../bin/servitor");
my $dir = tempdir(CLEANUP=>1);
END { chdir '/' }
delete @ENV{grep { /^(?:SERVITOR|GIT)_/ } keys %ENV};
local $ENV{GIT_CONFIG_GLOBAL} = '/dev/null';
local $ENV{XDG_CONFIG_HOME} = "$dir/config";
local $ENV{XDG_STATE_HOME} = "$dir/state";
local $ENV{PATH} = "$dir:$ENV{PATH}";
local $ENV{FIXTURE} = $dir;
chdir $dir or die $!;
sub put {
    my ($path,$body,$executable) = @_;
    open my $fh,'>:raw',$path or die $!;
    print {$fh} ref $body ? encode_json($body) : encode_utf8($body);
    close $fh or die $!;
    chmod 0700,$path or die $! if $executable;
}
sub rows {
    my ($status,$out,$err) = WorkflowCheck::command('', $cli,@_);
    die "@_: $err" if $status;
    return map {decode_json($_)} split /\n/,$out;
}
sub one { (rows(@_))[0] }
sub reject {
    my ($label,$why,@args) = @_;
    my ($status,$out,$err) = WorkflowCheck::command('', $cli,@args);
    ok($status && $err =~ $why,$label) or diag $out,$err;
}
sub calls {
    open my $fh,'<',"$dir/calls" or die $!;
    return [map {decode_json($_)} <$fh>];
}
put('at',"#!/bin/sh\nsh || :\necho 'job 1 at now' >&2\n",1);
put('atq',"#!/bin/sh\nexit 0\n",1);
put('adapter',<<'SCRIPT',1);
#!/usr/bin/env perl
use strict;
use warnings;
use Cwd qw(getcwd);
use JSON::PP;
my $r = do {open my $fh,'<',$ENV{SERVITOR_EXECUTOR_REQUEST} or die $!;local $/;decode_json(<$fh>)};
my $context = $r->{workspace_project};
my $prompt = do {local $/;<STDIN>};
# A previous answer can quote the entire body. Count the snapshot digest,
# which this fixture never includes in its answers.
my $digest = $context->{snapshot}{digest};
open my $out,'>>',"$ENV{FIXTURE}/calls" or die $!;
print {$out} encode_json({cwd=>getcwd(),read_only=>$ENV{SERVITOR_READ_ONLY},context=>$context,
    once=>scalar(()=$prompt=~/\Q$digest\E/g),route=>$r->{executor_route},run=>$r->{authorization_id},
    guidance=>($prompt =~ /workspace_project\.snapshot/ ? 1 : 0),
    revisit=>($prompt =~ /workspace_project\.from\.revision/ ? 1 : 0),
    message=>$r->{initial_refs}{brief},history=>$r->{history}}),"\n";
close $out or die $!;
exit 55 if $r->{sequence} == 2 && !-e "$ENV{FIXTURE}/repaired";
my $answer = $context->{from} && !$r->{sequence}
    ? {outcome=>'ask',refs=>{question=>'Keep the new example?'}}
    : $r->{instance} eq 'before' && !$r->{sequence}
    ? {outcome=>'ask',refs=>{question=>'Example?'}}
    : {outcome=>'draft',refs=>{draft=>$context->{snapshot}{body}}};
open my $fh,'>',$ENV{SERVITOR_RESULT_FILE} or die $!;
print {$fh} encode_json($answer);
SCRIPT
my $ws = one(qw(workspace init --name lab --provider writer --subscription --executable adapter --model normal));
my $home = $ws->{directory};
my $cfg = "$home/.servitor";
# Exercise an existing installation without a project_prompt.
my $workflow = "$cfg/workflows/telos.json";
my $policy = do {open my $fh,'<',$workflow or die $!; local $/; decode_json(<$fh>)};
delete $policy->{policy}{states}{interpret}{project_prompt};
delete $policy->{policy}{states}{interpret}{revisit_prompt};
put($workflow,$policy);
my $default = {providers=>[{provider=>'writer',model=>'normal'}]};
put("$cfg/executors.json",{version=>1,executors=>{telos=>$default,analyst=>{
    providers=>[{provider=>'writer',model=>'special',effort=>'medium'}]}}});
one(qw(workspace init --name other --provider writer --executable adapter));
WorkflowCheck::git(qw(init -q -b main publisher));
WorkflowCheck::git(qw(init -q --bare -b main Market.Specification.git));
chdir 'publisher' or die $!;
one(qw(telos spec track --repository ../Market.Specification.git --branch main));
my $root = one(qw(project specification));
my ($id,$spec) = @$root{qw(project_id spec_id)};
my $first = "Market example €19.90\n";
my $second = "Market example €21.35\n";
put('body',$first);
one(qw(telos spec publish --operation-id original --title Market --draft-id),$spec,qw(--body-file body));
my @open = qw(project open --workspace lab ../Market.Specification.git --show);
my $opened = one(@open,qw(--profile analyst));
my @talk = qw(workspace telos --name lab);
my @before = (@talk,qw(--id before));
my @start = (@before,'--project',$id,'Explain');
reject('unknown Project rejected',qr/Unknown Workspace Project/,@talk,qw(--project unknown explain));
reject('no cross-Workspace access',qr/Unknown Workspace Project/,qw(workspace telos --name other --project),$id,'Explain');
one(qw(project open --workspace other ../Market.Specification.git));
reject('no implicit grant',qr/Workspace Run grants/,qw(workspace telos --name other --project),$id,'Explain');
ok(!-e "$dir/calls",'invalid requests never launch');
put('body',$second);
one(qw(telos spec publish --operation-id updated --id),$spec,qw(--expected 1 --body-file body));
my $tip = WorkflowCheck::git(qw(--git-dir=../Market.Specification.git rev-parse main));
my $question = one(@start);
is($question->{question},'Example?','Project interview asks a question');
is($question->{project}{revision},1,'uses the opened revision even after Git advances');
is($question->{project}{digest},$opened->{digest},'reports exact digest');
is($question->{project}{approval},'unverified','no approval inferred');
my $run = $question->{authorization_id};
ok($run,'independent Workspace Run');
my $updated = one(@open,qw(--profile telos));
is($updated->{revision},2,'explicit reopen advances the Workspace');
put("$cfg/executors.json",{version=>1,executors=>{telos=>$default}});
rename '../Market.Specification.git','../offline' or die $!;
is_deeply(one(@start),$question,'start replay after refresh and profile removal');
reject('cannot rebind an existing conversation',qr/Submission differs|different inputs/,@before,qw(--project other Explain));
reject('cannot detach an existing conversation',qr/Submission differs|different inputs/,@before,'Explain');
reject('a reply cannot switch Project',qr/only when starting/,@before,'--project',$id,qw(--expected 1 Yes));
my $failed = one(@before,qw(--expected 1 Yes));
ok($failed->{retry},'failed follow-up exposes retry');
put("$dir/repaired",'ok');
my $answer = one(@before,'--retry',$failed->{retry});
is($answer->{draft},$first,'retry used the original specification');
is($answer->{authorization_id},$run,'retry retains Run');
my $revision = one(@before,qw(--expected 3 Revise));
is($revision->{draft},$first,'revision also uses original context');
my $saved = one(@before,qw(--expected 5 --save));
is($saved->{state},'saved','save ends discussion');
is_deeply($saved->{project},$question->{project},'summary retained');
my $view = one(@before,'--show');
is_deeply($view->{project}{snapshot},$opened->{snapshot},'exact original snapshot available offline');
is($view->{brief},'Explain','original operator message unmodified');
my $offline = one(@before,'--preview');
is($offline->{discussion_revision},1,'offline source revision');
is($offline->{opened_revision},2,'offline comparison uses reopened snapshot');
is($offline->{approval},'unverified','offline review grants no authority');
is_deeply($offline->{changes}{narrative},{before=>$first,after=>$second},'offline comparison of exact text');
ok(!exists $offline->{current_revision},'no claim about the live publisher');
my ($code,$text,$err) = WorkflowCheck::command('',$cli,@before,'--diff');
is($code,0,'offline diff without the old provider profile') or diag $err;
like(decode_utf8($text),qr/last opened revision 2.*^-Market example €19.90\n\+Market example €21.35$/ms,
    'terminal names the cached endpoint');
reject('cannot dispatch while comparing',qr/Usage/,@before,'--diff','Explain');
reject('comparison cannot be combined with a reply',qr/Usage/,@before,qw(--preview --expected 1 Yes));
reject('comparison formats are exclusive',qr/Usage/,@before,qw(--preview --diff));
my $launches = calls();
is(scalar @$launches,4,'no calls for replay, save or inspection');
for my $call (@$launches) {
    is_deeply($call->{route},{provider=>'writer',model=>'special',profile=>'analyst',effort=>'medium'},
        'pinned local route');
    is($call->{cwd},$home,'executes in Workspace');
    ok($call->{read_only},'read-only dispatch');
    is_deeply($call->{context},{approval=>'unverified',profile=>'analyst',snapshot=>$opened->{snapshot}},
        'only the portable snapshot and discussion context go to provider');
    is($call->{once},1,'one copy of the specification in the prompt');
    ok($call->{guidance},'existing Workspace gets discussion instructions');
    is($call->{run},$run,'one Workspace Run');
}
is($launches->[2]{history}[-1]{refs}{answer},'Yes','answer history survives retry');
my $after = one(@talk,'--project',$id,qw(--id after Explain));
is($after->{draft},$second,'new conversation sees the newly opened revision offline');
isnt($after->{authorization_id},$run,'new conversation has its own Run');
is(calls()->[-1]{route}{model},'normal','new conversation gets the new profile');
my $list = one(@talk,'--list');
is_deeply([sort map { $_->{project}{revision} } @$list],[1,2],'list identifies both pinned revisions');
my @again = (@talk,qw(--id compare));
my @revisit = (@again,qw(--from before));
reject('unsaved source cannot be compared',qr/Save the Workspace brief/,@talk,qw(--id after --diff));
reject('unsaved source cannot be revisited',qr/Save the Workspace brief/,@again,qw(--from after));
reject('new conversation required',qr/new conversation ID/,@before,qw(--from before));
reject('no alternate Project',qr/Use --from/,@revisit,'--project',$id);
reject('no supplied replacement text',qr/Use --from/,@revisit,'Replace');
reject('no source on replies',qr/Use --from/,@revisit,qw(--expected 1 Yes));
reject('no competing source IDs',qr/Use --from/,@revisit,qw(--from after));
reject('source stays in its own Workspace',qr/^servitor workspace: Unknown Workspace conversation 'before' in 'other'/,
    qw(workspace telos --name other --id compare --from before));
one(@talk,qw(--id after --expected 1 --save));
reject('opening a newer revision must be explicit',qr/Reopen a newer revision/,@again,qw(--from after));
my $index = "$cfg/projects.json";
my $data = do {open my $fh,'<',$index or die $!; local $/; decode_json(<$fh>)};
my $alternate = decode_json(encode_json($data));
my $other = $alternate->{projects}{$id};
$other->{snapshot}{spec_id} = $other->{spec_id} = '12345678-4321-4abc-8765-123456789012';
delete $other->{snapshot}{digest};
$other->{snapshot}{digest} = $other->{digest} = 'sha256:'.TelosObligations::digest($other->{snapshot});
put($index,$alternate);
reject('comparison checks both identities',qr/different Project specifications/,@before,'--preview');
reject('same Project cannot switch specifications',qr/opened specification differs/,@revisit);
put($index,$data);
is(scalar @{calls()},5,'rejected sources did not dispatch');

my $conflict = one(@revisit);
is($conflict->{question},'Keep the new example?','operator chooses how to resolve conflict');
isnt($conflict->{authorization_id},$run,'revisit has independent spending');
is_deeply($conflict->{from},{id=>'before',spec_id=>$spec,revision=>1,digest=>$opened->{digest}},
    'source provenance shown separately');
is($conflict->{project}{revision},2,'revisit pins reopened revision');
my $visit = calls()->[-1];
ok($visit->{read_only} && $visit->{revisit},'existing installation receives read-only revisit prompt');
is($visit->{message},$first,'exact saved Markdown, including newline');
is_deeply($visit->{history},[],'no source messages or answers');
is_deeply($visit->{context},{approval=>'unverified',profile=>'telos',snapshot=>$updated->{snapshot},
    from=>$conflict->{from}},'only current snapshot and source identity forwarded');
is($visit->{route}{model},'normal','uses the reopened profile');
reject('pending question cannot be saved',qr/choice|answer|save/i,@again,qw(--expected 1 --save));
reject('cannot replace the source on replay',qr/Submission differs|different inputs/,@again,qw(--from after));
$data->{projects}{$id}{snapshot}{body} = 'Corrupt';
put($index,$data);
reject('comparison rejects tampered cache',qr/snapshot mismatch/,@before,'--diff');
reject('tampered cache rejected',qr/snapshot mismatch/,@talk,'--project',$id,'Explain');
is_deeply(one(@start),$saved,'recorded start survives corrupt mutable cache');
is_deeply(one(@revisit),$conflict,'recorded revisit does not consult the changed registry');
my $resolved = one(@again,qw(--expected 1 Yes));
is($resolved->{draft},$second,'operator reply resolves against the pinned target');
is($resolved->{authorization_id},$conflict->{authorization_id},'reply retains the new Run');
my $revised = one(@again,qw(--expected 3 --save));
is_deeply(one(@revisit),$revised,'saved revisit replay retains the same receipt');
is_deeply(one(@before,'--show'),$view,'original conversation unchanged');
is_deeply([map {$_->{name}} @{one(@again,'--show')->{history}}],[qw(ask answer draft save)],
    'only fresh decisions in history');
my ($listed) = grep { $_->{id} eq 'compare' } @{one(@talk,'--list')};
is_deeply($listed->{from},$conflict->{from},'list shows source identity');
is(scalar @{calls()},7,'no calls for save or replay');
rename '../offline','../Market.Specification.git' or die $!;
is_deeply(one(qw(project submit --workspace lab --from before --preview))->{changes},$offline->{changes},
    'publisher and Workspace agree for the same endpoints');
my $direct = one(qw(telos spec diff --from 1 --to 2 --json));
is_deeply([@$direct{qw(from_digest to_digest)}],[@$offline{qw(discussion_digest opened_digest)}],
    'publisher digests match both portable snapshots');
is_deeply($direct->{changes},$offline->{changes},
    'numbered publications match the offline Workspace preview');
my ($rc,$published,$error) = WorkflowCheck::command('',$cli,qw(telos spec diff --from 1 --to 2));
is($rc,0,'read published revisions directly') or diag $error;
is($published =~ s/^[^\n]+//r,$text =~ s/^[^\n]+//r,'same patch after the endpoint labels');
my $preview = one(qw(project submit --workspace lab --from compare --preview));
is($preview->{status},'ready','revised brief can be submitted separately');
is($preview->{discussion_revision},2,'submission uses the new discussion revision');
is($preview->{brief},$revised->{draft},'only the revised Markdown is offered');
is(WorkflowCheck::git(qw(--git-dir=../Market.Specification.git rev-parse main)),$tip,'no Git publication');
is(scalar rows(qw(authorization list)),0,'no Project Run created');
is(scalar rows(qw(telos work list)),0,'no Project Work');
is(scalar rows(qw(telos event list)),2,'publisher has only the fixture publications');
chdir $home or die $!;
is(scalar rows(qw(authorization list)),3,'exactly three Workspace Runs');
is(scalar rows(qw(telos spec list)),0,'no approval copied into Workspace');
done_testing();
