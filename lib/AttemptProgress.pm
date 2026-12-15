package AttemptProgress;
use strict;
use warnings;
use Fcntl qw(:DEFAULT :flock);
use File::Path qw(make_path);
use JSON::PP qw(encode_json decode_json);
use Runs;

our $limit = 256 * 1024;
my $uuid = qr/\A[0-9a-f]{8}-(?:[0-9a-f]{4}-){3}[0-9a-f]{12}\z/;

sub path {
    my ($attempt) = @_;
    die "Invalid attempt ID\n" unless defined($attempt) && $attempt =~ $uuid;
    return "$Runs::dir/attempt-progress/$attempt";
}

sub emit {
    my ($text) = @_;
    return unless length($ENV{SERVITOR_ATTEMPT_ID} // '') && defined($text) && length($text);
    my $path = path($ENV{SERVITOR_ATTEMPT_ID});
    $text =~ s/[\x00-\x08\x0b-\x1f\x7f]//g;
    my $line = encode_json({at=>time(), text=>substr($text, 0, 1000)}) . "\n";
    my $end = encode_json({at=>time(), truncated=>JSON::PP::true}) . "\n";
    make_path("$Runs::dir/attempt-progress", {mode=>0700});
    sysopen my $fh, $path, O_WRONLY | O_APPEND | O_CREAT | O_NOFOLLOW, 0600 or die "$path: $!";
    flock($fh, LOCK_EX) or die "$path: $!";
    my $size = -s $fh;
    if ($size < $limit) {
        # Reserve room for a final marker. Padding makes a capped file unambiguous to other writers.
        if ($size + length($line) + 128 > $limit) {
            $line = (' ' x ($limit - $size - length($end))) . $end;
        }
        my $written = syswrite($fh, $line);
        if (!defined($written) || $written != length($line)) {
            truncate($fh, $size) or die "$path: $!";
            die "Incomplete progress record\n";
        }
    }
    close $fh or die "$path: $!";
}

# Summaries must not depend on which page of output the inspector has read.
# An emitted record is at most 1,000 characters, plus JSON escaping and framing.
sub latest {
    my ($attempt) = @_;
    my $path = path($attempt);
    sysopen my $fh, $path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK
        or return $!{ENOENT} ? undef : {unavailable=>JSON::PP::true};
    my $unknown = {unavailable=>JSON::PP::true};
    return $unknown unless -f $fh && flock($fh, LOCK_SH | LOCK_NB);
    my $size = -s $fh;
    return undef unless $size;
    return $unknown if $size > $limit;
    my $length = $size < 8192 ? $size : 8192;
    return $unknown unless seek($fh, -$length, 2) && (read($fh,my $tail,$length) // 0) == $length;
    my ($line) = $tail =~ /([^\n]+)\n\z/ or return $unknown;
    my $event = eval { decode_json($line) };
    return $unknown unless ref($event) eq 'HASH' && ($event->{at}//'') =~ /\A\d+\z/;
    return {at=>$event->{at},truncated=>JSON::PP::true} if $event->{truncated};
    return $unknown if !defined($event->{text}) || ref $event->{text};
    return {at=>$event->{at},text=>substr($event->{text},0,1000)};
}

sub read_page {
    my ($attempt, $after) = @_;
    my $path = path($attempt);
    my $reply = {cursor=>0, events=>[], more=>JSON::PP::false, gap=>JSON::PP::false};
    unless (sysopen my $fh, $path, O_RDONLY | O_NOFOLLOW) {
        die "$path: $!" unless $!{ENOENT};
        $reply->{gap} = JSON::PP::true if $after;
        return $reply;
    } else {
        flock($fh, LOCK_SH) or die "$path: $!";
        my $size = -s $fh;
        if ($after > $size ||
            ($after && (!seek($fh, $after - 1, 0) || (getc($fh) // '') ne "\n"))) {
            $reply->{gap} = JSON::PP::true;
            $after = 0;
        }
        seek($fh, $after, 0) or die "$path: $!";
        while (tell($fh) - $after < 16 * 1024 && defined(my $line = <$fh>)) {
            push @{$reply->{events}}, decode_json($line);
        }
        $reply->{cursor} = tell($fh);
        $reply->{more} = JSON::PP::true if $reply->{cursor} < $size;
        return $reply;
    }
}

1;
