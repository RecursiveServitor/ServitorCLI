package EvidenceJournal;
use strict;
use warnings;
use Digest::SHA qw(sha256_hex);
use Errno qw(EEXIST ENOENT);
use Fcntl qw(O_RDONLY O_RDWR O_CREAT O_NOFOLLOW O_NONBLOCK O_DIRECTORY LOCK_SH LOCK_EX);
use File::Path qw(make_path);
use File::Temp ();
use IO::Handle;
use JSON::PP ();
use ExecutorArtifact ();

my $MAX_BYTES = 1024 * 1024;
my $MAX_SAFE_INT = 9007199254740991;
my @BINDING_KEYS = qw(project delivery spec work policy candidate action attempt producer);
my @EVENT_KEYS = qw(version binding sequence obligation case_id kind outcome artifact);
my %VALID_KIND = map { $_ => 1 } qw(check probe claim);
my %VALID_OUTCOME = map { $_ => 1 } qw(pass fail inconclusive);
my $JSON = JSON::PP->new->utf8->canonical(1);
my $JSON_SCALAR = JSON::PP->new->allow_nonref;

sub _string {
    my ($value, $label) = @_;
    die "Invalid $label\n" unless defined($value) && !ref($value);
    my $encoded = eval { $JSON_SCALAR->encode($value) };
    die "Invalid $label\n"
        unless defined($encoded) && $encoded =~ /\A"/
        && length($value) > 0 && index($value, "\0") < 0;
    return "$value";
}

sub _positive_int {
    my ($value, $label) = @_;
    die "Invalid $label\n" unless defined($value) && !ref($value);
    my $encoded = eval { $JSON_SCALAR->encode($value) };
    die "Invalid $label\n"
        unless defined($encoded) && $encoded =~ /\A[1-9][0-9]*\z/
        && $encoded <= $MAX_SAFE_INT;
    return 0 + $encoded;
}

sub _optional_string {
    my ($value, $label) = @_;
    return undef unless defined $value;
    return _string($value, $label);
}

sub _validate_dir {
    my ($dir) = @_;
    return _string($dir, 'directory');
}

sub _validate_binding {
    my ($binding) = @_;
    die "Invalid binding\n" unless ref($binding) eq 'HASH' && keys(%$binding) == @BINDING_KEYS;
    my %out;
    for my $key (@BINDING_KEYS) {
        die "Missing binding field $key\n" unless exists $binding->{$key};
        $out{$key} = $key eq 'work'
            ? _optional_string($binding->{$key}, 'binding.work')
            : _string($binding->{$key}, "binding.$key");
    }
    return \%out;
}

sub _validate_event {
    my ($event) = @_;
    die "Invalid event\n" unless ref($event) eq 'HASH' && keys(%$event) == @EVENT_KEYS;
    for my $key (@EVENT_KEYS) {
        die "Missing event field $key\n" unless exists $event->{$key};
    }
    my $version = _positive_int($event->{version}, 'event version');
    die "Invalid event version\n" unless $version == 1;
    my $sequence = _positive_int($event->{sequence}, 'event sequence');
    my $binding = _validate_binding($event->{binding});
    my $obligation = _string($event->{obligation}, 'obligation');
    my $case_id = _string($event->{case_id}, 'case_id');
    my $kind = _string($event->{kind}, 'kind');
    die "Invalid event kind\n" unless $VALID_KIND{$kind};
    my $outcome = _string($event->{outcome}, 'outcome');
    die "Invalid event outcome\n" unless $VALID_OUTCOME{$outcome};
    my $artifact = _string($event->{artifact}, 'artifact');
    my ($digest) = $artifact =~ /\Asha256:([a-f0-9]{64})\z/
        or die "Invalid artifact reference\n";
    my $normalized = {
        version => $version,
        binding => $binding,
        sequence => $sequence,
        obligation => $obligation,
        case_id => $case_id,
        kind => $kind,
        outcome => $outcome,
        artifact => $artifact,
    };
    return ($normalized, $digest);
}

sub _attempt_key {
    my ($binding) = @_;
    return sha256_hex($JSON->encode([$binding->{project}, $binding->{attempt}]));
}

sub _ensure_dir {
    my ($path) = @_;
    return 1 if mkdir($path, 0700);
    die "Create directory $path: $!\n" unless $! == EEXIST;
    die "Invalid directory $path\n" unless lstat($path) && !-l _ && -d _;
    return 0;
}

