package SubscriptionSources;
use strict;
use warnings;
use StateDB ();
use TelosObligations ();

# Source and version are pinned in workflow_subscriptions.body.subscription.
# A cursor has meaning only within that source and project.
my %sources = (
    'telos.spec.published/1' => {
        fields=>{map { $_=>1 } qw(id sequence type version subject publication instance visit approval criteria admission)},
        frontier=>sub { TelosObligations::publication_frontier() },
        read=>sub {
            my ($db,$project,$row) = @_;
            my ($event) = TelosObligations::publication_events($row->{cursor},$row->{through_sequence},1);
            return $event;
        },
        origin_instance=>'instance',
        replay_history=>1,
        preparers=>{'telos.delivery'=>1},
    },
    'project.quiescent/1' => {
        fields=>{map { $_=>1 } qw(id sequence type version snapshot digest)},
        frontier=>sub {
            my ($db,$project) = @_;
            return StateDB::query($db,"SELECT coalesce(max(sequence),0) AS head
                FROM quiescence_events WHERE project=$project",1)->[0]{head};
        },
        # The producer binds selected subscribers atomically with the event.
        # Scanning this stream as a broadcast would replay earlier snapshots.
        preparers=>{},
    },
);

sub source {
    my ($sub) = @_;
    my $key = ($sub->{event} // '') . '/' . ($sub->{version} // '');
    return $sources{$key} // die "Unsupported subscription source '$key'\n";
}

1;
