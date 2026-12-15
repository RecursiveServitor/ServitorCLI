package ExecutorArtifact;
use strict;
use warnings;
use Digest::SHA qw(sha256_hex);
use ProjectScope ();
use Runs ();

sub directory {
    return "$Runs::dir/servitor/" . sha256_hex(ProjectScope::key()) . '/artifacts';
}

sub artifact {
    my ($digest) = @_;
    my $path = directory() . "/$digest";
    open my $fh, '<:raw', $path or die "Cannot open artifact: $!\n";
    my $sha = Digest::SHA->new(256);
    $sha->addfile($fh);
    die "Artifact digest mismatch\n" unless $sha->hexdigest eq $digest;
    seek $fh,0,0 or die "Rewind artifact: $!\n";
    return $fh;
}

1;