sub _ensure_root {
    my ($dir) = @_;
    if (!lstat($dir)) {
        die "Stat directory $dir: $!\n" unless $! == ENOENT;
        eval { make_path($dir, {mode => 0700}) };
    }
    die "Invalid directory $dir\n" unless lstat($dir) && !-l _ && -d _;
    _ensure_dir("$dir/artifacts");
    _ensure_dir("$dir/attempts");
    _ensure_dir("$dir/locks");
    _ensure_dir("$dir/tmp");
}

sub _sync_dir {
    my ($path) = @_;
    sysopen my $fh, $path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW
        or die "Open directory $path: $!\n";
    $fh->sync or die "Sync directory $path: $!\n";
    close $fh or die "Close directory $path: $!\n";
}

sub _list_sequences {
    my ($attempt_dir) = @_;
    sysopen my $dir_fh, $attempt_dir, O_RDONLY | O_DIRECTORY | O_NOFOLLOW
        or die "Open attempt directory: $!\n";
    my @fd_st = stat($dir_fh);
    opendir my $dh, $attempt_dir or die "Read attempt directory: $!\n";
    my @dh_st = stat($dh);
    die "Invalid attempt directory\n"
        unless @fd_st && @dh_st && $fd_st[0] == $dh_st[0] && $fd_st[1] == $dh_st[1];
    my @seqs;
    while (defined(my $entry = readdir($dh))) {
        next if $entry eq '.' || $entry eq '..';
        my ($seq) = $entry =~ /\A([1-9][0-9]*)\.json\z/
            or die "Corrupt attempt directory entry\n";
        die "Invalid sequence filename\n" if $seq > $MAX_SAFE_INT;
        push @seqs, 0 + $seq;
    }
    closedir $dh or die "Close attempt directory: $!\n";
    close $dir_fh or die "Close attempt directory: $!\n";
    return sort { $a <=> $b } @seqs;
}

sub _read_event_file {
    my ($path, $expected_seq) = @_;
    sysopen my $fh, $path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK
        or die "Open event file: $!\n";
    die "Expected regular event file\n" unless -f $fh;
    my $size = -s $fh;
    die "Event file too large\n" if !defined($size) || $size > $MAX_BYTES;
    binmode $fh;
    local $/;
    my $raw = <$fh>;
    close $fh or die "Close event file: $!\n";
    die "Empty event file\n" unless defined($raw) && length($raw);
    die "Event file too large\n" if length($raw) > $MAX_BYTES;
    my $decoded = eval { $JSON->decode($raw) };
    die "Corrupt event JSON\n" unless defined $decoded;
    my ($event, $digest) = _validate_event($decoded);
    my $canonical = $JSON->encode($event);
    die "Non-canonical event record\n" unless $raw eq $canonical;
    die "Event sequence mismatch\n" unless $event->{sequence} == $expected_seq;
    return ($event, $digest, $canonical);
}

sub _verify_artifact {
    my ($digest, $artifact_dir) = @_;
    my $fh = ExecutorArtifact::artifact($digest, $artifact_dir);
    my $size = -s $fh;
    close $fh or die "Close artifact: $!\n";
    die "Artifact exceeds 1 MiB limit\n" if !defined($size) || $size > $MAX_BYTES;
}

