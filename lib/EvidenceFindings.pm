package EvidenceFindings;
use strict;
use warnings;
use JSON::PP ();

my $JSON = JSON::PP->new->allow_nonref->canonical;

my @SCOPE_FIELDS   = qw(project delivery spec work policy);
my @BINDING_FIELDS = qw(project delivery spec work policy candidate action attempt producer);
my @EVENT_FIELDS   = qw(version binding sequence obligation case_id kind outcome artifact);
my %VALID_KIND     = map { $_ => 1 } qw(check probe claim);
my %VALID_OUTCOME  = map { $_ => 1 } qw(pass fail inconclusive);

sub _is_plain_scalar {
    return defined($_[0]) && !ref($_[0]) && ref(\$_[0]) eq 'SCALAR';
}

sub _is_json_string {
    return _is_plain_scalar($_[0]) && $JSON->encode($_[0]) =~ /\A"/;
}

sub _is_opaque_id {
    return _is_json_string($_[0]) && length($_[0]) > 0 && index($_[0], "\0") < 0;
}

sub _is_nonempty_text {
    return _is_opaque_id($_[0]) && $_[0] =~ /\S/;
}

sub _is_pos_int {
    return _is_plain_scalar($_[0]) && $JSON->encode($_[0]) =~ /\A[1-9][0-9]*\z/;
}

sub _is_version_one {
    return _is_plain_scalar($_[0]) && $JSON->encode($_[0]) eq '1';
}

sub _validate_binding {
    my ($binding, $label) = @_;
    die "Invalid $label: expected hash reference\n" unless ref($binding) eq 'HASH';
    die "Invalid $label: unexpected key count\n" unless keys(%$binding) == @BINDING_FIELDS;
    my %copy;
    for my $field (@BINDING_FIELDS) {
        die "Invalid $label: missing $field\n" unless exists $binding->{$field};
        if ($field eq 'work' && !defined $binding->{$field}) {
            $copy{$field} = undef;
            next;
        }
        die "Invalid $label: invalid $field\n" unless _is_opaque_id($binding->{$field});
        $copy{$field} = "$binding->{$field}";
    }
    return \%copy;
}

sub _validate_event {
    my ($event) = @_;
    die "Invalid event: expected hash reference\n" unless ref($event) eq 'HASH';
    die "Invalid event: unexpected key count\n" unless keys(%$event) == @EVENT_FIELDS;
    for my $field (@EVENT_FIELDS) {
        die "Invalid event: missing $field\n" unless exists $event->{$field};
    }
    die "Invalid event: version must be 1\n" unless _is_version_one($event->{version});
    my $binding = _validate_binding($event->{binding}, 'event binding');
    die "Invalid event: sequence must be a positive integer\n" unless _is_pos_int($event->{sequence});
    die "Invalid event: invalid obligation\n" unless _is_opaque_id($event->{obligation});
    die "Invalid event: invalid case_id\n" unless _is_opaque_id($event->{case_id});
    die "Invalid event: invalid kind\n"
        unless _is_json_string($event->{kind}) && $VALID_KIND{$event->{kind}};
    die "Invalid event: invalid outcome\n"
        unless _is_json_string($event->{outcome}) && $VALID_OUTCOME{$event->{outcome}};
    die "Invalid event: invalid artifact\n"
        unless _is_json_string($event->{artifact})
        && $event->{artifact} =~ /\Asha256:[0-9a-f]{64}\z/;
    return {
        version    => 1,
        binding    => $binding,
        sequence   => 0 + $event->{sequence},
        obligation => "$event->{obligation}",
        case_id    => "$event->{case_id}",
        kind       => "$event->{kind}",
        outcome    => "$event->{outcome}",
        artifact   => "$event->{artifact}",
    };
}

