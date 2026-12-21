package ExecutorArtifact;
use strict;
use warnings;
use Digest::SHA qw(sha256_hex);
use Errno qw(EEXIST ENOENT);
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
    my ($input,$dir,$expected) = @_;
    unless (defined $dir) {
        $dir = directory();
        make_path($dir,{mode=>0700});
    }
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
    die "Staged report digest mismatch\n" if defined $expected && $digest ne $expected;
    # Publish only complete bytes. Concurrent identical submissions share a ref.
    unless (link $tmp,"$dir/$digest") {
        die "Publish artifact: $!\n" unless $! == EEXIST;
        artifact($digest,$dir);
    }
    unlink $tmp or die "Remove temporary file: $!\n";
    open my $directory,'<',$dir or die "Open artifact directory: $!\n";
    $directory->sync or die "Sync artifact directory: $!\n";
    return {ref=>"sha256:$digest",bytes=>$bytes};
}

# The adapter owns the directory handle. The structured result can select
# only a digest inside it, never a pathname or a destination Project.
sub import_report {
    my ($directory,$ref) = @_;
    my ($digest) = ($ref//'') =~ /\Asha256:([a-f0-9]{64})\z/ or return;
    my $path = '/proc/self/fd/'.fileno($directory)."/$digest";
    my $input;
    unless (sysopen $input,$path,O_RDONLY|O_NOFOLLOW|O_NONBLOCK) {
        return if $! == ENOENT; # An existing Project artifact can also be cited.
        die "Open staged report: $!\n";
    }
    my ($links,$owner) = (stat $input)[3,4];
    die "Invalid staged report\n" unless defined $links && -f _ && $links == 1 && $owner == $>;
    binmode $input;
    # Rehash the bytes as they are copied. Even a concurrent change must
    # match the requested digest before anything becomes visible.
    return put($input,undef,$digest);
}

sub artifact {
    my ($digest,$dir) = @_;
    die "Invalid artifact digest\n" unless $digest =~ /\A[a-f0-9]{64}\z/;
    my $path = ($dir // directory()) . "/$digest";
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
