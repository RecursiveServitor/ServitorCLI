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
        "$REAL" --git-dir="$REPO" update-ref refs/heads/specs "$RACER"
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
done_testing;
