package ExecutorArtifact;
use strict;
use warnings;
use Digest::SHA qw(sha256_hex);
use Errno qw(EEXIST ENOENT);
use File::Path qw(make_path);
use File::Temp ();
use IO::Handle;
use Fcntl qw(O_RDONLY O_NOFOLLOW O_NONBLOCK O_DIRECTORY);
use File::Basename qw(dirname);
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
    # Scope cleanup to this handle. Deferred process-exit cleanup can
    # unlink another file after a fork reuses this name.
    my $fh = File::Temp->new(DIR=>$dir);
    my $tmp = $fh->filename;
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
    $fh->unlink_on_destroy(0);
    unlink $tmp or die "Remove temporary file: $!\n";
    open my $directory,'<',$dir or die "Open artifact directory: $!\n";
    $directory->sync or die "Sync artifact directory: $!\n";
    return {ref=>"sha256:$digest",bytes=>$bytes};
}

sub requires_report {
    my ($refs) = @_;
    return scalar grep { $_ eq 'test_run' } @$refs;
}

# Hold the handle and the temporary directory until the adapter has
# validated the outcome. Only the parent publishes to the durable store.
sub stage_report {
    my ($contract,$result_file) = @_;
    return unless $result_file && length($ENV{SERVITOR_EXECUTOR_SCOPE}//'')
        && grep { requires_report($_) } values %$contract;
    my $stage = File::Temp->newdir('test-run-XXXXXXXX',DIR=>dirname($result_file));
    sysopen my $directory,"$stage",O_RDONLY|O_DIRECTORY|O_NOFOLLOW or die "Open report directory: $!\n";
    $ENV{SERVITOR_TEST_RUN_DIR} = "$stage";
    return {stage=>$stage,directory=>$directory};
}

sub finish_report {
    my ($stage,$contract,$result) = @_;
    return unless $stage && requires_report($contract->{$result->{outcome}});
    local $ENV{SERVITOR_CONTROL_PROJECT} = $ENV{SERVITOR_EXECUTOR_SCOPE};
    import_report($stage->{directory},$result->{refs}{test_run});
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
