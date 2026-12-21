package ExecutorArtifact;
use strict;
use warnings;
use Digest::SHA qw(sha256_hex);
use Errno qw(EEXIST);
use File::Path qw(make_path);
use File::Temp qw(tempfile);
use IO::Handle;
use Fcntl qw(O_RDONLY O_NOFOLLOW O_NONBLOCK);
use ProjectScope ();
use Runs ();

sub directory {
    return "$Runs::dir/servitor/" . sha256_hex(ProjectScope::key()) . '/artifacts';
}

sub put {
    my ($input) = @_;
    my $dir = directory();
    make_path($dir,{mode=>0700});
    my ($fh,$tmp) = tempfile(DIR=>$dir,UNLINK=>1);
    my $sha = Digest::SHA->new(256);
    my $bytes = 0;
    while (1) {
        my $n = read $input, my $chunk, 65536;
        die "Read input: $!\n" unless defined $n;
        last unless $n;
        $sha->add($chunk);
        print {$fh} $chunk or die "Write artifact: $!\n";
        $bytes += $n;
    }
    $fh->sync or die "Sync artifact: $!\n";
    close $fh or die "Close artifact: $!\n";
    my $digest = $sha->hexdigest;
    # Publish only complete bytes. Concurrent identical submissions share a ref.
    unless (link $tmp,"$dir/$digest") {
        die "Publish artifact: $!\n" unless $! == EEXIST;
        artifact($digest);
    }
    unlink $tmp or die "Remove temporary file: $!\n";
    open my $directory,'<',$dir or die "Open artifact directory: $!\n";
    $directory->sync or die "Sync artifact directory: $!\n";
    return {ref=>"sha256:$digest",bytes=>$bytes};
}

sub artifact {
    my ($digest) = @_;
    die "Invalid artifact digest\n" unless $digest =~ /\A[a-f0-9]{64}\z/;
    my $path = directory() . "/$digest";
    sysopen my $fh,$path,O_RDONLY|O_NOFOLLOW|O_NONBLOCK or die "Cannot open artifact: $!\n";
    die "Expected a regular artifact\n" unless -f $fh;
    binmode $fh;
    my $sha = Digest::SHA->new(256);
    $sha->addfile($fh);
    die "Artifact digest mismatch\n" unless $sha->hexdigest eq $digest;
    seek $fh,0,0 or die "Rewind artifact: $!\n";
    return $fh;
}

1;
