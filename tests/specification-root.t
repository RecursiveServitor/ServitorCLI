#!/usr/bin/env perl
use strict;
use warnings;
use FindBin;
use lib "$FindBin::Bin/../lib";
use File::Temp qw(tempdir);
use JSON::PP;
use Test::More;
use TelosObligations ();
use WorkflowCheck ();

my $cli = "$FindBin::Bin/../bin/servitor";
my $dir = tempdir(CLEANUP=>1);
END { chdir '/' }
delete @ENV{grep { /^(?:SERVITOR|GIT)_/ } keys %ENV};
local $ENV{XDG_STATE_HOME} = "$dir/state";
local $ENV{GIT_CONFIG_GLOBAL} = '/dev/null';
local $ENV{PATH} = "$dir:$ENV{PATH}";
sub put {
    my ($path,$data) = @_;
    open my $fh,'>:raw',$path or die $!;
    print {$fh} ref($data) ? encode_json($data) : $data;
    close $fh or die $!;
}
sub get {
    open my $fh,'<:raw',$_[0] or die $!;
    local $/;
    return <$fh>;
}
sub run {
    my ($status,$out,$err) = WorkflowCheck::command('',@_);
    die "@_: $err" if $status;
    return $out;
}
sub one { decode_json(run($cli,@_)) }
sub root { one(qw(project specification),@_) }
sub read_spec { one(qw(telos spec read),@_) }
sub reject {
    my ($why,@args) = @_;
    my ($status,$out,$err) = WorkflowCheck::command('',$cli,@args);
    ok($status && !length($out) && $err =~ $why,"@args rejected with diagnostic") or diag $out,$err;
}
sub commit {
    run(qw(git add -A));
    run(qw(git -c user.name=Fixture -c user.email=test@example.invalid commit -qm Snapshot));
}
sub publish {
    put('body',"Reviewed text.\n");
    my $published = one(qw(telos spec publish --title Ledger --body-file body));
    return root('--adopt',$published->{id});
}
put("$dir/codex","#!/bin/sh\nexit 88\n");
chmod 0700,"$dir/codex" or die $!;
my $ws = "$dir/checkout pair";
my $owner = "$dir/owner";
my $spec = "$ws/Ledger.Specification";
my $impl = "$ws/Ledger";
my @inspect = qw(project specification);
my @link = (@inspect,'--link');
my $link = '.servitor/specification.json';
run(qw(git init -q),$_) for ($owner,$spec,$impl);
chdir $owner or die $!;
my $bound = publish();
my $id = $bound->{spec_id};
my $receipt = one(qw(telos spec export --root),$spec);
my $expected = read_spec('--root',$spec);
is_deeply(one(qw(telos spec inspect --root),$spec)->{review},{status=>'unverified'},
    'direct publication does not create operator approval');
sub same_project {
    my ($layout,$path) = @_;
    my $current = root();
    is($current->{state},'portable',"$layout has no local authority");
    is_deeply([@$current{qw(project_id spec_id title)}],[@$bound{qw(project_id spec_id title)}],
        "$layout identifies the original Project and specification");
    is_deeply($current->{snapshot},{layout=>$layout,root=>$path,revision=>1,digest=>$receipt->{digest}},
        "$layout identifies the exact root and publication");
    is_deeply(read_spec('--expect-digest',$receipt->{digest}),$expected,'offline read uses the same snapshot');
    my $inspection = one(qw(telos spec inspect));
    is_deeply($inspection->{snapshot},$expected,"$layout inspection resolves the same content");
    is_deeply($inspection->{review},{status=>'unverified'},"$layout inspection carries no approval");
}

# The publisher can be ahead of the checked-in copy.
one(qw(telos spec export --root specification));
is(root()->{snapshot}{layout},'embedded','embedded export visible to the original Project');
put('next',"New text.\n");
one(qw(telos spec publish --id),$id,qw(--expected 1 --body-file next));
my $head = root();
is($head->{state},'published','original checkout keeps its local binding');
is($head->{current_revision},2,'current head comes from local publication');
is($head->{snapshot}{revision},1,'old export stays pinned');
is_deeply(read_spec(),$expected,'offline reader keeps the older text');
reject(qr/Conflicting specification roots/,@link,$spec);
# A valid snapshot with the same IDs can still disagree with local history.
my $manifest = get('specification/specification.json');
my $changed = decode_json($manifest);
my %edited = %$expected;
delete $edited{digest};
$edited{body} = 'Edited';
$changed->{digest} = 'sha256:'.TelosObligations::digest(\%edited);
put('specification/project.md',$edited{body});
put('specification/specification.json',$changed);
is(read_spec()->{body},'Edited','standalone verification checks the supplied snapshot');
is_deeply(one(qw(telos spec inspect))->{review},{status=>'modified'},
    'inspection compares even a recomputed digest against the local publication');
reject(qr/differs from the local publication/,@inspect);
reject(qr/differs from the local publication/,qw(telos spec publish --id),$id,qw(--expected 2 --body-file next));
put('specification/project.md',$expected->{body});
put('specification/specification.json',$manifest);
is_deeply(root(),$head,'restoring the snapshot needs no database repair');
commit();
run(qw(git clone -q --no-local),$owner,"$dir/embedded");
chdir "$dir/embedded/specification" or die $!;
same_project('embedded',"$dir/embedded/specification");
chdir $spec or die $!;
commit();
same_project('dedicated',$spec);
chdir $impl or die $!;
mkdir 'src' or die $!;
chdir 'src' or die $!;
is(root()->{state},'unbound','matching sibling name never links by itself');
reject(qr/mutually exclusive/,@link,$spec,'--adopt',$id);
root('--link','../../Ledger.Specification');
same_project('linked',$spec);
chdir $impl or die $!;
my $bytes = get($link);
is_deeply(decode_json($bytes),{version=>1,root=>'../Ledger.Specification',
    project_id=>$bound->{project_id},spec_id=>$id},'portable reference has no host path or authority');
