#!/usr/bin/env perl
use strict;
use warnings;
use FindBin;
use lib "$FindBin::Bin/../lib";
use File::Temp qw(tempdir);
use Test::More;
use JSON::PP;
use WorkflowCheck ();

my $cli = "$FindBin::Bin/../bin/servitor";
my $dir = tempdir(CLEANUP=>1);
END { chdir '/' }
delete @ENV{grep { /^(?:SERVITOR|GIT)_/ } keys %ENV};
local $ENV{XDG_STATE_HOME} = "$dir/state";
local $ENV{GIT_CONFIG_GLOBAL} = '/dev/null';
chdir $dir or die $!;
sub put {
    my ($path,$body) = @_;
    open my $fh,'>:raw',$path or die $!;
    print {$fh} ref($body) ? encode_json($body) : $body;
    close $fh or die $!;
}
sub git { my $out = WorkflowCheck::git(@_); chomp $out; return $out }
sub run {
    my ($code,$out,$err) = WorkflowCheck::command('',$cli,@_);
    die "@_: $err" if $code;
    return map { decode_json($_) } split /\n/,$out;
}
sub one { (run(@_))[0] }
sub spec { one(qw(telos spec),@_) }
sub reject {
    my ($why,@args) = @_;
    my ($code,$out,$err) = WorkflowCheck::command('',$cli,qw(telos spec),@args);
    ok($code && !length($out) && $err =~ $why,"@args rejected ($why)") or diag $out,$err;
}

# Interrupt the publishing process itself, immediately before or after
# the real ref transaction. No recovery hooks in production code.
my ($real) = grep { -x $_ } map { "$_/git" } split /:/,$ENV{PATH};
mkdir 'cut' or die $!;
put('cut/git',<<'SCRIPT');
#!/bin/bash
set -eu
if [[ " $* " == *" update-ref --no-deref "* ]]; then
    if [[ $CUT == race ]]; then
        "$REAL" --git-dir="$REPO" update-ref "${RACE_REF:-refs/heads/specs}" "$RACER"
    else
        if [[ $CUT == after ]]; then "$REAL" "$@"; fi
        grep -aq '/telos' "/proc/$PPID/cmdline" || exit 78
        kill -KILL "$PPID"
        exit 1
    fi
fi
exec "$REAL" "$@"
SCRIPT
chmod 0700,'cut/git' or die $!;
sub interrupt {
    my ($when,@args) = @_;
    local @ENV{qw(PATH REAL CUT)} = ("$dir/cut:$ENV{PATH}",$real,$when);
    my ($code,undef,$err) = WorkflowCheck::command('',$cli,qw(telos spec),@args);
    is($code & 127,9,"interrupted $when Git update") or diag $err;
}

