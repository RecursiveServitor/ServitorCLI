package GitWorkspace;
use strict;
use warnings;
use File::Temp qw(tempdir);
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
