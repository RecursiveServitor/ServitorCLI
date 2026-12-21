package WorkflowDispatch;
use strict;
use warnings;
use Actualization ();
use ExecutorProfiles ();
use TelosDelivery ();

sub visit_refs {
    my ($instance,$history)=@_;
    my %refs = %{$instance->{refs}};
    for my $edge (@$history) {
        $refs{$_} = $edge->{refs}{$_} for keys %{$edge->{refs}};
    }
    return \%refs;
}

# Resolve visit inputs before pinning the role or choosing a resume attempt.
# Only a legacy child needs a second history, owned by its batch.
sub plan {
    my ($instance,$stage,$history,$history_for,$capable) = @_;
    my $initial = $instance->{refs};
    my $provider = $stage->{provider} // 'local';
    $provider = $initial->{$stage->{provider_ref}} // $provider if exists $stage->{provider_ref};
    my $scheduled = !defined($stage->{executor}) && !defined($stage->{publish_ref}) && !defined($stage->{effect});
    my $legacy = $instance->{definition} eq $Actualization::parent || $instance->{definition} eq $Actualization::child;
    my $binding;
    if (exists $stage->{executor_profile}) {
        $binding = $stage->{pinned_executor} // $capable // ExecutorProfiles::bind($stage->{executor_profile});
        $provider = $binding->{provider};
    } elsif ($scheduled && $legacy && !$initial->{admission}) {
        if (my $key = Actualization::provider_key($instance->{state})) {
            my $batch = $initial->{parent} ? $history_for->($initial->{parent}) : $history;
            if (my $providers = Actualization::providers_from_history($batch)) {
                $provider = $providers->{$key} // die "Missing retry provider for $key\n";
            }
        }
    }
    my $parent = Actualization::is_parent($instance);
    my $delivery = $parent || Actualization::is_child($instance);
    # Keep the provider and workspace but never resume the disputed sessions.
    my $fresh = $parent && $instance->{state} =~ /\A(?:testing|reviewing)\z/
        && grep { $_->{name} eq 'recheck_dispute' } @$history;
    return {
        ($binding ? %$binding : ()),
        fresh_session=>$fresh, provider=>$provider, scheduled=>$scheduled, verify_candidate_tree=>$delivery,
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

# The controller supplies earlier applied actions from this instance.
# The scheduler still checks the adapter path before passing a handle.
sub source_attempt {
    my ($data,$prior) = @_;
    my $candidate = $data->{refs}{candidate} // return;
    my $best;
    for my $old (@$prior) {
        # The immediately preceding timeout repeat requires a new session
        # even when the expired invocation selected a different provider.
        my $timeout = ($old->{data}{delivery_receipt} // {})->{timeout};
        return if defined $data->{sequence} && $old->{sequence}+1 == $data->{sequence}
            && $old->{data}{visit} eq $data->{visit}
            && $timeout && exists $timeout->{retry_limit} && $timeout->{disposition} eq 'repeat';
        next if $best && $old->{sequence} <= $best->{sequence};
        my $p = $old->{data};
        next unless $p->{visit} eq $data->{visit} && $p->{attempt_id}
            && ($p->{refs}{work} // '') eq ($data->{refs}{work} // '')
            && ($p->{result}{refs}{candidate} // '') eq $candidate
            && ($p->{actual_provider} // $p->{provider} // '') eq $data->{provider};
        # A recovered result belongs to the verifier, not the failed session.
        next if $p->{recovered_by};
        next unless ExecutorProfiles::same_route($data->{executor_route},$p->{actual_executor_route} // $p->{executor_route});
        if ($data->{role_binding} || $p->{role_binding}) {
            next unless $data->{role_binding} && $p->{role_binding}
                && $data->{role_binding}{digest} eq $p->{role_binding}{digest};
        }
        $best = $old;
    }
    # A missing check receipt can refer to an interrupted session. Start
    # fresh even if an earlier visit also used that same session handle.
    return if $best && $best->{data}{delivery_check} && $best->{data}{failure};
    return $best ? $best->{data}{attempt_id} : undef;
}

sub replace_provider {
    my ($data,$provider) = @_;
    return unless defined $provider && $provider ne $data->{provider};
    $data->{provider} = $provider;
    delete @{$data}{qw(source_attempt executor_route executor_plan)};
    # A provider override retires the previous alternatives and session,
    # but the attempt ceiling still applies to the new route.
    my $deadline = $data->{delivery_check} // $data->{read_only_deadline};
    if ($deadline && exists $deadline->{attempt_timeout_seconds}) {
        $data->{executor_route} = {profile=>'reassigned',provider=>$provider};
        $data->{executor_plan} = [{provider=>$provider}];
    }
}

# Retire the outgoing identities before replacing any of them. A lost
# queue claim does not erase the obligation to close its Telos execution.
sub retirement {
    my ($action,$claimed) = @_;
    my $d = $action->{data};
    my %plan;
    return \%plan unless $d->{queue_id};
    $plan{queue} = ['fail','--id',$d->{queue_id},'--token',$d->{claim_token} // $d->{launch_id},
        '--reason',$d->{failure}{reason} // 'Attempt failed'] if $claimed;
    $plan{telos} = ['execution','update','--id',$d->{execution_id} // $action->{id},
        '--queue-id',$d->{queue_id},'--run-id',$d->{run_id} // $d->{launch_id},
        '--provider',$d->{actual_provider} // $d->{provider},'--status','failed'] if $d->{work};
    return \%plan;
}

sub replace_launch {
    my ($d,$new,$provider) = @_;
    replace_provider($d,$provider);
    delete @{$d}{qw(claim_token admission request spawned_at run_id attempt_id actual_provider actual_executor_route result result_path
        retry_token workspace_revision failure edge evidence decision proposal_error recovered_by transition)};
    $d->{launch_id} = $new;
}

# Retry and verified resume start a new execution. A checkpoint is a
# precondition for opening the workspace, never output of the next launch.
sub restart {
    my ($d,$new,$provider) = @_;
    push @{$d->{previous_attempts}}, {map { $_=>$d->{$_} } grep { exists $d->{$_} }
        qw(launch_id execution_id run_id attempt_id provider actual_provider executor_route actual_executor_route queue_id queue_operation_id workspace_revision
           result result_path failure evidence decision recovered_by proposal_error)};
    push @{$d->{investigations}}, delete $d->{recovery} if $d->{recovery};
    $d->{required_workspace_revision} = $d->{failure}{checkpoint};
    delete @{$d}{qw(queue_id queue_operation_id submission_key workspace_gate control_project)};
    delete $d->{source_attempt} if $d->{failure}{timed_out_after_seconds};
    replace_launch($d,$new,$provider);
    $d->{execution_id} = $new if $d->{work};
}

# Reassignment transfers the existing claim and open workspace in place.
sub reassign {
    my ($d,$gate) = @_;
    my $replacement = delete $d->{replacement};
    if ($replacement->{executor}) {
        @{$d}{qw(executor executor_digest)} = @{$replacement}{qw(executor executor_digest)};
    }
    $replacement->{previous_route} = $d->{executor_route} if $d->{executor_route};
    replace_launch($d,$replacement->{to},$replacement->{provider});
    $d->{workspace_gate} = $gate if $d->{task};
    push @{$d->{reassignments}}, $replacement;
}

1;