sub _same_scope {
    my ($left, $right) = @_;
    for my $field (@SCOPE_FIELDS) {
        my ($a, $b) = ($left->{$field}, $right->{$field});
        if (defined $a && defined $b) {
            return 0 if $a ne $b;
        } elsif (defined($a) || defined($b)) {
            return 0;
        }
    }
    return 1;
}

sub _event_id_key {
    return "$_[0]\0" . (0 + $_[1]);
}

sub _parse_event_ref {
    my ($pair) = @_;
    return unless ref($pair) eq 'ARRAY' && @$pair == 2;
    return unless _is_opaque_id($pair->[0]) && _is_pos_int($pair->[1]);
    return _event_id_key($pair->[0], $pair->[1]);
}

sub project {
    my ($binding, $events, $resolutions) = @_;
    my $target = _validate_binding($binding, 'binding');
    die "Invalid events: expected array reference\n" unless ref($events) eq 'ARRAY';
    $resolutions = [] if !defined $resolutions && @_ < 3;
    die "Invalid resolutions: expected array reference\n" unless ref($resolutions) eq 'ARRAY';

    my @scoped;
    my %by_id;
    for my $raw (@$events) {
        my $event = _validate_event($raw);
        next unless _same_scope($target, $event->{binding});
        my $id = _event_id_key($event->{binding}{attempt}, $event->{sequence});
        my $canon = $JSON->encode($event);
        if (exists $by_id{$id}) {
            die "Conflicting event ID ($event->{binding}{attempt}, $event->{sequence})\n"
                if $by_id{$id}{canon} ne $canon;
            next;
        }
        my $entry = {
            index => scalar(@scoped),
            event => $event,
            canon => $canon,
        };
        $by_id{$id} = $entry;
        push @scoped, $entry;
    }

    my %resolved_ids;
    for my $res (@$resolutions) {
        next unless ref($res) eq 'HASH';
        next unless exists($res->{kind}) && _is_json_string($res->{kind});
        my $kind = $res->{kind};
        next unless $kind eq 'dismiss' || $kind eq 'rerun';
        my $expected_keys = $kind eq 'dismiss' ? 4 : 5;
        next unless keys(%$res) == $expected_keys;
        next unless exists($res->{failure}) && exists($res->{authority}) && exists($res->{reason});
        next unless _is_nonempty_text($res->{authority}) && _is_nonempty_text($res->{reason});

        my $fail_id = _parse_event_ref($res->{failure});
        next unless defined $fail_id;
        my $fail_entry = $by_id{$fail_id};
        next unless $fail_entry && $fail_entry->{event}{outcome} eq 'fail';

        if ($kind eq 'dismiss') {
            $resolved_ids{$fail_id} = 1;
            next;
        }

        next unless exists $res->{passing};
        my $pass_id = _parse_event_ref($res->{passing});
        next unless defined $pass_id;
        my $pass_entry = $by_id{$pass_id};
        next unless $pass_entry;

        my $fail_event = $fail_entry->{event};
        my $pass_event = $pass_entry->{event};
        next unless $pass_entry->{index} > $fail_entry->{index};
        next unless $pass_event->{binding}{candidate} eq $target->{candidate};
        next unless $pass_event->{obligation} eq $fail_event->{obligation};
        next unless $pass_event->{case_id} eq $fail_event->{case_id};
        next unless $pass_event->{kind} eq $fail_event->{kind};
        next unless $pass_event->{kind} ne 'claim';
        next unless $pass_event->{outcome} eq 'pass';
        next unless $pass_event->{binding}{attempt} ne $fail_event->{binding}{attempt};

        $resolved_ids{$fail_id} = 1;
    }

    my (@open, @resolved);
    for my $entry (@scoped) {
        my $event = $entry->{event};
        next unless $event->{outcome} eq 'fail';
        my $id = _event_id_key($event->{binding}{attempt}, $event->{sequence});
        if ($resolved_ids{$id}) {
            push @resolved, $event;
        } else {
            push @open, $event;
        }
    }

    return { open => \@open, resolved => \@resolved };
}

1;
