#!/usr/bin/env perl
use strict;
use warnings;
use File::Temp qw(tempdir);
use FindBin;
use lib "$FindBin::Bin/../lib";
use JSON::PP;
use Test::More;
use WorkflowCheck ();
use StateDB ();

my $cli = "$FindBin::Bin/../bin/servitor";
my $dir = tempdir(CLEANUP=>1);
END { chdir '/' }
delete @ENV{grep { /^SERVITOR_/ } keys %ENV};
local $ENV{XDG_STATE_HOME} = "$dir/state";
local $ENV{PATH} = "$dir:$ENV{PATH}";
my $db = "$ENV{XDG_STATE_HOME}/servitor/telos.sqlite3";
sub put {
    my ($path,$body) = @_;
    open my $fh,'>:raw',$path or die $!;
    print {$fh} ref $body ? encode_json($body) : $body;
    close $fh or die $!;
}
sub run {
    my ($status,$out,$err) = WorkflowCheck::command('',@_);
    die "@_: $err" if $status;
    return $out;
}
sub rows { map { decode_json($_) } split /\n/,run($cli,@_) }
sub one { (rows(@_))[0] }
sub reject {
    my ($why,@args) = @_;
    my ($status,undef,$err) = WorkflowCheck::command('',$cli,@args);
    ok($status && $err =~ $why,"@args rejected with diagnostic") or diag $err;
}
sub root { one(qw(project specification),@_) }
sub brief {
    my ($key) = @_;
    put($key,{id=>$key,title=>"Request $key",brief=>"Keep $key."});
    one(qw(project brief --file),$key);
    return one(qw(workflow instance show --id),$key)->{refs};
}
sub race {
    my (@cmd) = @_;
    my @children;
    for my $i (0..$#cmd) {
        my $pid = fork() // die $!;
        if (!$pid) {
            open STDOUT,'>',"$dir/out$i" or die $!;
            open STDERR,'>',"$dir/err$i" or die $!;
            exec $cli,@{$cmd[$i]} or die $!;
        }
        push @children,$pid;
    }
    my @results;
    for my $i (0..$#cmd) {
        waitpid($children[$i],0);
        my $failed = $?;
        open my $fh,'<',"$dir/".($failed ? 'err' : 'out').$i or die $!;
        local $/;
        push @results,$failed ? {error=><$fh>} : decode_json(<$fh>);
    }
    return @results;
}

put("$dir/codex","#!/bin/sh\nexit 88\n");
chmod 0700,"$dir/codex" or die $!;
run(qw(git init -q),"$dir/main");
chdir "$dir/main" or die $!;
one('init');
run(qw(git add .servitor));
run(qw(git -c user.email=test@example.invalid -c user.name=Fixture commit -qm starter));
run(qw(git worktree add -q --detach),"$dir/linked");
is(root()->{state},'unbound','inspection leaves a new Project unbound');
ok(!-f $db,'inspection creates no Telos storage');

