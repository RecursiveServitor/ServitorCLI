package ProviderAdapter;
use strict;
use warnings;
use Cwd qw(abs_path);
use File::Basename qw(dirname);

my $lookup = dirname(abs_path(__FILE__)) . '/provider-adapters';

sub project_root {
    open my $reader, '-|', $lookup, '--project-root' or die "Provider project lookup: $!";
    local $/ = "\0";
    my $root = <$reader>;
    close $reader or die "Could not resolve the provider project\n";
    chomp $root;
    return $root;
}

# Same lookup order as provider-adapters. Admission already has the project
# root and must not run a subprocess while holding the usage lock.
sub path {
    my ($root,$name) = @_;
    return unless defined($name) && !ref($name) && $name =~ /\A[a-z0-9]+(?:[-_][a-z0-9]+)*\z/;
    for my $dir ("$root/.servitor/providers",dirname(dirname($lookup)).'/providers') {
        return "$dir/$name" if -f "$dir/$name" && -x _;
    }
    return;
}

sub available {
    return defined path(project_root(),$_[0]);
}

1;