root('--link',$spec);
is(get($link),$bytes,'relinking is idempotent');
commit();

# Moving both checkouts or renaming just the implementation preserves
# the relative reference. A moved target is repaired by matching both IDs.
chdir $dir or die $!;
rename $ws,"$dir/moved" or die $!;
$ws = "$dir/moved";
$spec = "$ws/Ledger.Specification";
$impl = "$ws/Other name";
rename "$ws/Ledger",$impl or die $!;
chdir $impl or die $!;
same_project('linked',$spec);
run(qw(git worktree add -q --detach),"$ws/linked");
chdir "$ws/linked" or die $!;
same_project('linked',$spec);
chdir $impl or die $!;
my $renamed = "$ws/Definitions";
rename $spec,$renamed or die $!;
reject(qr/Missing specification root/,@inspect);
reject(qr/Missing specification root/,qw(telos spec publish --title New --body-file),"$owner/body");
mkdir $spec or die $!;
chdir $spec or die $!;
my $other = publish();
one(qw(telos spec export --root),"$dir/foreign");
reject(qr/local Project binding/,@link,$renamed);
ok(!-e $link,'foreign binding cannot be overwritten by linking');
chdir $impl or die $!;
reject(qr/conflicts with the Project/,@link,"$dir/foreign");
is(get($link),$bytes,'failed repair retains original reference');
root('--link',$renamed);
same_project('linked',$renamed);
my $good = get($link);
put($link,{%{decode_json($good)},spec_id=>$other->{spec_id}});
reject(qr/conflicts with the Project/,qw(telos spec inspect));
reject(qr/conflicts with the Project/,@inspect);
put($link,{%{decode_json($good)},root=>$renamed});
reject(qr/must be relative/,@inspect);
put($link,$good);
run(qw(git clone -q --no-local),$renamed,'specification');
reject(qr/Conflicting specification roots/,@inspect);
reject(qr/Conflicting specification roots/,qw(telos spec read));

# A clean pair carries the link in Git, with no machine-local binding.
my $fresh = "$dir/fresh";
mkdir $fresh or die $!;
run(qw(git clone -q --no-local),$impl,"$fresh/Client");
run(qw(git clone -q --no-local),$renamed,"$fresh/Ledger.Specification");
chdir "$fresh/Client" or die $!;
local $ENV{XDG_STATE_HOME} = "$dir/clean";
same_project('linked',"$fresh/Ledger.Specification");
reject(qr/read-only/,@inspect,'--adopt',$id);
reject(qr/read-only/,qw(telos spec publish --title New --body-file),"$owner/body");
ok(!-e "$dir/clean",'discovery and rejected writes create no database');
one('init');
put('brief',{id=>'fresh',title=>'Wrong root',brief=>'Do not allocate another Project.'});
reject(qr/read-only/,qw(project brief --file brief));
same_project('linked',"$fresh/Ledger.Specification");
is(run($cli,qw(telos spec list)),'','no publication was imported');
mkdir "$dir/plain" or die $!;
chdir "$dir/plain" or die $!;
put('specification.json',{description=>'Unrelated application configuration'});
is(root()->{state},'unbound','unrelated plain directory keeps existing behaviour');
root('--link',$renamed);
same_project('linked',$renamed);
# An incoming link must not race a first local publication into two roots.
mkdir "$dir/race" or die $!;
chdir "$dir/race" or die $!;
my @children;
for my $command ([@link,$renamed],[qw(telos spec publish --title Other --body-file),"$owner/body"]) {
    my $pid = fork() // die $!;
    unless ($pid) {
        open STDOUT,'>',"out-$$" or die $!;
        open STDERR,'>',"err-$$" or die $!;
        exec $cli,@$command or die $!;
    }
    push @children,$pid;
}
my @failed;
for my $pid (@children) {
    waitpid($pid,0) == $pid or die $!;
    push @failed,$pid if $?;
}
is(scalar @failed,1,'either linking or publishing can claim a new checkout');
my $linked = -e $link;
like(get("err-$failed[0]"),$linked ? qr/read-only/ : qr/conflicts with the local/,
    'the losing operation reports the winning claim');
is(root()->{state},$linked ? 'portable' : 'unbound','one consistent checkout after competing operations');
is(scalar(split /\n/,run($cli,qw(telos spec list))),$linked ? 0 : 1,
    'a linked checkout did not acquire a second publication');

chdir $renamed or die $!;
run(qw(git clone -q --no-local),$renamed,'specification');
reject(qr/Conflicting specification roots/,@inspect);
chdir "$dir/plain" or die $!;
reject(qr/Conflicting specification roots/,@inspect);
reject(qr/Conflicting specification roots/,qw(telos spec read));
chdir "$fresh/Ledger.Specification" or die $!;
unlink 'project.md' or die $!;
reject(qr/regular file/,@inspect);
reject(qr/regular file/,qw(telos spec publish --title New --body-file),"$owner/body");
done_testing;
