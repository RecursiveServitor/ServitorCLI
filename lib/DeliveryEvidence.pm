package DeliveryEvidence;
use strict;
use warnings;
use JSON::PP;
use ExecutorArtifact ();
use ExecutorProfiles ();
use ObligationEvidence ();
use TelosObligations ();
use TelosAuthority ();
use TelosContracts ();
use TelosWork ();
use WorkflowRecovery ();
use WorkflowStore ();

my $json = JSON::PP->new->canonical;

# A project supplies the checks and transitions. Only the controller binds
# them to an approved revision, a particular submission and a durable visit.
sub validate {
    my ($stage) = @_;
    my $rule = $stage->{delivery_check};
    ExecutorProfiles::fields('delivery check',$rule,qw(kind obligations followups attempt_timeout_seconds contract_coverage));
    die "Invalid contract coverage policy\n" if exists $rule->{contract_coverage}
        && ($rule->{contract_coverage}//'') !~ /\A(?:observations|complete)\z/;
    if (exists $rule->{attempt_timeout_seconds}) {
        ExecutorProfiles::check_timeout($rule->{attempt_timeout_seconds});
        die "A timed delivery check cannot override a recovery verifier\n" if $stage->{recovery}{verify};
    }
    my $ids = $rule->{obligations};
    my %seen;
    die "Invalid delivery check\n" unless ($rule->{kind}//'') =~ /\A(?:artifact|git_commit)\z/
        && ref($ids) eq 'ARRAY' && @$ids
        && !grep { !TelosObligations::token($_) || $seen{$_}++ } @$ids;
    die "Expected a nonnegative delivery followup count\n"
        unless ($rule->{followups}//'') =~ /\A(?:0|[1-9][0-9]*)\z/;
    die "Delivery verification requires a read-only executor with history\n"
        unless $stage->{executor_profile} && $stage->{include_history} && $stage->{recovery}{read_only}
            && !grep { exists $stage->{$_} } qw(result_interpreters outcomes_by_input followups workflow_catalog);
    my $outcomes = $stage->{outcomes};
    ExecutorProfiles::fields('delivery outcomes',$outcomes,qw(verified incomplete repair unresolved));
    my %edges;
    for (qw(verified incomplete repair unresolved)) {
        my $name = WorkflowStore::name($outcomes->{$_});
        die "Delivery outcomes require distinct transitions\n" if $edges{$name}++;
    }
}

sub edges {
    my ($stage,$edges,$terminal) = @_;
    my %edges = map { $_->{name}=>$_ } @$edges;
    for my $outcome (keys %{$stage->{outcomes}}) {
        my $edge = $edges{$stage->{outcomes}{$outcome}};
        my %available = (candidate=>1,delivery=>1,($outcome eq 'verified' ? 'verification' : 'gap')=>1);
        die "Invalid delivery transition for $outcome\n"
            unless $edge && !grep { !$available{$_} } @{$edge->{requires} // []};
        next unless $terminal;
        my $end = $terminal->{$edge->{to}};
        die "Delivery follow-up must continue the workflow\n" if $end && $outcome =~ /^(repair|incomplete)$/;
        die "Unresolved delivery must close with a non-success outcome\n"
            if $outcome eq 'unresolved' && (!$end || $end eq 'succeeded');
    }
}

# Check the immutable revision, including the text the executor received.
sub publication {
    my ($initial) = @_;
    my ($id,$rev) = ($initial->{spec}//'') =~ /\Atelos:spec:(.+):([1-9][0-9]*)\z/
        or die "Delivery requires a revision-qualified Spec\n";
    my $project = TelosObligations::project();
    my $spec = TelosObligations::quote($id);
    my ($row) = @{TelosObligations::read_rows("SELECT p.approval,p.instance AS publisher,
        coalesce(p.operation_id,'publication:'||p.sequence) AS publication,r.body AS spec_body,a.record AS authority,c.record AS contracts
        FROM publications p JOIN spec_revisions r ON p.spec_id=r.spec_id AND p.revision=r.revision
        LEFT JOIN spec_contracts c ON c.spec_id=p.spec_id AND c.revision=p.revision
        LEFT JOIN spec_authority a ON a.spec_id=p.spec_id AND a.revision=p.revision
        WHERE p.project=$project AND p.spec_id=$spec AND p.revision=$rev")};
    die "Delivery inputs differ from the approved publication\n"
        unless $row && !grep { !defined($row->{$_}) || !defined($initial->{$_}) || $row->{$_} ne $initial->{$_} }
            qw(approval publisher publication spec_body);
    TelosWork::verify($initial);
    my $blank = TelosContracts::serialize(TelosContracts::empty());
    die "Delivery contracts differ from the publication\n"
        unless ($initial->{contracts} // $blank) eq ($row->{contracts} // $blank);
    my $empty = TelosAuthority::serialize(TelosAuthority::empty());
    my $authority = $row->{authority} // $empty;
    die "Delivery authority differs from the publication\n"
        unless ($initial->{authority} // $empty) eq $authority;
    if (defined $initial->{technical}) {
        TelosContracts::check_technical({refs=>{authority=>$authority,contracts=>$row->{contracts}}},{technical=>$initial->{technical}});
    }
    return {id=>$id,revision=>0+$rev};
}

sub available {
    my ($kind,$ref) = @_;
    if ($kind eq 'artifact') {
        my ($digest) = $ref =~ /\Asha256:([a-f0-9]{64})\z/ or return;
        return eval { my $fh = ExecutorArtifact::artifact($digest); 1 };
    }
    return $kind eq 'git_commit' && TelosObligations::object_id($ref)
        && (TelosObligations::head($ref)//'') eq $ref;
}

# Follow consecutive delivery checks (including retries) back to this
# submission. Merged visit refs can still contain an older job_result.
sub bind_job {
    my ($data,$states,$lookup) = @_;
    my $candidate = $data->{history}[-1]{refs}{candidate};
    for my $edge (reverse @{$data->{history}}) {
        my $stage = $states->{$edge->{source}} or return;
        next if $stage->{delivery_check};
        return unless $stage->{job} && ($stage->{job}{source}//'') eq 'retained';
        my $id = $edge->{operation_id};
        my $action = $lookup->($id);
        my $prior = $action && $action->{data};
        my $raw = $edge->{refs}{job_result};
        my $receipt = eval { $json->decode($raw // '') };
        $data->{job_basis} = $id;
        # Only the applied local job can supply this evidence. An external
        # transition or a passing provider assertion cannot replace it.
        $data->{job_gap} = 'The check receipt is missing, mismatched or unsuccessful.'
            unless $prior && $action->{state} eq 'applied' && $action->{sequence}+1 == $edge->{sequence}
                && $prior->{job} && $prior->{visit} eq $edge->{source}
                && ($prior->{result}{outcome}//'') =~ /\A(?:reported|passed)\z/
                && ref($receipt) eq 'HASH' && ($receipt->{state}//'') eq 'finished'
                && ($receipt->{exit_status}//'') eq '0'
                && ($receipt->{id}//'') eq $prior->{launch_id}
                && ($prior->{result}{refs}{job_result}//'') eq $raw
                && ($edge->{refs}{candidate}//'') eq $candidate
                && ($receipt->{candidate}//'') eq $candidate;
        return;
    }
}

sub effective_check {
    my ($stage,$work) = @_;
    my $rule = $stage->{delivery_check};
    die "A timed delivery check cannot own a task workspace\n"
        if $work && exists $rule->{attempt_timeout_seconds};
    my $ceiling = $stage->{project_attempt_timeout_seconds};
    return $rule if $work || $stage->{recovery}{verify} || !defined $ceiling
        || (exists $rule->{attempt_timeout_seconds} && $rule->{attempt_timeout_seconds} <= $ceiling);
    return {%$rule,attempt_timeout_seconds=>$ceiling};
}

# Bind the verifier's own report to the immutable request, including
# instructions, criteria and contract pins. Recompute at acceptance too.
sub work_digest {
    my ($raw) = @_;
    return 'sha256:' . TelosObligations::digest($json->decode($raw));
}

sub matches_work {
    my ($report,$ref,$raw) = @_;
    return ref($report) eq 'HASH' && ($report->{requested_work}//'') eq $ref
        && ($report->{work_digest}//'') eq work_digest($raw);
}

sub bind {
    my ($data,$stage,$edges,$states,$lookup) = @_;
    edges($stage,$edges);
    $data->{delivery_check} = effective_check($stage,$data->{work});
    my $source = $data->{history}[-1];
    die "Delivery verification requires an incoming candidate\n"
        unless $source && TelosObligations::text($source->{refs}{candidate});
    $data->{delivery_spec} = publication($data->{initial_refs});
    if (defined $data->{initial_refs}{requested_work}) {
        $data->{delivery_check} = {%{$data->{delivery_check}},
            work_digest=>work_digest($data->{initial_refs}{work_request})};
        $data->{prompt} = ($data->{prompt}//'') .
            ' Check this Work against its instructions and criteria. In the verification JSON include requested_work from initial_refs.requested_work and work_digest from delivery_check.work_digest.';
    }
    bind_job($data,$states,$lookup) if $states;
    # The receipt, candidate and diagnostic are controller outputs. Never
    # require the verifier to manufacture them to satisfy an outgoing edge.
    my %contracts = (verified=>['verification'],repair=>['gap'],incomplete=>['gap'],unresolved=>['gap']);
    $data->{contracts} = {map { $stage->{outcomes}{$_}=>$contracts{$_} } keys %contracts};
    $data->{result_contract} = \%contracts;
}

# Reviewers identify the contracts behind each observation. Resolve pins
# from the immutable handoff, never from a report or the current head.
sub coverage {
    my ($initial,$policy,$report) = @_;
    my $graph = $json->decode($initial->{contracts}//'{"entities":[]}');
    return unless @{$graph->{entities}} || grep { exists $_->{entities} } @{$report->{observations}};
    my @links;
    my %covered;
    for my $observation (@{$report->{observations}}) {
        die "Each observation needs an entities array\n" unless exists $observation->{entities};
        my $scope = TelosWork::contract_scope($graph,$observation->{entities});
        $covered{$_} = 1 for @{$scope->{entities}};
        push @links,{index=>scalar @links,obligations=>$observation->{obligations},%$scope};
    }
    if ($policy eq 'complete') {
        my $request = $initial->{work_request} ? $json->decode($initial->{work_request}) : undef;
        my @required = $request ? @{$request->{entities}} : map { $_->{id} } @{$graph->{entities}};
        my @missing = grep { !$covered{$_} } @required;
        die "Missing contract evidence for " . join(', ',@missing) . "\n" if @missing;
    }
    return \@links;
}

sub assess {
    my ($data) = @_;
    my $rule = $data->{delivery_check};
    my $initial = $data->{initial_refs};
    my $origin = $data->{history}[-1];
    my $candidate = $origin->{refs}{candidate};
    my $result = $data->{result};
    my $outcome = $result->{outcome};
    my $raw = $result->{refs}{verification};
    my $gap = $result->{refs}{gap};
    my $job_gap = $data->{job_gap};
    my $coverage;
    if ($data->{job_basis} && !$job_gap) {
        require GitWorkspace;
        $job_gap = 'The checked commit is no longer retained by a local branch or tag.'
            unless GitWorkspace::retained($candidate);
    }
    if ($outcome ne 'unresolved' && $job_gap) {
        ($outcome,$gap) = ('repair',$job_gap);
    } elsif ($outcome ne 'unresolved' && !available($rule->{kind},$candidate)) {
        ($outcome,$gap) = ('repair','The submitted output is missing or its identity cannot be verified.');
    } elsif ($outcome eq 'verified') {
        my $report = eval { $json->decode($raw // '') };
        if (ref($report) ne 'HASH' || ($report->{spec}//'') ne $initial->{spec}
            || (exists $result->{refs}{candidate} && $result->{refs}{candidate} ne $candidate)
            || ($report->{candidate}//'') ne $candidate) {
            ($outcome,$gap) = ('incomplete','Verification must identify this Spec revision and submitted output.');
        } elsif (defined $initial->{requested_work}
            && !matches_work($report,@$initial{qw(requested_work work_request)})) {
            ($outcome,$gap) = ('incomplete','Verification must identify this Work revision and work_digest.');
        } else {
            my $ids = $rule->{obligations};
            my $check = ObligationEvidence::publication_check($raw,{map { $_=>1 } @$ids},$ids);
            if ($check->{reason}) {
                $outcome = $check->{failed} ? 'repair' : 'incomplete';
                $gap = $check->{failed}
                    ? 'Failed checks include '.join(', ',@{$check->{failed}})
                    : 'Missing or inconclusive evidence. Supply a passing observation for each of '.join(', ',@$ids).'.';
            } else {
                $gap = undef;
                if (my $policy = $rule->{contract_coverage}) {
                    $coverage = eval { coverage($initial,$policy,$report) };
                    if (my $error = $@) {
                        chomp $error;
                        ($outcome,$gap) = ('incomplete',$error);
                    }
                }
            }
        }
    }
    $gap = 'Verification left an unspecified gap.' unless $outcome eq 'verified' || TelosObligations::text($gap);
    # Count follow-ups, not successful passes through an earlier check
    # when a later stage sent the candidate back for repair.
    my %again = map { $data->{outcomes}{$_}=>1 } qw(incomplete repair);
    my $count = grep { $_->{source} eq $data->{visit} && $again{$_->{name}} } @{$data->{history}};
    $outcome = WorkflowRecovery::delivery_outcome($outcome,$count,$rule->{followups});
    my $receipt = {
        version=>1,kind=>$rule->{kind},obligations=>$rule->{obligations},
        (map { $_=>$initial->{$_} } qw(spec approval publication publisher)),
        (defined $initial->{requested_work} ? (requested_work=>$initial->{requested_work}) : ()),
        candidate=>$candidate,basis=>$origin->{operation_id},status=>$outcome,
        ($coverage ? (coverage=>$coverage) : ()),
        ($data->{job_basis} ? (job_basis=>$data->{job_basis}) : ()),
        (defined $raw ? (verification=>$raw) : ()),
        (defined $gap ? (gap=>$gap) : ()),
    };
    my $refs = {candidate=>$candidate,delivery=>$json->encode($receipt),
        ($outcome eq 'verified' ? (verification=>$raw) : (gap=>$gap))};
    return {edge=>$data->{outcomes}{$outcome},delivery_receipt=>$receipt,
        provider_result=>$result,result=>{outcome=>$outcome,refs=>$refs}};
}

1;