git(qw(init -q -b main Ledger));
chdir 'Ledger' or die $!;
git(qw(config user.name Fixture));
git(qw(config user.email test@example.invalid));
put('code',"unchanged\n");
git(qw(add code));
git(qw(commit -qm Initial));
my $start = git(qw(rev-parse HEAD));
git(qw(branch specs));
my @track = qw(track --embedded --repository . --branch);
reject(qr/checked out/,@track,'main');
git(qw(worktree add -q ../other specs));
reject(qr/checked out/,@track,'specs');
git(qw(worktree remove ../other));
mkdir 'subdirectory' or die $!;
reject(qr/repository root/,qw(track --repository subdirectory --branch specs));
my $target = spec(@track,'specs');
is($target->{head},$start,'pin the starting branch');
is_deeply(spec(@track,'specs'),$target,'track is repeatable');
put('code',"staged\n");
git(qw(add code));
put('code',"different working copy\n");
my $status = git(qw(status --porcelain));
put("$dir/body","First \xe2\x80\x94 publication.\r\n");
my @publish = (qw(publish --title Ledger --body-file),"$dir/body");
reject(qr/requires --operation-id/,@publish);
push @publish,qw(--operation-id first);
interrupt('before',@publish);
my $prepared = spec('tracking')->{pending};
is($prepared->{base},$start,'base pinned before Git');
is(git(qw(rev-parse specs)),$start,'branch has not moved');
ok(!spec(qw(receipt --operation-id first)),'intent is not a receipt');
is(scalar run(qw(telos event list)),0,'no visible event from preview');
is(one(qw(project specification))->{state},'draft','unpublished state stays a draft');
reject(qr/Resume pending/,qw(untrack));
reject(qr/Resume pending/,@publish[0..4],qw(--operation-id competing));
put("$dir/body","Different\n");
reject(qr/different inputs/,@publish);
put("$dir/body","First \xe2\x80\x94 publication.\r\n");
unlink "$dir/body" or die $!;
git(qw(prune --expire=now));
my $restored = spec(qw(recover --operation-id first));
is($restored->{git}{commit},$prepared->{candidate},'recover after the source file and dangling Git objects disappear');
put("$dir/body","First \xe2\x80\x94 publication.\r\n");
my $first = spec(@publish);
my $receipt = spec(qw(receipt --operation-id first));
is($first->{revision},1,'retry completes revision one');
is($receipt->{git}{commit},$prepared->{candidate},'recover precisely the prepared commit');
is($receipt->{git}{digest},$prepared->{digest},'receipt identifies the exact content');
is(git(qw(rev-parse specs)),$prepared->{candidate},'branch advanced exactly once');
is(git(qw(rev-parse HEAD)),$start,'developer branch untouched');
is(git(qw(status --porcelain)),$status,'staging and worktree intact');
is(git(qw(show specs:code)),'unchanged','index changes excluded');
is(git(qw(show specs:specification/project.md)),"First \xe2\x80\x94 publication.\r",'raw UTF-8 and CRLF');
my $id = $first->{id};

# Advance implementation code on the publication branch independently.
git(qw(worktree add -q ../implementation specs));
put('../implementation/code',"Another implementation commit\n");
git(qw(-C ../implementation commit -qam Code));
my $code_head = git(qw(rev-parse specs));
git(qw(worktree remove ../implementation));

# Exercise the real approved delivery admission path on the bound Spec.
mkdir '.servitor' or die $!;
mkdir '.servitor/providers' or die $!;
put('.servitor/providers/fixture',"#!/bin/sh\nexit 99\n");
chmod 0700,'.servitor/providers/fixture' or die $!;
git(qw(branch delivery));
put('.servitor/actualization.json',{mode=>'approved-specs',target=>'refs/heads/delivery',provider=>'fixture'});
one(qw(telos interview start --id amendment --spec-id),$id,qw(--expected 1 --brief-file),"$dir/body");
put("$dir/refs",{draft=>'Reviewed amendment',obligations=>encode_json({
    version=>1,obligations=>[{id=>'output',scope=>'repository',criterion=>'Produce a result.'}]})});
