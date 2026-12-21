package ProjectScope;

use strict;
use warnings;
use Cwd qw(abs_path);
use Runs;

sub key {
    return $ENV{SERVITOR_CONTROL_PROJECT} if length($ENV{SERVITOR_CONTROL_PROJECT} // '');
    my $root = Runs::project();
    return "dir:$root" unless -e "$root/.git";
    delete local @ENV{@Runs::git_location};
    # An empty prefix proves Git opened this root, even if a local marker
    # vanished or was too damaged for discovery and Git walked higher.
    open my $git, '-|', 'git', '-C', $root, 'rev-parse', '--show-prefix', '--path-format=absolute',
        '--git-common-dir' or die "git: $!";
    local $/;
    my $path = <$git>;
    unless (close($git) && defined $path && $path =~ s/\A\n//) {
        exit 78 if $ENV{SERVITOR_API_ERRORS};
        die "Cannot resolve Git project\n";
    }
    $path =~ s/\n\z//;
    return 'git:' . (abs_path($path) // die "Cannot resolve $path\n");
}

1;
