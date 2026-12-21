package ProjectCorrections;
use strict;
use warnings;
use JSON::PP ();
use DeliveryEvidence ();
use StateDB ();
use TelosContracts ();
use TelosObligations ();

# One acceptance note per selected workflow. Use this same projection when
# importing the evidence and when checking an already accepted correction.
sub note {
    my ($item) = @_;
    my $last = $item->{checks}[-1];
    return {instance=>$item->{instance},
        map { $_=>$last->{$_} } grep { exists $last->{$_} }
            qw(action candidate spec requested_work snapshot repository_scope reused)};
}

# Only accepted evidence for the current, original request can contribute.
# Approval alone, a verdict alone or an unrelated manual acceptance cannot.
sub sources {
    my ($db,$project) = @_;
    my $rows = TelosObligations::read_rows("SELECT w.ref,q.record,e.ref AS action,e.id,e.note,
            json_extract(q.record,'\$.kind') AS kind,u.authority,a.rationale
        FROM telos_work w JOIN work_requests q ON q.work_id=w.id
        JOIN acceptances a ON a.work_id=w.id AND a.work_revision=w.revision
        JOIN acceptance_authorities u ON u.work_id=w.id
        JOIN acceptance_evidence l ON l.work_id=w.id JOIN evidence e ON e.id=l.evidence_id
        JOIN executions x ON x.seq=e.execution AND x.project=w.project
            AND x.work_id=w.id AND x.work_revision=w.revision
        WHERE w.project=".TelosObligations::project()." AND w.state='accepted'
            AND w.revision=1 AND w.current_revision=w.revision AND json_extract(q.record,'\$.kind') IN ('correction','investigation')
            AND length(u.authority)>0 AND length(a.rationale)>0 AND x.status='succeeded'
            AND e.kind='delivery_check' AND e.id='delivery-'||e.ref AND x.id=e.id");
    # Visit numbers are local to an instance. Compare applied controller
    # events across workflows, including those committed in the same second.
    my $events = StateDB::query($db,"SELECT action,sequence FROM events WHERE project=$project
        AND state='applied' AND event='transition_receipt'",1);
    return {verified=>{map { $_->{action}=>$_ } @$rows},
        accepted=>{map { $_->{action}=>$_ } grep { $_->{kind} eq 'correction' } @$rows},
        order=>{map { $_->{action}=>$_->{sequence} } @$events}};
}

# Compare obligation by obligation, independent of report order. A joint
# check cannot replace a client check. Count repeated observations and keep
# direct contracts distinct from the dependencies they pull in.
sub obligations {
    my ($check,$evidence) = @_;
    my $observations = $check->{observations};
    my $report = eval { JSON::PP->new->decode($check->{verification}//'') };
    return unless $observations && @$observations && @{$check->{obligations}//[]}
        && ref($report) eq 'HASH' && ref($report->{observations}) eq 'ARRAY'
        && ($report->{spec}//'') eq $check->{spec} && ($report->{candidate}//'') eq $check->{candidate}
        && @$observations == @{$report->{observations}}
        && @$observations == @{$check->{repository_scope}//[]} && @$observations == @{$check->{coverage}//[]};
    return if $evidence && !DeliveryEvidence::matches_work($report,$evidence->{ref},$evidence->{record});
    my (%counts,%seen);
    for my $i (0..$#$observations) {
        my $finding = $observations->[$i];
        my $link = $check->{coverage}[$i];
        my $scope = $check->{repository_scope}[$i];
        return unless $finding->{outcome} eq 'pass' && !grep { ($_->{index}//-1) != $i } ($finding,$link,$scope);
        # A legacy implicit all-repository scope cannot prove a joint test.
        my $raw = $report->{observations}[$i];
        return unless ref($raw) eq 'HASH' && ($raw->{outcome}//'') eq 'pass'
            && TelosContracts::serialize($raw->{obligations}) eq TelosContracts::serialize($finding->{obligations});
        my $explicit = $raw->{repositories};
        return unless ref($explicit) eq 'ARRAY' && @$explicit
            && TelosContracts::serialize([sort @$explicit]) eq TelosContracts::serialize($scope->{repositories})
            && @{$link->{entities}//[]} && @{$link->{pins}//[]}
            && TelosContracts::serialize($link->{obligations}) eq TelosContracts::serialize($finding->{obligations});
        for my $id (@{$finding->{obligations}}) {
            my $key = TelosContracts::serialize([$id,$scope->{repositories},$link->{entities},$link->{pins}]);
            ++$counts{$key};
            $seen{$id} = 1;
        }
    }
    return if grep { !$seen{$_} } @{$check->{obligations}};
    return \%counts;
}

sub covers {
    my ($base,$item,$instances,$sources) = @_;
    my ($old,$new) = map { $_->{checks}[-1] } ($base,$item);
    my $evidence = $sources->{accepted}{$new->{action}} or return;
    my $order = $sources->{order};
    return unless $order->{$old->{action}} && ($order->{$new->{action}}//0) > $order->{$old->{action}}
        && $base->{selection} eq $item->{selection} && !defined $old->{requested_work}
        && $item->{requested_work} eq $evidence->{ref} && ($new->{requested_work}//'') eq $evidence->{ref}
        && ($evidence->{note}//'') eq TelosContracts::serialize(note($item));
    return if grep { !defined($old->{$_}) || ($new->{$_}//'') ne $old->{$_} } qw(spec approval publisher publication);
    my ($before,$after) = map { $instances->{$_->{instance}}{refs} } ($base,$item);
    return unless ($before->{technical}//'[]') eq ($after->{technical}//'[]')
        && ($after->{work_request}//'') eq $evidence->{record};
    my $review = $base->{repository_review};
    return if $review->{specification} || @{$review->{unavailable}} || !keys %{$review->{changed}};
    my $current = {%{$old->{snapshot}},repositories=>{%{$old->{snapshot}{repositories}},%{$review->{changed}}}};
    return unless TelosContracts::serialize($current) eq TelosContracts::serialize($new->{snapshot});
    my $needed = obligations($old) or return;
    my $provided = obligations($new,$evidence) or return;
    return if grep { ($provided->{$_}//0) < $needed->{$_} } keys %$needed;
    return {requested_work=>$item->{requested_work},instance=>$item->{instance},action=>$new->{action},
        candidate=>$new->{candidate},evidence=>$evidence->{id}};
}

# Link only an initial delivery that was verified and subsequently drifted.
# Each Work and every other selection must still stand on its own.
sub reconcile {
    my ($report,$instances,$load) = @_;
    my @items = @{$report->{workflows}};
    my @bases = grep { !defined($_->{requested_work}) && ($_->{gap_code}//'') eq 'repository_inputs'
        && $_->{repository_review} && $_->{status} eq 'incomplete' } @items;
    return unless @bases;
    my @current = grep { $_->{requested_work} && $_->{status} eq 'verified' && $_->{repository_review} } @items;
    return unless @current;
    my $sources = $load->();
    my $order = $sources->{order};
    @current = sort { ($order->{$b->{checks}[-1]{action}}//0) <=> ($order->{$a->{checks}[-1]{action}}//0) } @current;
    for my $base (@bases) {
        for my $item (@current) {
            my $link = covers($base,$item,$instances,$sources) or next;
            $base->{covered_by} = $link;
            last;
        }
    }
}

1;
