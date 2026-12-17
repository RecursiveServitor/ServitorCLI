package SubscriptionSources;
use strict;
use warnings;
use StateDB ();
use TelosInterview ();
use TelosAuthority ();
use TelosContracts ();
use TelosObligations ();

my %derived = map { $_=>1 } qw(title body authority contracts);

# Source and version are pinned in workflow_subscriptions.body.subscription.
# A cursor has meaning only within that source and project.
my %sources = (
    'telos.spec.published/1' => {
        derived=>\%derived,
        fields=>{map { $_=>1 } qw(id sequence type version subject publication instance visit approval criteria admission title body authority contracts)},
        frontier=>sub { TelosObligations::publication_frontier() },
        read=>sub {
            my ($db,$project,$row,$sub) = @_;
            my ($event) = TelosObligations::publication_events($row->{cursor},$row->{through_sequence},1);
            return unless $event;
            # Large documents stay off the event stream. Resolve only the
            # immutable revision requested by this particular binding.
            my @fields = (@{$sub->{require} // []},values %{$sub->{inputs}});
            return $event if grep { !$derived{$_} && !defined $event->{$_} } @fields;
            push @fields,values %{$sub->{optional_inputs} // {}};
            if (grep { $derived{$_} } @fields) {
                my ($id,$rev) = $event->{subject} =~ /\Atelos:spec:(.+):([0-9]+)\z/
                    or die "Invalid publication subject\n";
                my ($spec) = TelosInterview::rows('telos','spec','show','--id',$id,'--revision',$rev);
                @{$event}{qw(title body)} = @$spec{qw(title body)};
                $event->{contracts} = TelosContracts::serialize($spec->{contracts} // TelosContracts::empty())
                    if grep { $_ eq 'contracts' } @fields;
                $event->{authority} = TelosAuthority::serialize($spec->{authority} // TelosAuthority::empty())
                    if grep { $_ eq 'authority' } @fields;
            }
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
    my $source = $sources{$key} // die "Unsupported subscription source '$key'\n";
    return $source unless exists $sub->{scope};
    die "Unsupported subscription scope\n" unless $key eq 'project.quiescent/1'
        && ($sub->{scope}//'') eq 'stalled_delivery';
    return {%$source,origin_instance=>'instance',fields=>{
        %{$source->{fields}},map { $_=>1 } qw(instance selection evidence spec spec_body title approval publisher publication authority technical contracts requested_work work_request)
    }};
}

1;
