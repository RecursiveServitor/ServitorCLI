package DeliveryAdmission;
use strict;
use warnings;
use JSON::PP ();

# One visit can own resources without consuming a worker. Index actions by
# visit so a failed predecessor never parks a later visit of the same child.
sub snapshot {
    my ($children,$actions) = @_;
    my %visit;
    $visit{$_->{instance}}{$_->{sequence}} = $_ for @$actions;
    my (%workers,%owners);
    for my $child (@$children) {
        my $id = $child->{id};
        my $action = $visit{$id}{$child->{sequence}} // {};
        my $state = $action->{state} // '';
        my $retry = $state eq 'prepared' && $action->{retrying};
        # A compensating visit restores a previously released claim. Waiting
        # for admission cannot itself reserve resources against another waiter.
        next if $retry && $action->{restored};
        my $parked = $retry || $state =~ /\A(?:failed|recovery_blocked|recovery_decision)\z/
            || ($state eq 'recovery_queued' && !$action->{dispatched});
        $workers{$id} = 1 unless $parked;
        $owners{$_}{$id} = 1 for @{resources($child)};
    }
    return {workers=>\%workers,owners=>\%owners};
}

sub resources {
    my ($child) = @_;
    return JSON::PP->new->decode($child->{refs}{resources});
}

sub available {
    my ($snapshot,$child,$parallel) = @_;
    my $id = $child->{id};
    my $workers = $snapshot->{workers};
    # A reassignment transfers the existing slot and any exclusive claims.
    return 0 if !$workers->{$id} && keys(%$workers) >= $parallel;
    for my $resource (@{resources($child)}) {
        my $owners = $snapshot->{owners}{$resource} // {};
        return 0 if grep { $_ ne $id } keys %$owners;
    }
    return 1;
}

1;
