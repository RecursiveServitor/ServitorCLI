#!/usr/bin/env perl
use strict;
use warnings;
use FindBin;
use lib "$FindBin::Bin/../lib";
use File::Temp qw(tempdir);
use JSON::PP;
use Test::More;
use PortableSpecification ();
use WorkflowCheck ();

my $cli = "$FindBin::Bin/../bin/servitor";
my $dir = tempdir(CLEANUP=>1);
local %ENV = (HOME=>$dir,PATH=>'/usr/bin:/bin',XDG_CONFIG_HOME=>"$dir/config",XDG_STATE_HOME=>"$dir/state");
my $repo = "$dir/local project";
WorkflowCheck::git(qw(init -q -b main),$repo);
sub git {
    my $out = WorkflowCheck::git('-C',$repo,@_);
    chomp $out;
    return $out;
}
git(qw(config user.name Fixture));
git(qw(config user.email fixture@example.invalid));
sub put {
    my ($path,$bytes) = @_;
    open my $fh,'>:raw',"$repo/$path" or die $!;
    print {$fh} $bytes or die $!;
    close $fh or die $!;
}
sub commit {
    git(qw(add -A));
    git(qw(commit -qm),$_[0]);
    return git(qw(rev-parse HEAD));
}
sub publish {
    my ($prefix,$rev,$body,$project,$spec) = @_;
    my $doc = PortableSpecification::from_publication($project//'project',
        {id=>$spec//'spec',title=>'Ledger',revision=>$rev,body=>$body});
    my $files = PortableSpecification::files($doc);
    put("$prefix$_",$files->{$_}) for keys %$files;
    return commit($body);
}
sub compare {
    my ($path,@args) = @_;
    my ($status,$out,$err) = WorkflowCheck::command('',$cli,qw(telos spec diff --json --repository),$path,@args);
    die "@args: $err" if $status;
    return decode_json($out);
}
sub reject {
    my ($reason,@args) = @_;
    my ($status,$out,$err) = WorkflowCheck::command('',$cli,qw(telos spec diff --json --repository),@args);
    ok($status && !length($out) && $err =~ $reason,"refuse @args ($reason)") or diag $out,$err;
}

sub history {
    my ($path,@args) = @_;
    my ($status,$out,$err) = WorkflowCheck::command('',$cli,qw(telos spec history --json --repository),$path,@args);
    die "@args: $err" if $status;
    return decode_json($out);
}
sub reject_history {
    my ($reason,@args) = @_;
    my ($status,$out,$err) = WorkflowCheck::command('',$cli,qw(telos spec history --json),@args);
    ok($status && !length($out) && $err =~ $reason,"no partial history for @args ($reason)") or diag $out,$err;
}
my @here = ('--repository',$repo);
put('project.md','Notes before adoption');
my $before = commit('Notes');
reject_history(qr/No portable specification/,@here);
reject_history(qr/Missing --repository/);

my $one = publish('',1,'First');
git(qw(tag -a opening -m Opening));
git(qw(rm -q project.md specification.json .gitattributes));
mkdir "$repo/specification" or die $!;
my $two = publish('specification/',2,'Second');
put('code','implementation only');
my $three = commit('Code');
my $pair = compare($repo,qw(--from opening --to HEAD^));
is_deeply([@$pair{qw(from_commit to_commit from_revision to_revision approval)}],
    [$one,$two,1,2,'unverified'],'peel annotated tag and detect a layout change');
my $equal = compare($repo,qw(--from HEAD~1));
is($equal->{to_commit},$three,'default target uses the selected HEAD');
is($equal->{from_digest},$equal->{to_digest},'unrelated commits preserve the same snapshot');
my $bare = "$dir/bare.git";
my $linked = "$dir/linked";
WorkflowCheck::git(qw(clone -q --bare --no-local),$repo,$bare);
git(qw(worktree add -q --detach),$linked,$two);
is_deeply(compare($bare,qw(--from HEAD~2 --to HEAD^1)),$pair,'bare Git snapshot comparison');
is_deeply(compare($linked,qw(--from HEAD^)),$pair,'linked worktree uses its own HEAD');

my $found = history($repo);
is_deeply($found,{approval=>'unverified',project_id=>'project',spec_id=>'spec',tip_commit=>$three,
    history=>[{revision=>1,commit=>$one,digest=>$pair->{from_digest}},
              {revision=>2,commit=>$two,digest=>$pair->{to_digest}}]},
    'skip pre-adoption and code-only commits, keep the first commit in each layout');
is_deeply(history($bare),$found,'same history in bare repository');
is_deeply(history($linked),{%$found,tip_commit=>$two},'worktree HEAD selects its own history');
is_deeply(history($repo,qw(--ref opening))->{history},[$found->{history}[0]],'stop at annotated tag');
is_deeply(compare($repo,'--from',$found->{history}[0]{commit},'--to',$found->{history}[1]{commit}),
    $pair,'discovered endpoints reproduce the comparison');
my ($code,$text) = WorkflowCheck::command('',$cli,qw(telos spec history),@here);
like($text,qr/approval unverified.*Revision 1  $one .*Revision 2  $two /s,'readable history gives both commits and trust boundary');
reject_history(qr/only once/,@here,qw(--ref HEAD --ref main));
reject_history(qr/Invalid Git reference/,@here,qw(--ref HEAD..main));
reject_history(qr/No portable specification/,@here,'--ref',$before);
WorkflowCheck::git(qw(clone -q --depth=1 --no-local),$repo,"$dir/shallow");
reject_history(qr/complete repository/,'--repository',"$dir/shallow");

git(qw(switch -qc proposal));
my $side = publish('specification/',4,'Fourth');
git(qw(switch -qc integration main));
put('code','branch work');
commit('Implementation');
git(qw(merge -q --no-ff proposal -m Adopt));
my $merge = git(qw(rev-parse HEAD));
put('specification/.gitattributes','/project.md -text'."\n");
commit('Metadata only');
is_deeply([map { [$_->{revision},$_->{commit}] } @{history($repo)->{history}}],
    [[1,$one],[2,$two],[4,$merge]],'first-parent adoption at merge, no invented revisions or duplicate digests');
is(history($repo,qw(--ref HEAD~1^2))->{history}[-1]{commit},$side,'inspect the side branch independently');
git(qw(switch -qc broken main));
put('specification/project.md','Unsealed');
my $bad = commit('Edit');
git(qw(restore --source=main -- specification/project.md));
commit('Restore');
reject_history(qr/$bad.*digest mismatch/s,@here);
git(qw(switch -qc removed main));
git(qw(rm -qr specification));
commit('Remove');
reject_history(qr/No portable specification/,@here);
git(qw(switch -qc conflicting main));
my $conflict = publish('specification/',2,'Changed');
publish('specification/',3,'Newer');
reject_history(qr/$two.*$conflict.*conflicting copies/s,@here);
git(qw(switch -qc wrong main));
publish('specification/',3,'Other','other');
reject_history(qr/different Project specifications/,@here);
git(qw(switch -q main));

git(qw(replace),$one,$two);
put('specification/project.md','Staged');
git(qw(add specification/project.md));
put('specification/project.md','Unsaved');
my $index = git(qw(write-tree));
my $refs = git(qw(show-ref));
{
    local $ENV{GIT_DIR} = "$dir/missing";
    local $ENV{GIT_INDEX_FILE} = "$dir/not-an-index";
    is_deeply(history($repo),$found,'read original commits despite replacement refs and checkout edits');
    is_deeply(compare($repo,'--from',$one,'--to',$two),$pair,
        'ignore checkout edits, staged files, replacement refs and inherited Git settings');
}
is(git(qw(write-tree)),$index,'index unchanged');
is(git(qw(show-ref)),$refs,'refs unchanged');
is(PortableSpecification::load_file("$repo/specification/project.md"),'Unsaved','worktree unchanged');
git(qw(replace -d),$one);
git(qw(branch opening));
reject(qr/unambiguous/,$repo,qw(--from opening));
reject_history(qr/unambiguous/,@here,qw(--ref opening));
is_deeply(compare($repo,qw(--from refs/tags/opening --to HEAD^)),$pair,'fully qualified tag disambiguates');
reject(qr/unambiguous/,$repo,qw(--from absent));
reject(qr/Missing --from/,$repo);
reject(qr/only once/,$repo,qw(--from HEAD --repository),$bare);
reject(qr/repository root/,"$repo/specification",qw(--from HEAD));
reject(qr/local Git repository/,"$dir/missing",qw(--from HEAD));
reject(qr/Invalid Git reference/,$repo,'--from',$_) for ('--all','HEAD:code','HEAD..main','HEAD@{1}','HEAD^{tree}');
reject(qr/older target/,$repo,qw(--from HEAD --to HEAD~2));

my @from = ($repo,'--from',$two);
publish('specification/',3,'Other Project','other');
reject(qr/different Project specifications/,@from);
publish('specification/',3,'Other Spec','project','other');
reject(qr/different Project specifications/,@from);
publish('specification/',2,'Diverged copy');
reject(qr/conflicting copies/,@from);
put('specification/project.md','Tampered');
commit('Invalid digest');
reject(qr/digest mismatch/,@from);
unlink "$repo/specification/project.md" or die $!;
symlink '../code',"$repo/specification/project.md" or die $!;
commit('Symlink');
reject(qr/Unexpected specification tree entry/,@from);
put('specification.json','{}');
commit('Two roots');
reject(qr/Conflicting specification roots/,@from);
git(qw(rm -qr specification specification.json));
mkdir "$repo/.servitor" or die $!;
put('.servitor/specification.json','{}');
commit('Link only');
reject(qr/No portable specification/,@from);
ok(!-e "$dir/state" && !-e "$dir/config",'success and failure create no local state');
done_testing;