sub record {
    my ($dir, $event, $bytes) = @_;
    $dir = _validate_dir($dir);
    my ($normalized, $digest) = _validate_event($event);
    die "Invalid payload\n" unless defined($bytes) && !ref($bytes);
    my $raw = $bytes;
    utf8::downgrade($raw, 1) or die "Payload must be raw bytes\n";
    die "Payload exceeds 1 MiB limit\n" if length($raw) > $MAX_BYTES;
    die "Artifact digest mismatch\n" unless sha256_hex($raw) eq $digest;

    my $event_json = $JSON->encode($normalized);
    die "Event record exceeds 1 MiB limit\n" if length($event_json) > $MAX_BYTES;
    my $binding_json = $JSON->encode($normalized->{binding});
    my $attempt_key = _attempt_key($normalized->{binding});
    my $seq = $normalized->{sequence};

    _ensure_root($dir);
    my $artifact_dir = "$dir/artifacts";
    my $attempts_root = "$dir/attempts";
    die "Stat attempts directory: $!\n" unless lstat($attempts_root);
    die "Invalid attempts directory\n" unless !-l _ && -d _;

    my $attempt_dir = "$attempts_root/$attempt_key";
    my $lock_path = "$dir/locks/$attempt_key.lock";

    sysopen my $lock_fh, $lock_path, O_RDWR | O_CREAT | O_NOFOLLOW, 0600
        or die "Open attempt lock: $!\n";
    die "Invalid attempt lock\n" unless -f $lock_fh;
    flock($lock_fh, LOCK_EX) or die "Lock attempt: $!\n";

    if (_ensure_dir($attempt_dir)) {
        _sync_dir("$dir/attempts");
    }
    my @existing = _list_sequences($attempt_dir);
    my $target = "$attempt_dir/$seq.json";

    if (lstat($target)) {
        my ($stored, $stored_digest, $stored_json) = _read_event_file($target, $seq);
        die "Conflicting duplicate observation\n" unless $stored_json eq $event_json;
        _verify_artifact($stored_digest, $artifact_dir);
        close $lock_fh or die "Close attempt lock: $!\n";
        return $normalized;
    }
    die "Stat event file: $!\n" unless $! == ENOENT;

    if (@existing) {
        my ($first) = _read_event_file("$attempt_dir/$existing[0].json", $existing[0]);
        die "Changed binding within attempt\n"
            unless $JSON->encode($first->{binding}) eq $binding_json;
    }

    open my $in, '<', \$raw or die "Open payload buffer: $!\n";
    binmode $in;
    ExecutorArtifact::put($in, $artifact_dir, $digest);
    close $in or die "Close payload buffer: $!\n";

    # Never leave a second unlink scheduled for this name at process exit.
    my $tmp_fh = File::Temp->new(TEMPLATE=>'obs-XXXXXXXX', DIR=>"$dir/tmp");
    my $tmp_path = $tmp_fh->filename;
    binmode $tmp_fh;
    print {$tmp_fh} $event_json or die "Write observation: $!\n";
    $tmp_fh->sync or die "Sync observation: $!\n";
    close $tmp_fh or die "Close observation: $!\n";

    link $tmp_path, $target or die "Publish observation: $!\n";
    $tmp_fh->unlink_on_destroy(0);
    unlink $tmp_path or die "Remove temporary observation: $!\n";
    _sync_dir($attempt_dir);

    close $lock_fh or die "Close attempt lock: $!\n";
    return $normalized;
}

sub read_attempt {
    my ($dir, $binding) = @_;
    $dir = _validate_dir($dir);
    my $normalized = _validate_binding($binding);
    my $binding_json = $JSON->encode($normalized);
    my $attempt_key = _attempt_key($normalized);

    if (!lstat($dir)) {
        return [] if $! == ENOENT;
        die "Stat journal directory: $!\n";
    }
    die "Invalid journal directory\n" unless !-l _ && -d _;

    my $attempts_root = "$dir/attempts";
    if (!lstat($attempts_root)) {
        return [] if $! == ENOENT;
        die "Stat attempts directory: $!\n";
    }
    die "Invalid attempts directory\n" unless !-l _ && -d _;

    my $attempt_dir = "$attempts_root/$attempt_key";
    if (!lstat($attempt_dir)) {
        return [] if $! == ENOENT;
        die "Stat attempt directory: $!\n";
    }
    die "Invalid attempt directory\n" unless !-l _ && -d _;

    my $lock_fh;
    my $lock_path = "$dir/locks/$attempt_key.lock";
    if (sysopen $lock_fh, $lock_path, O_RDONLY | O_NOFOLLOW) {
        die "Invalid attempt lock\n" unless -f $lock_fh;
        flock($lock_fh, LOCK_SH) or die "Lock attempt: $!\n";
    } else {
        die "Open attempt lock: $!\n" unless $! == ENOENT;
    }

    my @seqs = _list_sequences($attempt_dir);
    return [] unless @seqs;

    for my $i (0 .. $#seqs) {
        die "Sequence gap in attempt\n" unless $seqs[$i] == $i + 1;
    }

    my $artifact_dir = "$dir/artifacts";
    die "Missing or invalid artifact directory\n"
        unless lstat($artifact_dir) && !-l _ && -d _;

    my @events;
    for my $seq (@seqs) {
        my ($event, $digest) = _read_event_file("$attempt_dir/$seq.json", $seq);
        die "Binding mismatch within attempt\n"
            unless $JSON->encode($event->{binding}) eq $binding_json;
        _verify_artifact($digest, $artifact_dir);
        push @events, $event;
    }

    if ($lock_fh) {
        close $lock_fh or die "Close attempt lock: $!\n";
    }
    return \@events;
}

1;
