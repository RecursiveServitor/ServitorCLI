package GitWorkspace;
use strict;
use warnings;
use File::Temp qw(tempdir);
use TelosObligations ();
use Exporter 'import';
our @EXPORT_OK = qw(git);

sub git {
    open my $fh,'-|','git',@_ or die "git: $!\n";
    local $/;
    my $out = <$fh> // '';
    close $fh or die "git @_ failed\n";
    $out =~ s/\n\z//;
    return $out;
}

# A retained candidate must remain reachable by a local branch or tag.
# Never re-resolve a branch name to choose what the command will run.
sub retained {
    my ($oid) = @_;
    local $ENV{GIT_NO_REPLACE_OBJECTS} = 1;
    return 0 unless TelosObligations::object_id($oid) && (TelosObligations::head($oid)//'') eq $oid;
    return length git('for-each-ref','--count=1','--format=%(refname)',"--contains=$oid",'refs/heads','refs/tags');
}

# Use a private object database and index. No worktree registration, shared
# refs, hard links or configured remote survive the check.
sub checkout {
    my ($dir,$oid) = @_;
    my $copy = File::Temp->newdir('check-XXXXXXXX',DIR=>$dir);
    my $source = git('rev-parse','--absolute-git-dir');
    my $format = length($oid)==64 ? 'sha256' : 'sha1';
    git('init','-q','--template=',"--object-format=$format","$copy");
    git('-C',"$copy",'fetch','-q','--depth=1','--no-tags','--no-write-fetch-head',
        '--no-recurse-submodules','--',$source,$oid);
    git('-C',"$copy",'checkout','-q','--detach',$oid);
    return $copy;
}

# Include untracked source and any staged changes without altering the real index.
sub working_tree {
    my ($tree,$dir) = @_;
    my $index_tree = git('-C',$tree,'write-tree');
    my $tmp = tempdir(DIR=>$dir,CLEANUP=>1);
    local $ENV{GIT_INDEX_FILE} = "$tmp/index";
    git('-C',$tree,'read-tree',$index_tree);
    git('-C',$tree,'add','-A','--','.');
    return git('-C',$tree,'write-tree');
}

1;
