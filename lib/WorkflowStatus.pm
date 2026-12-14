package WorkflowStatus;
use strict;
use warnings;

# Both workflow instance reads and the graph join states at the pinned revision.
sub terminal {
    my ($visit) = @_;
    die "Workflow visit lacks pinned terminality\n" unless defined $visit->{terminal};
    return $visit->{terminal} ? 1 : 0;
}

# State names convey outcome conventions only after the visit is terminal.
# Custom terminal states do not, on their own, establish successful delivery.
sub outcome {
    my ($visit) = @_;
    return undef unless terminal($visit);
    return $visit->{declared_outcome} if defined $visit->{declared_outcome};
    my $state = $visit->{state};
    return 'cancelled' if $state =~ /\A(?:cancelled|stopped|superseded)\z/;
    return $state if $state =~ /\A(?:failed|rejected|blocked|observed)\z/;
    return 'succeeded' if $state =~ /\A(?:done|accepted|completed|succeeded|delivered|published|finished|satisfied)\z/;
    return 'unknown';
}

sub project {
    my ($node) = @_;
    my $state = $node->{visit_state};
    my $visit = {state=>$state,terminal=>$node->{terminal},declared_outcome=>$node->{declared_outcome}};
    my $terminal = terminal($visit);
    my $status = {state=>$state,lifecycle=>$terminal ? 'terminal' : 'active'};
    if ($terminal) {
        $status->{outcome} = outcome($visit);
        $status->{declared} = 1 if defined $visit->{declared_outcome};
        return $status;
    }
    my $phase = $node->{recovery_state} // '';
    if ($phase =~ /\Arecovery_(.+)\z/) {
        $status->{recovery} = $1;
    } elsif ($node->{retry} && $node->{retry}{available}) {
        $status->{recovery} = 'available';
    } elsif ($node->{retrying_prerequisite}) {
        $status->{recovery} = 'retrying';
    }
    if ($node->{decision} || ($node->{kind} eq 'interview' && $state =~ /\Aawaiting_(?:answer|review)\z/)) {
        $status->{obstruction} = 'decision';
    } elsif ($phase =~ /\A(?:failed|preparation_blocked|recovery_blocked)\z/) {
        $status->{obstruction} = $phase;
    } elsif ($node->{state} =~ /\A(?:failed|blocked|rejected)\z/) {
        $status->{obstruction} = $node->{state};
    }
    return $status;
}

sub blocks_dependents {
    my ($status) = @_;
    return $status->{outcome} ne 'succeeded' if $status->{lifecycle} eq 'terminal';
    return $status->{obstruction} || $status->{recovery};
}

1;
