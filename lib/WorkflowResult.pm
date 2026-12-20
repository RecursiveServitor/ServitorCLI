package WorkflowResult;
use strict;
use warnings;
use Digest::SHA qw(sha256_hex);
use Encode qw(encode_utf8);
use TelosInterview ();
use TelosAuthority ();
use TelosContracts ();
use TelosWork ();
use TelosTechnical ();
use TelosExploration ();
use TelosObligations ();
use Reflection ();
use VerificationDisposition ();

# Only trusted code supplies validators. Policies pin names, never executable
# code. A validator sees the original visit inputs and this result alone.
my %interpreters = (
    'verification.candidate.v1' => {check=>\&VerificationDisposition::check_candidate,diagnostic=>'verification_error',
        context=>\&VerificationDisposition::candidate_context,field=>'verification'},
    'verification.v1' => {check=>\&VerificationDisposition::check,diagnostic=>'verification_error',
        context=>\&VerificationDisposition::context,field=>'verification'},
    'reflection.observation.v1' => {check=>\&Reflection::check_observation,diagnostic=>'observation_error'},
    'reflection.v1' => {check=>\&Reflection::check,diagnostic=>'assessment_error',
        context=>\&Reflection::context,field=>'reflection'},
    'telos.explore.v1' => {check=>\&TelosExploration::interpret,diagnostic=>'exploration_error'},
    'telos.preview.v1' => {check=>\&TelosExploration::preview,diagnostic=>'exploration_error'},
    'telos.mixed-authority.v1' => {check=>\&TelosWork::interpret_mixed_authority,diagnostic=>'work_error'},
    'telos.work-question.v1' => {check=>\&TelosWork::interpret_work_question,diagnostic=>'work_error'},
    'telos.mixed.v1' => {check=>\&TelosWork::interpret_mixed,diagnostic=>'work_error'},
    'telos.work.v1' => {check=>\&TelosWork::interpret,diagnostic=>'work_error'},
    'telos.contracts.v1' => {check=>\&TelosContracts::check_interpretation,diagnostic=>'contract_error'},
    'telos.decompose.v1' => {check=>\&TelosContracts::check_decomposition,diagnostic=>'contract_error'},
    'telos.reuse-prose.v1' => {check=>\&TelosContracts::reuse_prose,diagnostic=>'contract_error'},
    'telos.revise-technical.v1' => {check=>\&TelosTechnical::interpret,diagnostic=>'contract_error'},
    'telos.review.v1' => {check=>\&TelosContracts::prepare_review,diagnostic=>'contract_error'},
    'telos.authority.v1' => {check=>\&TelosAuthority::check_interpretation,diagnostic=>'authority_error'},
    'telos.operator.v1' => {check=>\&TelosAuthority::prepare_review,diagnostic=>'authority_error'},
    'telos.technical.v1' => {check=>\&TelosContracts::check_technical,diagnostic=>'authority_error'},
    'telos.proposal.v1' => {check=>\&TelosInterview::check_proposal,diagnostic=>'proposal_error'},
);

