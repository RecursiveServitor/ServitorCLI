package DeliveryEvidence;
use strict;
use warnings;
use JSON::PP;
use ExecutorArtifact ();
use ExecutorProfiles ();
use ObligationEvidence ();
use TelosObligations ();
use WorkflowRecovery ();
use WorkflowStore ();

my $json = JSON::PP->new->canonical;

# A project supplies the checks and transitions. Only the controller binds
# them to an approved revision, a particular submission and a durable visit.
sub validate {
    my ($stage) = @_;
    my $rule = $stage->{delivery_check};
    ExecutorProfiles::fields('delivery check',$rule,qw(kind obligations followups attempt_timeout_seconds));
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
        coalesce(p.operation_id,'publication:'||p.sequence) AS publication,r.body AS spec_body
        FROM publications p JOIN spec_revisions r ON p.spec_id=r.spec_id AND p.revision=r.revision
        WHERE p.project=$project AND p.spec_id=$spec AND p.revision=$rev")};
    die "Delivery inputs differ from the approved publication\n"
        unless $row && !grep { !defined($row->{$_}) || !defined($initial->{$_}) || $row->{$_} ne $initial->{$_} }
            qw(approval publisher publication spec_body);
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

sub bind {
    my ($data,$stage,$edges) = @_;
    edges($stage,$edges);
    die "A timed delivery check cannot own a task workspace\n"
        if $data->{work} && exists $stage->{delivery_check}{attempt_timeout_seconds};
    my $source = $data->{history}[-1];
    die "Delivery verification requires an incoming candidate\n"
        unless $source && TelosObligations::text($source->{refs}{candidate});
    $data->{delivery_spec} = publication($data->{initial_refs});
    $data->{delivery_check} = $stage->{delivery_check};
    # The receipt, candidate and diagnostic are controller outputs. Never
    # require the verifier to manufacture them to satisfy an outgoing edge.
    my %contracts = (verified=>['verification'],repair=>['gap'],incomplete=>['gap'],unresolved=>['gap']);
    $data->{contracts} = {map { $stage->{outcomes}{$_}=>$contracts{$_} } keys %contracts};
    $data->{result_contract} = \%contracts;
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
    if ($outcome ne 'unresolved' && !available($rule->{kind},$candidate)) {
        ($outcome,$gap) = ('repair','The submitted output is missing or its identity cannot be verified.');
    } elsif ($outcome eq 'verified') {
        my $report = eval { $json->decode($raw // '') };
        if (ref($report) ne 'HASH' || ($report->{spec}//'') ne $initial->{spec}
            || (exists $result->{refs}{candidate} && $result->{refs}{candidate} ne $candidate)
            || ($report->{candidate}//'') ne $candidate) {
            ($outcome,$gap) = ('incomplete','Verification must identify this Spec revision and submitted output.');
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
        candidate=>$candidate,basis=>$origin->{operation_id},status=>$outcome,
        (defined $raw ? (verification=>$raw) : ()),
        (defined $gap ? (gap=>$gap) : ()),
    };
    my $refs = {candidate=>$candidate,delivery=>$json->encode($receipt),
        ($outcome eq 'verified' ? (verification=>$raw) : (gap=>$gap))};
    return {edge=>$data->{outcomes}{$outcome},delivery_receipt=>$receipt,
        provider_result=>$result,result=>{outcome=>$outcome,refs=>$refs}};
}

1;