my ($trigger) = @{one(qw(project composer))->{triggers}};
my %destination = map { $_=>$trigger->{$_} } qw(selection trigger revision);
ok($trigger->{accepts_focus},'starter advertises the optional contract selection');
put('early',{id=>'early',title=>'Ledger',brief=>'Show totals.',entity=>'report'});
reject(qr/published Project specification/,qw(project brief --file early));
put('unattached',{%destination,operation_id=>'missing-spec',text=>'Show totals.',entity=>'report'});
reject(qr/specification attachment/,qw(project composer --file unattached));
is(root()->{state},'unbound','invalid selections do not reserve a draft');
sub pair {
    my ($rev) = @_;
    my @ids = ("a$rev","b$rev");
    for my $id (@ids) {
        put($id,{%destination,operation_id=>$id,text=>"Request $id"});
        put("$id.md","Exact text of $id\n");
    }
    my @requests = race(map { [qw(project composer --file),$_] } @ids);
    is_deeply([map { $_->{state} // $_->{error} } @requests],[qw(queued queued)],'both submissions survive concurrent intake');
    my $root = root();
    my $id = $root->{spec_id};
    my @base = $rev ? ('--id',$id,'--expected',$rev) : ('--title','Guide','--draft-id',$id);
    for (@ids) {
        my $pin = decode_json(run('sqlite3',"$ENV{XDG_STATE_HOME}/servitor/servitor.sqlite3",
            "SELECT inputs FROM workflow_composer_starts WHERE operation='$_'"));
        is($pin->{project_id},$root->{project_id},'same Project identity');
        is($pin->{spec_id}//$pin->{draft_id},$id,'same specification');
        is($pin->{base_revision}//0,$rev,'exact base at submission');
        is($pin->{base_body},one(qw(telos spec show --id),$id)->{body},'includes exact prior body') if $rev;
    }
    is(scalar rows(qw(telos spec list)),0,'no publication from a provisional draft') unless $rev;
    my @commands = map { [qw(telos spec publish),@base,'--operation-id',$_,'--body-file',"$_.md"] } @ids;
    my @attempts = race(@commands);
    my $winner = $attempts[0]{error} ? 1 : 0;
    my $published = $attempts[$winner];
    is($published->{id},$id,'published the reserved root');
    is($published->{revision},$rev+1,'exactly one advance');
    like($attempts[1-$winner]{error},qr/spec_revision_conflict/,'competing stale publication rejected atomically');
    is($published->{body},"Exact text of $ids[$winner]\n",'winner preserved byte for byte');
    my $loser = $ids[1-$winner];
    my $intent = {operation_id=>$loser,inputs=>{title=>'Guide',body=>"Exact text of $loser\n",
        $rev ? (spec_id=>$id,base_revision=>$rev) : (draft_id=>$id)}};
    my ($status,$observation,$error) = WorkflowCheck::command(encode_json($intent),
        "$FindBin::Bin/../effect-providers/telos-publish-spec",'observe');
    die $error if $status;
    is(decode_json($observation)->{state},'conflict','controller sees a stale review as a conflict');
    is_deeply(one(@{$commands[$winner]}),$published,'publication receipt is replayable');
    for my $i (0,1) {
        is(one(qw(project composer --file),$ids[$i])->{id},$requests[$i]{id},'replay retains the original request');
    }
    is(scalar rows(qw(telos spec list)),1,'still one root');
    is(scalar rows(qw(telos event list)),$rev+1,'no extra event on replay or conflict');
    return $root;
}
my $initial = pair(0);
isnt($initial->{project_id},$initial->{spec_id},'Project and Spec identities are distinct');
my $before = brief('followup');
is($before->{spec_id},$initial->{spec_id},'CLI brief finds the same specification');
is($before->{base_revision},1,'CLI pins the head');
pair(1);
is_deeply(brief('followup'),$before,'CLI replay keeps its original revision and body');
put('followup',{id=>'followup',title=>'Changed',brief=>'Keep followup.'});
reject(qr/differs|different/,qw(project brief --file followup));
reject(qr/spec_revision_conflict/,qw(telos spec publish --title Other --body-file a0.md));
my $head = root();
chdir "$dir/linked" or die $!;
is_deeply(root(),$head,'linked worktree shares the entire binding');
is(brief('linked')->{base_revision},2,'linked worktree continues the same publication history');

# Two local operators choose different destinations for the same Project.
my @targets = map { "$dir/target-$_" } 0,1;
run(qw(git init -q --bare -b main),$_) for @targets;
my @attempts = race(map { [qw(telos spec migrate --branch main --operation-id),"move-$_",
    '--repository',$targets[$_]] } 0,1);
my $winner = $attempts[0]{error} ? 1 : 0;
is($attempts[$winner]{state},'completed','one migration activates');
like($attempts[1-$winner]{error},qr/Untrack the existing/,'another migration cannot replace the active writer');
is(run('git','-C',$targets[1-$winner],qw(for-each-ref refs/heads)),'','no writes to the losing branch');
chdir "$dir/main" or die $!;
is(one(qw(telos spec tracking))->{head},$attempts[$winner]{candidate},'linked worktrees share the single writer');
is_deeply(brief('followup'),$before,'pre-migration draft still replays with its original base');

mkdir "$dir/other" or die $!;
chdir "$dir/other" or die $!;
one('init');
my $other = brief('other');
isnt($other->{project_id},$initial->{project_id},'unrelated directory has its own Project');
isnt($other->{draft_id},$initial->{spec_id},'independent draft without a repository');
reject(qr/project_draft_mismatch/,qw(telos spec publish --title Other --draft-id),$head->{spec_id},'--body-file',"$dir/main/a0.md");

# Recreate a pre-upgrade state store with two independent publications.
$ENV{XDG_STATE_HOME} = "$dir/legacy-state";
$db = "$ENV{XDG_STATE_HOME}/servitor/telos.sqlite3";
mkdir "$dir/legacy" or die $!;
chdir "$dir/legacy" or die $!;
one('init');
put('body','Existing obligation');
my $older = one(qw(telos spec publish --title Older --body-file body));
put('publisher',{initial=>'review',states=>[qw(review release done)],terminal=>['done'],transitions=>[
    {from=>'review',name=>'accept',to=>'release',requires=>['candidate']},
    {from=>'release',name=>'publish',to=>'done'}]});
one(qw(workflow definition publish --id proof --expected 0 --file publisher));
one(qw(workflow instance start --definition proof --revision 1 --id previous));
put('review',{prompt=>'Approve?',subject=>'Existing obligation',preview=>'Existing obligation',choices=>[
    {id=>'approve',label=>'Publish',edge=>'accept',bind_subject=>'candidate'}]});
my $approval = one(qw(workflow decision request --id previous --expected 0 --file review));
put('answer',{expected=>0,subject=>'Existing obligation',operation_id=>'accepted',choice=>'approve'});
one(qw(workflow decision respond --id),$approval->{id},qw(--file answer));
my @visit = qw(--id previous --expected 1 --operation-id prior --name publish);
one(qw(workflow transition reserve),@visit);
my @publish = (qw(telos spec publish --title Newer --body-file body --source-instance previous
    --source-visit 1 --operation-id prior --source-approval),$approval->{id});
my $newer = one(@publish);
my $open = one(qw(workflow instance show --id previous));
my $decision = one(qw(workflow decision show --id),$approval->{id});
my $work = one(qw(telos work create --spec-id),$newer->{id},qw(--spec-revision 1 --instructions-file body --criteria-file body));
one(qw(telos execution create --id historical --ref),$work->{ref});
one(qw(telos execution update --id historical --status succeeded));
one(qw(telos evidence add --execution-id historical --kind commit --ref abc123));
my @evidence = rows(qw(telos evidence list --work-id),$work->{id});
is($evidence[0]{execution_id},'historical','pre-upgrade evidence exists');
my @history = rows(qw(telos event list));
my $resolved = one(qw(telos resolve --ref),$work->{ref});
run('sqlite3',$db,'DROP TABLE work_requests; DROP TABLE spec_contracts; DROP TABLE spec_authority; DROP TRIGGER project_specification_root; DROP TABLE project_specifications; PRAGMA user_version=6;');
is(root()->{state},'ambiguous','several independent roots require a choice');
is(run('sqlite3',$db,'PRAGMA user_version;'),"6\n",'inspection leaves the legacy schema untouched');
is_deeply([sort map { $_->{id} } @{root()->{candidates}}],[sort ($older->{id},$newer->{id})],'both candidates exposed');
put('ambiguous',{id=>'legacy',title=>'Another change',brief=>'Improve it.'});
reject(qr/Multiple Specs.*--adopt/,qw(project brief --file ambiguous));
is(run('sqlite3',$db,'PRAGMA user_version;'),"14\n",'intake upgrades the old schema');
is(scalar rows(qw(workflow instance list)),1,'ambiguous intake opens no additional workflow');
reject(qr/unknown_project_specification/,qw(project specification --adopt),$head->{spec_id});
my $adopted = root('--adopt',$older->{id});
is_deeply(root('--adopt',$older->{id}),$adopted,'adoption is idempotent');
reject(qr/project_specification_already_bound/,qw(project specification --adopt),$newer->{id});
is(brief('legacy')->{spec_id},$older->{id},'selected the older root deliberately');
put('other-base',{id=>'retarget',brief=>'Retarget.',spec_id=>$newer->{id},expected_revision=>1});
reject(qr/Attachment must belong/,qw(project brief --file other-base));
my $draft = one(qw(workflow instance show --id legacy));
run(qw(git init -q --bare -b main),"$dir/Existing.Specification");
my $transfer = one(qw(telos spec migrate --operation-id adopt --branch main --repository),"$dir/Existing.Specification");
is_deeply([map { $_->{ref} } @{$transfer->{history}}],["telos:spec:$older->{id}:1"],
    'only the adopted history migrates');
is_deeply(one(qw(workflow instance show --id legacy)),$draft,'open draft retains its inputs');
is_deeply(one(qw(workflow instance show --id previous)),$open,'visit in flight remains pinned');
is_deeply(one(qw(workflow decision show --id),$approval->{id}),$decision,'previous approval unchanged');
is_deeply(one(@publish),$newer,'a prior publication still replays on the other Spec');
one(qw(workflow transition apply),@visit);
is(one(qw(workflow instance show --id previous))->{state},'done','existing reservation can finish');
is_deeply([rows(qw(telos event list))],\@history,'original publication events unchanged');
is_deeply([rows(qw(telos evidence list --work-id),$work->{id})],\@evidence,'evidence remains on the original execution');
is_deeply(one(qw(telos resolve --ref),$work->{ref}),$resolved,'Work on the other Spec retains its exact basis');

# Schema 8 retained decision authority but had no decomposition history.
my $authority = {version=>1,decisions=>[],technical=>[
    {id=>'storage',value=>'SQLite',basis=>'Existing deployment'}]};
my $record = JSON::PP->new->canonical->encode($authority);
run('sqlite3',$db,"DROP TABLE work_requests; DROP TABLE spec_contracts;
    INSERT INTO spec_authority VALUES('$older->{id}',1,'$record');
    PRAGMA user_version=8;");
my $upgraded = brief('upgrade-eight');
is($upgraded->{base_authority},$record,'schema 8 retains the technical proposal');
ok(!exists $upgraded->{base_contracts},'upgrade does not invent a prior decomposition');
is_deeply(one(qw(telos spec contracts --id),$older->{id})->{entities},[],'older revisions have no entities');
reject(qr/Unknown contract/,qw(telos spec contracts --id),$older->{id},qw(--entity missing));
# Upgrade an actual schema 10 database, including every FK back to Work.
$ENV{XDG_STATE_HOME} = "$dir/version-ten";
$db = "$ENV{XDG_STATE_HOME}/servitor/telos.sqlite3";
local $Runs::dir = "$ENV{XDG_STATE_HOME}/servitor";
StateDB::init($db,"$FindBin::Bin/../lib/telos.sql",10);
my $wid = '88888888-0000-0000-0000-000000000001';
my $sid = '88888888-0000-0000-0000-000000000002';
my $scope = "dir:$dir/legacy";
StateDB::transaction($db,<<"SQL");
    INSERT INTO specs VALUES('$sid','$scope','Guide',1,1);
    INSERT INTO spec_revisions VALUES('$sid',1,'Complete guide',1);
    INSERT INTO work_items VALUES('$wid','$sid',1,2,2,'accepted');
    INSERT INTO work_revisions VALUES('$wid',1,'Original','Read',2),('$wid',2,'Revised','Check',3);
    INSERT INTO work_requests VALUES('$wid','{"kind":"correction"}');
    INSERT INTO work_revision_tags VALUES('$wid',2,'["guide"]');
    INSERT INTO executions(seq,project,id,work_id,work_revision,status) VALUES(1,'$scope','test','$wid',2,'succeeded');
    INSERT INTO evidence VALUES('proof',1,'test','result',NULL);
    INSERT INTO acceptances VALUES('$wid',2,5,'All entries covered');
    INSERT INTO acceptance_authorities VALUES('$wid','reviewer');
    INSERT INTO acceptance_evidence VALUES('$wid','proof');
SQL
my $migrated = one(qw(telos resolve --ref),"telos:work:$wid:2");
is($migrated->{instructions},'Revised','current Work survives the table rebuild');
ok(!exists $migrated->{contract_scope},'older instructions do not acquire an invented scope');
is($migrated->{work_request}{kind},'correction','preserve existing requests');
is_deeply($migrated->{tags},['guide'],'preserve revision tags');
is(one(qw(telos resolve --ref),"telos:work:$wid:1")->{instructions},'Original','preserve historical Work');
my $accepted = one(qw(telos work acceptance --id),$wid);
is_deeply($accepted->{evidence_ids},['proof'],'preserve evidence');
is($accepted->{authority},'reviewer','preserve acceptance authority');
is(run('sqlite3',$db,'PRAGMA foreign_key_check;'),'','all Work references resolve after schema 10 upgrade');
done_testing;
