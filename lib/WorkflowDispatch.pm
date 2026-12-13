package WorkflowDispatch;
use strict;
use warnings;
use Actualization ();
use TelosDelivery ();

# Resolve visit inputs before pinning the role or choosing a resume attempt.
# Only a legacy child needs a second history, owned by its batch.
sub plan {
    my ($instance,$stage,$history,$history_for) = @_;
    my $initial = $instance->{refs};
    my $provider = $stage->{provider} // 'local';
    $provider = $initial->{$stage->{provider_ref}} // $provider if exists $stage->{provider_ref};
    my $scheduled = !defined($stage->{executor}) && !defined($stage->{publish_ref}) && !defined($stage->{effect});
    my $legacy = $instance->{definition} eq $Actualization::parent || $instance->{definition} eq $Actualization::child;
    if ($scheduled && $legacy && !$initial->{admission}) {
        if (my $key = Actualization::provider_key($instance->{state})) {
            my $batch = $initial->{parent} ? $history_for->($initial->{parent}) : $history;
            if (my $providers = Actualization::providers_from_history($batch)) {
                $provider = $providers->{$key} // die "Missing retry provider for $key\n";
            }
        }
    }
    my $parent = Actualization::is_parent($instance);
    my $delivery = $parent || Actualization::is_child($instance);
    return {
        provider=>$provider, scheduled=>$scheduled, verify_candidate_tree=>$delivery,
        workspace_source=>$delivery ? 'visit' : $instance->{definition} eq $TelosDelivery::definition ? 'initial' : 'project',
        ($parent ? (publication_base=>$initial->{base_commit}) : ()),
    };
}

# Only first assignment resolves workspace inputs. A task's persisted
# configuration and checkpoint take precedence on every later visit.
sub workspace {
    my ($plan,$config,$initial,$refs) = @_;
    my $source = $config->{source};
    my $revision;
    if ($plan->{workspace_source} eq 'project') {
        $source = $refs->{$config->{source_ref}} // die "Missing workspace source reference\n"
            if defined $config->{source_ref};
        $revision = $refs->{$config->{revision_ref}} // die "Missing workspace checkpoint reference\n"
            if defined $config->{revision_ref};
    } else {
        $source = ($plan->{workspace_source} eq 'visit' ? $refs : $initial)->{base_commit};
    }
    return ({%$config,source=>$source},$revision);
}

1;
