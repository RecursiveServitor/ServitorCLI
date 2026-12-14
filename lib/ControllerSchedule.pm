package ControllerSchedule;
use strict;
use warnings;
use WorkflowStatus ();

sub parked { $_[0] eq 'failed' || $_[0] eq 'recovery_blocked' }

# Inputs are observations. Return only scalar identities and leave mutable
# action payloads with the interpreter. Preserve row order for ties.
sub decide {
    my ($snapshot) = @_;
    my $now = $snapshot->{now} // die "Missing scheduling time\n";
    my (@observe,@first,@retry);
    my $waiting = 0;
    for my $action (@{$snapshot->{actions}}) {
        next if $action->{state} =~ /\A(?:applied|recorded|superseded)\z/;
        $waiting = 1;
        my $at = $action->{retry_at};
        next if defined($at) && $at > $now;
        if (parked($action->{state}) && $snapshot->{heads}) {
            my $head = $snapshot->{heads}{$action->{instance}};
            next if $head && $head->{sequence} == $action->{sequence};
        }
        # A busy stream of new visits must not starve bounded receipt checks.
        if ($action->{state} eq 'effect_observing') {
            push @observe,$action->{id};
        } elsif (defined $at) {
            push @retry,$action;
        } else {
            push @first,$action->{id};
        }
    }
    return {
        immediate=>[@observe,@first],
        retries=>[map { $_->{id} } sort { $a->{retry_at} <=> $b->{retry_at} } @retry],
        fallback=>$waiting ? 'waiting' : 'idle',
    };
}

# Include settled actions in the visit index. Replaying a visit that already
# has a receipt would violate the unique (project,instance,sequence) binding.
sub preparations {
    my ($instances,$actions) = @_;
    my %covered;
    $covered{$_->{instance}}{$_->{sequence}} = 1 for @$actions;
    return [map { +{instance=>$_->{id},sequence=>$_->{sequence}} }
        grep { !WorkflowStatus::terminal($_) && !$covered{$_->{id}}{$_->{sequence}} } @$instances];
}

# A drain can observe a runner after the action was parked. It must wait for
# that runner without waking the parked action. Probe only relevant evidence.
sub drain_probe {
    my ($state) = @_;
    return 'launch' if $state eq 'launch_requested';
    return 'recovery' if $state eq 'recovery_queued';
    return 'runner' if $state =~ /\A(?:superseded|admission_wait|failed|recovery_blocked|recovery_decision)\z/;
    return 'in_flight' if $state =~ /\A(?:running|admission_reclaim|recovery_running|recovery_checkpoint|failure_checkpoint|result_recorded|queue_resolved|execution_resolved|delivered|transition_requested|discarding)\z/;
    return 'none';
}

sub drain_decision {
    my ($action,$evidence,$now) = @_;
    my $probe = drain_probe($action->{state});
    return 'ignore' if $probe eq 'none';
    return 'ignore' if $probe eq 'launch' && !$evidence->{dispatched};
    if ($probe eq 'runner' || ($probe eq 'recovery' && !$evidence->{dispatched})) {
        return $evidence->{live} ? 'wait' : 'ignore';
    }
    return ($action->{retry_at} // 0) > $now ? 'wait' : 'advance';
}

# Called only after every ordinary candidate has had its turn. A queued
# dependency or a parked failure can remain even when nothing can advance.
sub quiescence {
    my ($o) = @_;
    for my $reason (qw(paused draining changed ordinary writer live uncertain)) {
        return {eligible=>0,reason=>$reason} if $o->{$reason};
    }
    for my $a (@{$o->{actions}}) {
        my $state = $a->{state};
        next if drain_probe($state) eq 'runner'; # independently probed
        next if $state =~ /\A(?:linked|prepared|reassigning)\z/;
        next if $state =~ /\A(?:preparation_blocked|recovery_queued|queued|claimed|workspace_requested|effect_requested|publish_requested)\z/
            && ($a->{retry_at}//0) > $o->{now};
        return {eligible=>0,reason=>"in_flight:$state"};
    }
    return {eligible=>1};
}

1;