# Resolve immutable inputs once, before the launch or any retry.
sub bind_context {
    my ($data,@inputs) = @_;
    for my $name (values %{$data->{result_interpreters} // {}}) {
        my $handler = $interpreters{$name};
        next unless $handler->{context};
        $data->{$handler->{field}} //= $handler->{context}->(@inputs,$data);
    }
}

sub validate_stage {
    my ($stage) = @_;
    if (exists $stage->{delivery_check}) {
        require DeliveryEvidence;
        DeliveryEvidence::validate($stage);
    }
    if (exists $stage->{invalid_result}) {
        die "An invalid-result transition requires interpreted read-only visits with history\n"
            unless TelosObligations::token($stage->{invalid_result})
                && ref($stage->{result_interpreters}) eq 'HASH' && keys %{$stage->{result_interpreters}}
                && ($stage->{provider} || $stage->{executor_profile})
                && $stage->{include_history} && $stage->{recovery}{read_only};
    }
    if (exists $stage->{result_interpreters}) {
        my $bindings = $stage->{result_interpreters};
        die "Expected result interpreters keyed by outcome\n"
            unless ref($bindings) eq 'HASH' && ref($stage->{outcomes}) eq 'HASH' && !exists $stage->{decision};
        my $verification;
        for my $outcome (sort keys %$bindings) {
            my $name = $bindings->{$outcome};
            die "No policy for interpreted outcome $outcome\n" unless exists $stage->{outcomes}{$outcome};
            die "Unknown result interpreter for $outcome\n"
                unless defined($name) && !ref($name) && exists $interpreters{$name};
            next unless ($interpreters{$name}{field} // '') eq 'verification';
            # Context is bound once per visit, before the outcome is known.
            die "Conflicting verification contexts on one stage\n"
                if defined $verification && $verification ne $name;
            $verification = $name;
            die "Verification diagnosis requires a read-only scheduled provider and history\n"
                unless ($stage->{provider} || exists $stage->{executor_profile})
                    && $stage->{include_history} && $stage->{recovery}{read_only};
        }
    }
    if (ref($stage->{decision}) eq 'HASH' && exists $stage->{decision}{preview_refs}) {
        my $decision = $stage->{decision};
        my $names = $decision->{preview_refs};
        die "Expected exclusive list of preview references\n" unless ref($names) eq 'ARRAY'
            && @$names && !exists($decision->{preview}) && !exists($decision->{preview_ref})
            && !grep { !TelosObligations::token($_) } @$names;
    }
    if (ref($stage->{decision}) eq 'HASH' && exists $stage->{decision}{delivery_review}) {
        TelosInterview::validate_review($stage->{decision}{delivery_review});
    }
}

# Return controller fields, never executor-supplied fields. Delivery checks
# and configured correction stages can route a rejection back to the workflow.
sub interpret {
    my ($instance,$data) = @_;
    if ($data->{delivery_check}) {
        require DeliveryEvidence;
        return DeliveryEvidence::assess($data);
    }
    my $outcome = $data->{result}{outcome};
    my $binding = $data->{result_interpreters};
    my $name = $binding ? $binding->{$outcome} : undef;
    # Older revision-two actions predate the policy field.
    $name //= 'telos.proposal.v1' if $outcome eq 'propose'
        && TelosInterview::is_interview($instance) && $instance->{revision} == $TelosInterview::delivery_revision;
    if (defined $name) {
        my $handler = $interpreters{$name} or die "Unknown pinned result interpreter $name\n";
        unless (eval { $handler->{check}->($instance,$data->{result}{refs},$data); 1 }) {
            my $reason = $@;
            chomp $reason;
            if (my $edge = $data->{invalid_result}) {
                # Retain the rejected attempt for inspection, but forward only
                # the trusted diagnostic. Never merge its refs into history.
                return {edge=>$edge,rejected_result=>$data->{result},
                    result=>{outcome=>'rejected',refs=>{diagnostic=>$reason}}};
            }
            return {failure=>{reason=>$reason,settled=>1},$handler->{diagnostic}=>$reason};
        }
    }
    die "No policy for outcome $outcome\n" unless exists $data->{outcomes}{$outcome};
    return {edge=>$data->{outcomes}{$outcome}};
}

sub decision_request {
    my ($bindings,$refs,$initial,$incoming) = @_;
    my %request = %$bindings;
    for my $field (qw(subject prompt preview)) {
        next unless exists $request{"${field}_ref"};
        my $ref = delete $request{"${field}_ref"};
        $request{$field} = $refs->{$ref} // die "Missing decision $field reference '$ref'\n";
    }
    if (my $names = delete $request{preview_refs}) {
        die "Expected preview reference names\n" unless ref($names) eq 'ARRAY' && @$names;
        $request{preview} = join "\n\n", map {
            $incoming->{$_} // die "Missing incoming preview reference '$_'\n"
        } @$names;
    }
    if (exists $request{subject_digest_ref}) {
        my $ref = delete $request{subject_digest_ref};
        die "Missing decision subject reference '$ref'\n" unless exists $refs->{$ref};
        $request{subject} = 'sha256:' . sha256_hex(encode_utf8($refs->{$ref}));
    }
    if (my $review = delete $request{delivery_review}) {
        TelosInterview::bind_review(\%request,$review,$initial,$incoming);
    }
    return \%request;
}

sub evidence {
    my ($d,$spec_head) = @_;
    my $subject = $d->{result}{refs}{candidate} // return;
    my $w = $d->{work};
    my $authority = $d->{actual_provider} // $d->{executor} // $d->{provider};
    $authority = ($d->{effect_receipt} // {})->{authority} // $d->{effect}{adapter} if $d->{effect};
    $authority = 'policy:' . $d->{policy_digest} if $d->{publication} || $d->{repository_gap};
    $authority = 'recovery-verifier:' . $d->{recovered_by}{verifier} if $d->{recovered_by};
    return {subject=>$subject,work=>$w ? $w->{ref} : undef,
        spec=>$w ? {id=>$w->{spec_id},revision=>$w->{spec_revision}} : $d->{delivery_spec},
        observed_spec_revision=>$spec_head, applicability=>$d->{delivery_spec}
            ? "Evidence applies to the submitted output and approved Spec revision only." : $w
            ? "Evidence applies to the submitted subject under the pinned Work and spec revisions only."
            : "Evidence applies to the submitted subject under the pinned workflow policy.",
        outcome=>$d->{result}{outcome},policy=>$d->{policy_digest},
        authority=>$authority,attempt=>$d->{recovered_by} ? $d->{recovered_by}{attempt} : $d->{attempt_id},
        evidence=>$d->{evidence},basis=>$d->{publication} ? $d->{publication}{basis} : $d->{effect} ? $d->{effect}{basis} : undef};
}

1;
