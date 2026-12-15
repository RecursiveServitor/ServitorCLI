package CodexUsage;
use strict;
use warnings;
use Digest::SHA qw(sha256_hex);
use Fcntl qw(:flock O_CREAT O_RDWR);
use File::Path qw(make_path);
use IO::Handle;
use JSON::PP qw(decode_json encode_json);
use ResourceConfig ();

sub session_id {
    return defined($_[0]) && !ref($_[0]) && $_[0] =~ /\A[0-9a-f]{8}-(?:[0-9a-f]{4}-){3}[0-9a-f]{12}\z/;
}

sub tokens {
    my ($raw) = @_;
    return unless ref($raw) eq 'HASH';
    my %counts = map { $_ => $raw->{$_} } grep { /\A[a-z][a-z0-9_]*_tokens\z/ } keys %$raw;
    return unless keys %counts;
    return eval { ResourceConfig::counters(\%counts) };
}

# Keep the same inode locked through provider exit. Consume the previous
# snapshot before dispatch, even for an unmetered continuation. A crash or
# missing completion must leave the following attempt without a baseline.
sub lock_session {
    my ($self,$id) = @_;
    my $state = $ENV{XDG_STATE_HOME} || "$ENV{HOME}/.local/state";
    my $dir = "$state/servitor/session-locks";
    make_path($dir,{mode=>0700});
    sysopen my $lock, "$dir/" . sha256_hex($id), O_RDWR | O_CREAT, 0600
        or die "Session lock: $!\n";
    flock($lock, LOCK_EX | LOCK_NB) or die "Codex session $id is already running a continuation\n";
    if (-s $lock) {
        my $size = sysread $lock, my $bytes, 65537;
        if ($self->{resume} && defined($size) && $size <= 65536) {
            $self->{before} = eval { tokens(decode_json($bytes)) };
        }
        truncate($lock,0) && $lock->sync && defined(sysseek($lock,0,0))
            or die "Cannot clear Codex session usage: $!\n";
    }
    $self->{lock} = $lock;
}

sub new {
    my ($class,$resume) = @_;
    my $self = bless {resume=>$resume}, $class;
    $self->lock_session($resume) if $resume;
    return $self;
}

sub thread {
    my ($self,$id) = @_;
    if (defined $self->{thread}) {
        $self->{bad} = 1 if $id ne $self->{thread};
        return;
    }
    $self->{thread} = $id;
    if ($self->{resume}) {
        $self->{bad} = 1 if $id ne $self->{resume};
    } elsif (session_id($id)) {
        # Fresh work is already running. A snapshot failure must not stop it.
        eval { $self->lock_session($id); 1 } or warn "Cannot track Codex session usage: $@";
    }
}

sub completed {
    my ($self,$raw) = @_;
    my $counts = tokens($raw);
    unless ($counts) {
        $self->{bad} = 1;
        return;
    }
    if ($self->{resume} || session_id($self->{thread})) {
        # Thread counters are cumulative. A reset makes this attempt
        # ambiguous and cannot safely establish the next baseline.
        for my $previous ($self->{before}, $self->{counts}) {
            next unless $previous;
            for my $metric (keys %$counts) {
                next unless exists $previous->{$metric};
                $self->{bad} = 1 if $counts->{$metric} < $previous->{$metric};
            }
        }
        $self->{counts} = $counts;
    } else {
        # Streams without a resumable thread retain per-turn accounting.
        $self->{counts}{$_} += $counts->{$_} for keys %$counts;
    }
    $self->{complete} = 1;
}

sub unfinished { $_[0]{complete} = 0 }

sub finish {
    my ($self,$success) = @_;
    my $counts = $self->{counts};
    return if $self->{bad} || !$counts;
    return if $self->{resume} && !$self->{thread};
    if ($success && $self->{complete} && (my $lock = $self->{lock})) {
        my $bytes = encode_json($counts);
        my $written = syswrite $lock, $bytes;
        warn "Cannot save Codex session usage: $!\n" unless defined($written) && $written == length($bytes);
    }
    return $counts unless $self->{resume};
    my $before = $self->{before} or return;
    my %delta;
    for my $metric (keys %$counts) {
        next unless exists $before->{$metric};
        $delta{$metric} = $counts->{$metric} - $before->{$metric};
    }
    return keys(%delta) ? \%delta : undef;
}

1;
