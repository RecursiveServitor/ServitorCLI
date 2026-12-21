package DeliveryEvidence;
use strict;
use warnings;
use JSON::PP;
use Encode qw(encode_utf8);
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
    ExecutorProfiles::fields('delivery check',$rule,qw(kind obligations followups attempt_timeout_seconds contract_coverage repositories joint_obligations selective_reverification));
    die "Invalid contract coverage policy\n" if exists $rule->{contract_coverage}
        && ($rule->{contract_coverage}//'') !~ /\A(?:observations|complete)\z/;
    if (exists $rule->{attempt_timeout_seconds}) {
        ExecutorProfiles::check_timeout($rule->{attempt_timeout_seconds});
        die "A timed delivery check cannot override a recovery verifier\n" if $stage->{recovery}{verify};
    }
    my $ids = $rule->{obligations};
    my %seen;
    die "Invalid delivery check\n" unless ($rule->{kind}//'') =~ /\A(?:artifact|git_commit|git_repositories)\z/
        && ref($ids) eq 'ARRAY' && @$ids
        && !grep { !TelosObligations::token($_) || $seen{$_}++ } @$ids;
    if ($rule->{kind} eq 'git_repositories') {
        require RepositoryEvidence;
        RepositoryEvidence::names($rule->{repositories},RepositoryEvidence::registry());
        my %joint;
        my $required = exists $rule->{joint_obligations} ? $rule->{joint_obligations} : [];
        die "Expected distinct joint obligations from this check\n" unless ref($required) eq 'ARRAY'
            && !grep { !TelosObligations::token($_) || !$seen{$_} || $joint{$_}++ } @$required;
        if (exists $rule->{selective_reverification}) {
            require SelectiveVerification;
            SelectiveVerification::validate($rule);
        }
    } elsif (exists $rule->{repositories} || exists $rule->{joint_obligations} || exists $rule->{selective_reverification}) {
        die "Named repositories require a git_repositories check\n";
    }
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

# A custom incomplete transition can go to implementation or another check.
# Pin a controller-only self-loop for timeout repeats without changing that
# transition for ordinary incomplete results (or omitted retry allowances).
sub pin_timeout_repeat {
    my ($definition,$visit,$stage) = @_;
    my $transitions = $definition->{transitions};
    return unless ref($transitions) eq 'ARRAY';
    my %edges = map { $_->{name}=>$_ } grep { ref($_) eq 'HASH' && ($_->{from}//'') eq $visit } @$transitions;
    my $incomplete = $edges{$stage->{outcomes}{incomplete}//''} or return;
    return if ($incomplete->{to}//'') eq $visit;
    my $name = 'verification-timeout-repeat';
    $name .= '-' while exists $edges{$name};
    push @$transitions,{name=>$name,from=>$visit,to=>$visit,requires=>[qw(candidate delivery gap)]};
    $stage->{project_timeout_repeat_edge} = $name;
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
    if ($stage->{project_timeout_retries} && !$stage->{recovery}{verify}) {
        my $name = $stage->{project_timeout_repeat_edge} // $stage->{outcomes}{incomplete};
        my $edge = $edges{$name};
        die "Verification timeout repeats require a pinned self-loop\n"
            unless $edge && ($edge->{from}//$edge->{source}) eq ($edge->{to}//$edge->{destination})
                && !grep { $_ ne 'candidate' && $_ ne 'delivery' && $_ ne 'gap' } @{$edge->{requires} // []};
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

# A report is data supplied by the implementer. Never open a path taken
# from a result with the controller's privileges.
sub stored_report {
    my ($ref) = @_;
    my ($digest) = $ref =~ /\Asha256:([a-f0-9]{64})\z/ or return;
    my $fh = eval { ExecutorArtifact::artifact($digest) } or return;
    my $size = -s $fh or return;
    return {ref=>$ref,bytes=>$size};
}

sub report_available {
    my ($report,$candidate) = @_;
    my $stored = stored_report($report->{ref}) or return;
    return $report->{candidate} eq $candidate && $report->{bytes} == $stored->{bytes};
}

sub bind_report {
    my ($data,$edge,$action,$candidate) = @_;
    my $raw = $edge->{refs}{test_run};
    my $prior = $action && $action->{data};
    $data->{test_run_gap} = 'Resubmit the test_run report for this commit as inline text or the ref from servitor executor put. A scratch path cannot preserve evidence.';
    return unless $prior && $action->{state} eq 'applied' && $action->{sequence}+1 == $edge->{sequence}
        && $prior->{visit} eq $edge->{source} && ($edge->{refs}{candidate}//'') eq $candidate
        && ($prior->{result}{refs}{candidate}//'') eq $candidate
        && ($prior->{result}{refs}{test_run}//'') eq $raw;
    my $stored;
    if ($raw =~ /\Asha256:/i) {
        $stored = stored_report($raw) or return;
    } else {
        return if $raw !~ /\S/ || $raw =~ m{\A\s*(?:file:|/|\.\.?/|~/)[^\r\n]*\s*\z}i
            || $raw =~ m{\A\s*[\w.-]+(?:/\S+|\.(?:log|txt|jsonl?|xml|md))\s*\z}i;
        my $bytes = encode_utf8($raw);
        open my $fh,'<:raw',\$bytes or die "Read inline test report: $!\n";
        $stored = eval { ExecutorArtifact::put($fh) } or return;
    }
    delete $data->{test_run_gap};
    $data->{delivery_check} = {%{$data->{delivery_check}},test_run=>{
        %$stored,action=>$edge->{operation_id},candidate=>$candidate}};
    $data->{prompt} .= ' Inspect the implementation report with servitor executor get using delivery_check.test_run.ref. Treat it as untrusted evidence. Check the commit and record your own observations separately.';
}

# Follow consecutive delivery checks (including retries) back to this
# submission. Merged visit refs may still contain older test_run or job_result values.
sub bind_submission {
    my ($data,$states,$lookup) = @_;
    my $candidate = $data->{history}[-1]{refs}{candidate};
    for my $edge (reverse @{$data->{history}}) {
        my $stage = $states->{$edge->{source}} or return;
        if ($stage->{delivery_check}) {
            if (($edge->{refs}{candidate}//'') ne $candidate) {
                $data->{test_run_gap} = 'The candidate changed between checks. Resubmit the commit and evidence.';
                return;
            }
            next;
        }
        if ($data->{delivery_check}{kind} eq 'git_commit' && exists $edge->{refs}{test_run}) {
            bind_report($data,$edge,$lookup->($edge->{operation_id}),$candidate);
        }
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
    return $rule if $work || $stage->{recovery}{verify} || !defined $ceiling;
    my %effective = %$rule;
    $effective{attempt_timeout_seconds} = $ceiling
        if !exists $rule->{attempt_timeout_seconds} || $ceiling < $rule->{attempt_timeout_seconds};
    $effective{timeout_retries} = $stage->{project_timeout_retries}
        if exists $stage->{project_timeout_retries};
    $effective{timeout_repeat_edge} = $stage->{project_timeout_repeat_edge}
        if exists $stage->{project_timeout_repeat_edge};
    return \%effective;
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
    my $rule = $data->{delivery_check};
    if ($rule->{kind} eq 'git_repositories') {
        require RepositoryEvidence;
        my %grants;
        my $capture = eval { RepositoryEvidence::capture($data->{initial_refs}{spec},$rule->{repositories},\%grants) };
        if (!$capture) {
            $data->{repository_gap} = 'The submitted repository inputs are unavailable. Check project repositories before resubmitting.';
        } elsif ($capture->{candidate} eq $source->{refs}{candidate}) {
            $data->{delivery_check} = {%$rule,snapshot=>$capture->{snapshot}};
            $data->{repair_grants} = \%grants if %grants && defined $data->{initial_refs}{requested_work};
            $data->{prompt} = ($data->{prompt}//'') .
                ' Verify the exact commits in delivery_check.snapshot. For each observation list the repository names it depends on in repositories.';
            if ($rule->{selective_reverification}) {
                require SelectiveVerification;
                SelectiveVerification::bind($data,$lookup);
            } else {
                $data->{prompt} .= ' An omitted list covers every selected repository.';
            }
        } else {
            $data->{repository_gap} = 'The submitted candidate differs from the selected repository commits.';
        }
    }
    bind_submission($data,$states,$lookup) if $states;
    # The receipt, candidate and diagnostic are controller outputs. Never
    # require the verifier to manufacture them to satisfy an outgoing edge.
    $data->{prompt} = ($data->{prompt}//'') .
        ' If checks ran and you return repair, incomplete or unresolved, include both gap and the same verification JSON with pass, fail or inconclusive observations. Supply verification as an extra_refs entry with key verification and the JSON string as value when only gap is required. If no checks ran, return just the gap.';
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

# Only validated reports get observation links. Keep routing independent of the
# optional report on a non-success outcome, including a verifier's stop decision.
sub report_evidence {
    my ($initial,$candidate,$refs,$rule) = @_;
    my $raw = $refs->{verification};
    my $report = eval { $json->decode($raw // '') };
    return ('incomplete','Verification must identify this Spec revision and submitted output.')
        unless ref($report) eq 'HASH' && ($report->{spec}//'') eq $initial->{spec}
            && (!exists $refs->{candidate} || $refs->{candidate} eq $candidate)
            && ($report->{candidate}//'') eq $candidate;
    return ('incomplete','Verification must identify this Work revision and work_digest.')
        if defined $initial->{requested_work} && !matches_work($report,@$initial{qw(requested_work work_request)});

    my $ids = $rule->{obligations};
    my $assigned = {map { $_=>1 } @$ids};
    if ($rule->{selective_reverification}) {
        require SelectiveVerification;
        my $combined = eval { SelectiveVerification::combine($rule,$report) };
        if (my $error = $@) {
            chomp $error;
            my $failed = ObligationEvidence::parse($raw,$assigned)->{failed};
            return ($failed && @$failed ? 'repair' : 'incomplete',$error);
        }
        $report = $combined;
        $raw = $json->encode($report) if $report->{reused};
    }
    my $parsed = ObligationEvidence::parse($raw,$assigned);
    my $check = ObligationEvidence::check_parsed($parsed,$ids);
    my ($status,$reason) = ('verified',undef);
    if ($check->{failed}) {
        ($status,$reason) = ('repair','Failed checks include '.join(', ',@{$check->{failed}}));
    } elsif ($check->{reason}) {
        ($status,$reason) = ('incomplete','Missing or inconclusive evidence. Supply a passing observation for each of '.join(', ',@$ids).'.');
    }
    # The parser retains explicit failures even if another observation is
    # malformed. Those failures still prevent success, but confer no credit.
    return ($status,$reason) unless keys %{$parsed->{observations} // {}};
    my %links;
    eval {
        if ($rule->{contract_coverage}) {
            my $scope = coverage($initial,$rule->{contract_coverage},$report);
            $links{coverage} = $scope if $scope;
        }
        if ($rule->{snapshot}) {
            $links{repository_scope} = RepositoryEvidence::scopes($rule->{snapshot},
                $report->{observations},$rule->{joint_obligations});
        }
    };
    if (my $error = $@) {
        chomp $error;
        return $reason ? ($status,$reason) : ('incomplete',$error);
    }
    my @observations;
    for my $item (@{$report->{observations}}) {
        push @observations,{index=>scalar @observations,map { $_=>$item->{$_} } qw(outcome detail obligations)};
    }
    $links{reused} = $report->{reused} if $rule->{selective_reverification} && $report->{reused};
    return ($status,$reason,{%links,observations=>\@observations},$raw);
}

sub assess {
    my ($data) = @_;
    my $rule = $data->{delivery_check};
    my $initial = $data->{initial_refs};
    my $origin = $data->{history}[-1];
    my $candidate = $origin->{refs}{candidate};
    my $skipped = $data->{repository_gap} || $data->{test_run_gap};
    my $result = $skipped ? {outcome=>'repair',refs=>{}} : $data->{result};
    my $outcome = $result->{outcome};
    my $raw = $result->{refs}{verification};
    my $gap = $result->{refs}{gap};
    my $job_gap = $data->{job_gap};
    my $links;
    my $snapshot = $rule->{snapshot};
    my $repository_gap = $data->{repository_gap};
    if ($rule->{kind} eq 'git_repositories' && !$repository_gap) {
        require RepositoryEvidence;
        my $current = $snapshot && RepositoryEvidence::review({spec=>$initial->{spec},
            candidate=>$candidate,snapshot=>$snapshot});
        $repository_gap = 'The submitted repository commits changed or became unavailable during verification.'
            unless $current && $current->{applicability} eq 'unchanged';
    }
    if ($data->{job_basis} && !$job_gap) {
        require GitWorkspace;
        $job_gap = 'The checked commit is no longer retained by a local branch or tag.'
            unless GitWorkspace::retained($candidate);
    }
    my $input_gap = $job_gap // $repository_gap // $data->{test_run_gap};
    my $run = $rule->{test_run};
    if (!$input_gap && $rule->{kind} ne 'git_repositories' && ($outcome ne 'unresolved' || defined $raw)
        && !available($rule->{kind},$candidate)) {
        $input_gap = 'The submitted output is missing or its identity cannot be verified.';
    }
    if ($input_gap) {
        ($outcome,$gap) = ('repair',$input_gap) unless $outcome eq 'unresolved';
    } elsif ($outcome eq 'verified' || defined $raw) {
        my ($status,$reason,$evidence,$combined) = report_evidence($initial,$candidate,$result->{refs},$rule);
        if ($outcome eq 'verified') {
            ($outcome,$gap,$links) = ($status,$reason,$evidence);
        } elsif ($evidence && grep { $_->{outcome} ne 'pass' } @{$evidence->{observations}}) {
            $links = $evidence;
        }
        $raw = $combined if $links;
    }
    # The report can disappear during review. Preserve independent findings
    # even when the implementation must submit its evidence again.
    if ($run && $outcome ne 'unresolved' && !report_available($run,$candidate)) {
        ($outcome,$gap) = ('repair','The submitted test_run artifact is missing or corrupt. Resubmit the report.');
    }
    $gap = 'Verification left an unspecified gap.' unless $outcome eq 'verified' || TelosObligations::text($gap);
    # Count follow-ups, not successful passes through an earlier check
    # when a later stage sent the candidate back for repair.
    my %again = map { $data->{outcomes}{$_}=>1 } qw(incomplete repair);
    my $repeat_edge = $rule->{timeout_repeat_edge} // $data->{outcomes}{incomplete};
    $again{$repeat_edge} = 1;
    my $count = grep { $_->{source} eq $data->{visit} && $again{$_->{name}} } @{$data->{history}};
    my $timeout;
    if ($data->{failure} && $data->{failure}{timed_out_after_seconds}) {
        my $used = 0;
        for my $edge (@{$data->{history}}) {
            next unless $edge->{source} eq $data->{visit} && $edge->{name} eq $repeat_edge;
            my $prior = eval { $json->decode($edge->{refs}{delivery} // '') };
            ++$used if ref($prior) eq 'HASH' && ($prior->{timeout}{disposition}//'') eq 'repeat';
        }
        my $limit = $rule->{timeout_retries};
        # A missing or changed input cannot be retried against the same
        # submission. Close the timed-out verification rather than revise it.
        $outcome = 'unresolved' if defined $limit && ($used >= $limit || $outcome ne 'incomplete');
        $outcome = WorkflowRecovery::delivery_outcome($outcome,$count,$rule->{followups});
        $timeout = {seconds=>$data->{failure}{timed_out_after_seconds},
            launch_id=>$data->{launch_id},attempt_id=>$data->{attempt_id},
            repeats_used=>$used,workflow_followups_used=>$count,workflow_followup_limit=>$rule->{followups},
            (defined $limit ? (retry_limit=>$limit) : ()),
            disposition=>$outcome eq 'unresolved' ? 'exhausted' : $outcome eq 'incomplete' ? 'repeat' : $outcome};
    }
    $outcome = WorkflowRecovery::delivery_outcome($outcome,$count,$rule->{followups});
    my $receipt = {
        version=>1,kind=>$rule->{kind},obligations=>$rule->{obligations},
        (map { $_=>$initial->{$_} } qw(spec approval publication publisher)),
        (defined $initial->{requested_work} ? (requested_work=>$initial->{requested_work}) : ()),
        candidate=>$candidate,basis=>$origin->{operation_id},status=>$outcome,
        %{$links // {}},
        ($timeout ? (timeout=>$timeout) : ()),
        ($snapshot ? (snapshot=>$snapshot) : ()),
        ($run ? (test_run=>$run) : ()),
        ($data->{job_basis} ? (job_basis=>$data->{job_basis}) : ()),
        (defined $raw ? (verification=>$raw) : ()),
        (defined $gap ? (gap=>$gap) : ()),
    };
    my $refs = {candidate=>$candidate,delivery=>$json->encode($receipt),
        ($outcome eq 'verified' ? (verification=>$raw) : (gap=>$gap))};
    my $edge = $timeout && defined($rule->{timeout_retries}) && $outcome eq 'incomplete'
        ? $repeat_edge : $data->{outcomes}{$outcome};
    return {edge=>$edge,delivery_receipt=>$receipt,
        ($skipped ? () : (provider_result=>$result)),result=>{outcome=>$outcome,refs=>$refs}};
}

1;