one(qw(workflow transition apply --id amendment --expected 0 --name propose --operation-id proposal --refs-file),"$dir/refs");
my $draft = one(qw(telos interview show --id amendment));
one(qw(telos interview approve --id amendment --expected 1 --operation-id approved --draft-revision),$draft->{draft_revision});
one(qw(workflow transition reserve --id amendment --expected 2 --name publish --operation-id second));
my @admit = qw(admit --interview amendment --approval approved --operation-id second);
interrupt('after',@admit);
my $pending = spec('tracking')->{pending};
is(git(qw(rev-parse specs)),$pending->{candidate},'Git landed before interruption');
is(scalar run(qw(telos delivery list)),0,'no admission until finalization');
is(scalar run(qw(telos event list)),1,'unfinished amendment is invisible to subscribers');
is(spec(qw(show --id),$id)->{revision},1,'SQLite head is still the base');
ok(!spec(qw(receipt --operation-id second)),'missing acknowledgement leaves the operation pending');
my $db = "$ENV{XDG_STATE_HOME}/servitor/telos.sqlite3";
system('sqlite3',$db,"CREATE TRIGGER stop_finish BEFORE UPDATE OF completed ON specification_writes
    BEGIN SELECT RAISE(ABORT,'interrupted final transaction'); END;") == 0 or die;
reject(qr/interrupted final transaction/,qw(recover --operation-id second));
is(scalar run(qw(telos delivery list)),0,'a failed final transaction rolls back its admission');
is(scalar run(qw(telos event list)),1,'a failed final transaction rolls back its event');
is_deeply(spec('tracking')->{pending},$pending,'the prepared operation survives SQLite rollback');
system('sqlite3',$db,'DROP TRIGGER stop_finish') == 0 or die;
my $second = spec(qw(recover --operation-id second));
is_deeply(spec(qw(recover --operation-id second)),$second,'recovering a completed write returns the same receipt');
is($second->{git}{commit},$pending->{candidate},'reconcile the landed commit');
is_deeply(spec(@admit),$second,'identical admission replay');
is_deeply(spec(qw(receipt --operation-id second)),$second,'exact admission receipt');
is(scalar run(qw(telos delivery list)),1,'exactly one delivery admission');
is(scalar run(qw(telos event list)),2,'exactly one event per publication');
is($second->{git}{base},$code_head,'unrelated code commit is preserved as the parent');
is(git(qw(rev-list --count specs)),4,'replay created no extra commit');
is_deeply(spec(qw(receipt --operation-id first)),$receipt,'earlier receipt unchanged');
ok(!spec('tracking')->{pending},'completed reservation cleared');

# Race a writer at the compare-and-swap boundary.
my @next = ('publish','--id',$id,qw(--expected 2 --operation-id third --body-file),"$dir/body");
my $base = git(qw(rev-parse specs));
git(qw(worktree add -q ../edit specs));
put('../edit/specification/project.md',"External edit\n");
git(qw(-C ../edit commit -qam Edit));
my $other = git(qw(rev-parse specs));
git(qw(worktree remove ../edit));
reject(qr/base conflict/,@next);
ok(!spec('tracking')->{pending},'pre-existing edits never reserve a write');
git(qw(update-ref refs/heads/specs),$base,$other);
{
    local @ENV{qw(PATH REAL REPO RACER CUT)} = ("$dir/cut:$ENV{PATH}",$real,"$dir/Ledger/.git",$other,'race');
    reject(qr/conflicted/,@next);
}
is(git(qw(rev-parse specs)),$other,'competing commit is preserved');
reject(qr/branch moved/,@next);
is(spec(qw(show --id),$id)->{revision},2,'conflict cannot advance SQLite');
my $reserved = spec('tracking')->{pending};
git(qw(update-ref refs/heads/specs),$base,$other);
is(spec(@next)->{revision},3,'restoring the exact base permits retry');
is(git(qw(rev-parse specs)),$reserved->{candidate},'retry reused the original proposal');
is(scalar run(qw(telos delivery list)),1,'ordinary amendments create no extra admission');
is(spec('untrack')->{state},'untracked','opt out leaves Git history intact');
reject(qr/Conflicting specification roots/,qw(track --repository . --branch specs));
is(spec(@track,'specs')->{head},$reserved->{candidate},'can reattach the matching exported branch');
spec('untrack');
is_deeply(spec(qw(receipt --operation-id second)),$second,'receipt retained after untracking');

# Rehearse cutover on the same three revisions, including the approved
# admission and its still-reserved workflow visit. Keep the old branch.
my $visit = one(qw(workflow instance show --id amendment));
my $events = [run(qw(telos event list))];
my $admissions = [run(qw(telos delivery list))];
my $work = one(qw(telos work create --spec-id),$id,qw(--spec-revision 1 --instructions-file),"$dir/body",
    '--criteria-file',"$dir/body");
one(qw(telos execution create --id original --ref),$work->{ref});
one(qw(telos execution update --id original --status succeeded));
one(qw(telos evidence add --execution-id original --kind commit --ref),$start);
my $evidence = [run(qw(telos evidence list --work-id),$work->{id})];
my $basis = one(qw(telos resolve --ref),$work->{ref});
my @migrate = qw(migrate --operation-id transfer);
my @dest = qw(--repository ../Ledger.Specification --branch main);
git(qw(init -q --bare -b main ../Ledger.Specification));
my @repo = qw(-C ../Ledger.Specification);
my @fourth = ('publish','--id',$id,qw(--expected 3 --operation-id fourth --body-file),"$dir/body");
reject(qr/base conflict/,@migrate,qw(--embedded --repository . --branch specs));
is(spec('tracking')->{state},'untracked','preflight conflict leaves no reservation');

# A rival writer changes the branch between verification and compare-and-swap.
git(qw(branch race),$start);
{
    local @ENV{qw(PATH REAL REPO RACER CUT)} = ("$dir/cut:$ENV{PATH}",$real,"$dir/Ledger/.git",$other,'race');
    local $ENV{RACE_REF} = 'refs/heads/race';
    reject(qr/conflicted/,qw(migrate --operation-id race --embedded --repository . --branch race));
}
is(git(qw(rev-parse race)),$other,'competing history survived migration');
reject(qr/branch moved/,qw(migrate --operation-id race));
is(spec(qw(migrate --operation-id race --rollback))->{state},'rolled_back','abandon a conflicted operation');
is(git(qw(rev-parse race)),$other,'rollback never rewinds the rival writer');

# Roll back a prepared transfer even after Git moved. Keep the archived
# chain and re-enable ordinary publication against the original local head.
my $archive = "../R\xc3\xb8d.Specification";
git(qw(init -q --bare -b main),$archive);
my @abort = (qw(migrate --operation-id),"r\xc3\xb8d");
interrupt('after',@abort,'--repository',$archive,qw(--branch main));
my $archived = git('-C',$archive,qw(rev-parse main));
my $rolled = spec(@abort,'--rollback');
is($rolled->{state},'rolled_back','rollback releases the local writer');
is($rolled->{operation_id},"r\x{f8}d",'operation identity survives UTF-8 round trip');
is($rolled->{candidate},$archived,'receipt identifies the archived branch tip');
is_deeply(spec(@abort),$rolled,'lost rollback response cannot reactivate the transfer');
is(spec('tracking')->{state},'untracked','original local binding restored');
is(git('-C',$archive,qw(rev-parse main)),$archived,'rollback preserves all Git history');

interrupt('before',@migrate,@dest);
my $intent = spec('tracking')->{migration};
is($intent->{operation_id},'transfer','tracking exposes migration before branch update');
is($intent->{revision},3,'complete verified history is staged');
is(git(@repo,qw(for-each-ref refs/heads)),'','no partial prefix visible in Git');
reject(qr/pending specification migration/,@fourth);
reject(qr/pending specification migration/,qw(publish --id),$id,qw(--expected 3 --body-file),"$dir/body");
reject(qr/pending specification migration/,qw(untrack));
reject(qr/pending specification migration/,@track,'specs');
reject(qr/pending specification migration/,qw(migrate --operation-id rival),@dest);
reject(qr/another destination/,@migrate,qw(--embedded --repository . --branch specs));
is_deeply(spec(@next),spec(qw(show --id),$id),'prior publication still replays during migration');
git(@repo,qw(prune --expire=now));
system('sqlite3',$db,"UPDATE spec_revisions SET body=body||'!' WHERE revision=2;")==0 or die;
reject(qr/history differs/,@migrate);
system('sqlite3',$db,"UPDATE spec_revisions SET body=substr(body,1,length(body)-1) WHERE revision=2;")==0 or die;
interrupt('after',@migrate);
is(git(@repo,qw(rev-parse main)),$intent->{candidate},'recreated exact chain after pruning and lost Git response');
is_deeply(spec('tracking')->{migration},$intent,'pending until activation commits');
reject(qr/pending specification migration/,@fourth);
system('sqlite3',$db,"CREATE TRIGGER stop_activation BEFORE UPDATE OF state ON specification_migrations
    BEGIN SELECT RAISE(ABORT,'cutover interrupted'); END;")==0 or die;
reject(qr/cutover interrupted/,@migrate);
is_deeply(spec('tracking')->{migration},$intent,'no active target if final transaction fails');
system('sqlite3',$db,'DROP TRIGGER stop_activation')==0 or die;
my $migration = spec(@migrate);
is($migration->{state},'completed','resume the prepared migration');
is_deeply(spec(@migrate,@dest),$migration,'identical destination replays the original receipt');
is(spec('tracking')->{head},$intent->{candidate},'cutover binds the verified tip');
is(git(@repo,qw(rev-list --count main)),3,'one commit per revision, no duplicate imports');
is_deeply([map { $_->{ref} } @{$migration->{history}}],[map { $_->{subject} } @$events],
    'every migrated commit maps to the original event subject');
is_deeply([run(qw(telos event list))],$events,'no publication event replayed');
is_deeply([run(qw(telos delivery list))],$admissions,'no new admission');
is_deeply(spec(qw(receipt --operation-id second)),$second,'preserve approved receipt and original Git provenance');
is_deeply(one(qw(workflow instance show --id amendment)),$visit,'reserved workflow visit remains unchanged');
is_deeply(one(qw(telos resolve --ref),$work->{ref}),$basis,'original Work still resolves to its exact basis');
is_deeply([run(qw(telos evidence list --work-id),$work->{id})],$evidence,'evidence remains on its original execution');
reject(qr/Untrack/,qw(migrate --operation-id other),@dest);
reject(qr/Already migrated/,@migrate,'--rollback');
is(spec(@fourth)->{revision},4,'continue normal publication');
is(git(@repo,qw(rev-parse main^)),$intent->{candidate},'new publication extends migrated history');
is_deeply(spec(@migrate),$migration,'late replay leaves the later head in place');
is(git(@repo,qw(rev-list --count main)),4,'late replay adds no commits');
is(git(qw(rev-parse specs)),$reserved->{candidate},'former branch stays put');

# A first admission uses the draft reserved by tracking on a fresh Project.
chdir $dir or die $!;
git(qw(init -q -b main Fresh));
git(qw(init -q --bare -b main Fresh.Specification));
chdir 'Fresh' or die $!;
spec(qw(track --repository ../Fresh.Specification --branch main));
my $draft_id = one(qw(project specification))->{spec_id};
mkdir '.servitor' or die $!;
mkdir '.servitor/providers' or die $!;
put('.servitor/providers/fixture',"#!/bin/sh\nexit 99\n");
chmod 0700,'.servitor/providers/fixture' or die $!;
put('.servitor/actualization.json',{mode=>'approved-specs',target=>'refs/heads/delivery',provider=>'fixture'});
one(qw(telos interview start --id first --title Fresh --brief-file),"$dir/body");
one(qw(workflow transition apply --id first --expected 0 --name propose --operation-id proposal --refs-file),"$dir/refs");
my $review = one(qw(telos interview show --id first));
one(qw(telos interview approve --id first --expected 1 --operation-id approved --draft-revision),$review->{draft_revision});
one(qw(workflow transition reserve --id first --expected 2 --name publish --operation-id fresh));
my @initial = qw(admit --interview first --approval approved --operation-id fresh);
my $admission = spec(@initial);
is($admission->{spec_id},$draft_id,'initial admission uses the reserved Project identity');
is_deeply(spec(@initial),$admission,'initial admission replay returns the same receipt');
is(scalar run(qw(telos delivery list)),1,'one initial admission');
is(git(qw(-C ../Fresh.Specification rev-list --count main)),1,'one initial commit');

# After rollback a Project can publish again without a Git destination.
chdir $dir or die $!;
mkdir 'local' or die $!;
chdir 'local' or die $!;
my $local = spec(qw(publish --title Local --body-file),"$dir/body");
one(qw(project specification --adopt),$local->{id});
git(qw(init -q --bare -b main ../local.git));
interrupt('after',qw(migrate --operation-id cancel --repository ../local.git --branch main));
spec(qw(migrate --rollback --operation-id cancel));
is(spec(qw(publish --id),$local->{id},qw(--expected 1 --body-file),"$dir/body")->{revision},2,
    'rollback restores ordinary SQLite publication even without an operation ID');
is(git(qw(-C ../local.git rev-list --count main)),1,'rolled-back destination receives no new publications');
done_testing;
