package ProjectDeliveries;
use strict;
use warnings;
use JSON::PP;
use Authorization ();
use DeliveryEvidence ();
use ProjectCorrections ();
use StateDB ();
use TelosInterview ();
use TelosObligations ();
use TelosAuthority ();
use TelosWork ();
use TelosContracts ();

sub same_work {
    my ($child,$source) = @_;
    return !grep { ($child->{refs}{$_}//'') ne ($source->{refs}{$_}//'') } qw(requested_work work_request);
}

sub repository_review {
    my ($check) = @_;
    return unless $check && $check->{kind} eq 'git_repositories'
        && ($check->{status} eq 'verified' || ($check->{observations} && $check->{repository_scope}));
    require RepositoryEvidence;
    return RepositoryEvidence::review($check);
}

# Project the committed handoff, never the current catalog. A workflow may
# finish successfully for its own purposes without delivering anything.
sub member {
    my ($child,$target,$checks,$publication,$historical) = @_;
    my $item = {%$target,instance=>$child->{id},state=>$child->{state},checks=>$checks,
        Authorization::fields($child),status=>'incomplete'};
    my $last = $checks->[-1];
    unless ($historical) {
        my $review = repository_review($last);
        $item->{repository_review} = $review if $review;
    }
    if (!$last) {
        $item->{gap} = 'No delivery evidence recorded.';
    } elsif ($last->{status} ne 'verified') {
        $item->{gap} = $last->{gap};
    } elsif (!$child->{terminal} || ($child->{outcome}//'') ne 'succeeded') {
        $item->{gap} = 'The execution workflow has not completed successfully.';
    } elsif ($last->{sequence} != $child->{sequence} && !($publication
        && $publication->{sequence} == $child->{sequence}
        && $publication->{candidate} eq $last->{candidate}
        && $publication->{verification} eq $last->{verification}
        && grep { $_ eq $last->{action} } @{$publication->{basis}})) {
        $item->{gap} = 'The final transition has no matching delivery verification.';
    } elsif ($item->{repository_review} && $item->{repository_review}{applicability} eq 'recheck') {
        $item->{gap_code} = 'repository_inputs';
        $item->{gap} = 'The verified repository inputs changed or are unavailable.';
    } elsif (!$historical && $last->{test_run} && !DeliveryEvidence::report_available($last->{test_run},$last->{candidate})) {
        $item->{gap} = 'The implementation test report is missing or corrupt.';
    } elsif (!$historical && !$item->{repository_review} && !DeliveryEvidence::available($last->{kind},$last->{candidate})) {
        $item->{gap} = 'The verified output is no longer available.';
    } else {
        $item->{status} = 'verified';
        $item->{deliverable} = {kind=>$last->{kind},ref=>$last->{candidate}};
        $item->{deliverable}{target} = $publication->{ref} if $publication && $publication->{sequence} == $child->{sequence};
    }
    return $item;
}

# An explicit acceptance policy may cite the final checks for one Work
# revision. Other deliveries on the same publication cannot substitute.
sub work_checks {
    my ($db,$project,$spec,$ref,$request) = @_;
    my ($report) = reports($db,$project,$spec);
    my @items = grep { ($_->{requested_work}//'') eq $ref } @{$report->{workflows}//[]};
    die "No selected delivery for this Work revision\n" unless @items;
    my @checks;
    for my $item (@items) {
        my $last = $item->{checks}[-1];
        die "Work delivery requires a verified result from every selection\n"
            unless $item->{status} eq 'verified' && $last && ($last->{requested_work}//'') eq $ref
                && $last->{spec} eq $spec && $last->{action};
        my $verification = eval { JSON::PP->new->decode($last->{verification}//'') };
        die "Verification does not cover this Work revision and request\n"
            unless DeliveryEvidence::matches_work($verification,$ref,$request);
        push @checks,ProjectCorrections::note($item);
    }
    return @checks;
}

sub reports {
    my ($db,$project,$spec,$index,$include,$previews) = @_;
    my (%by_spec,%approval_spec);
    my @reports;
    my $after = 0;
    while (my @events = TelosObligations::publication_events($after,undef,100)) {
        for my $event (@events) {
            $after = $event->{sequence};
            next unless defined $event->{approval} && !defined $event->{admission};
            # Keep the first use even across pages and exact-revision filters.
            # An inherited approval says nothing about the new delivery.
            my $root = $event->{subject} =~ s/:[0-9]+\z//r;
            my $origin = $approval_spec{$root}{$event->{approval}} //= $event->{subject};
            next if defined($spec) && $event->{subject} ne $spec;
            next if $include && !$include->($event->{subject});
            my $report = {spec=>$event->{subject},approval=>$event->{approval},publication=>$event->{publication},
                publisher=>$event->{instance},status=>'incomplete',workflows=>[],gap=>'No selected execution recorded.'};
            $report->{approval_spec} = $origin if $origin ne $report->{spec};
            push @reports,$report;
            $by_spec{$event->{subject}} = $report;
        }
    }
    return @reports unless @reports && -f $db;
    my $actions = StateDB::query($db,"SELECT instance,id,sequence+1 AS sequence,
        json_extract(data,'\$.visit') AS visit,
        CASE WHEN json_extract(data,'\$.result.refs.delivery')=json_extract(data,'\$.transition.refs.delivery')
             THEN json_extract(data,'\$.delivery_receipt') END AS receipt,
        json_extract(data,'\$.publication') AS publication,
        json_extract(data,'\$.transition.refs.successors') AS successors,
        json_extract(data,'\$.workflow_select.continuation.instance') AS replaces,
        json_extract(data,'\$.transition.refs.selection') AS choice
        FROM actions WHERE project=$project AND state='applied'
        AND (json_type(data,'\$.delivery_receipt')='object' OR json_type(data,'\$.publication')='object'
            OR json_type(data,'\$.workflow_select.handoff')='object') ORDER BY sequence,id",1);
    my (%checks,%publication);
    my $json = JSON::PP->new;
    for my $a (@$actions) {
        if ($a->{receipt}) {
            my $r = $json->decode($a->{receipt});
            push @{$checks{$a->{instance}}},{%$r,visit=>$a->{visit},action=>$a->{id},sequence=>$a->{sequence}};
        }
        if ($a->{publication}) {
            $publication{$a->{instance}} = {%{$json->decode($a->{publication})},sequence=>$a->{sequence}};
        }
    }
    my %instances = map { $_->{id}=>$_ } TelosInterview::rows('workflow','instance','list');
    %$index = %instances if $index;
    my (%replacements,%assigned);
    my %pending;
    # A previous successful delivery does not cover a new correction that
    # Setup has yet to assign. Only workflow-derived requests participate.
    for my $request (@{TelosObligations::read_rows("SELECT w.ref,
          'telos:spec:'||w.spec_id||':'||w.spec_revision AS spec
          FROM work_requests q JOIN telos_work w ON w.id=q.work_id
          WHERE w.project=" . TelosObligations::project() . " AND w.revision=1 AND w.spec_revision IS NOT NULL AND w.state='open' ORDER BY w.id")}) {
        push @{$pending{$request->{spec}}},$request->{ref};
    }
    for my $a (@$actions) {
        next unless $a->{successors} && $a->{choice};
        my $source = $instances{$a->{instance}} or next;
        my $report = $by_spec{$source->{refs}{spec}//''} or next;
        next if grep { ($source->{refs}{$_}//'') ne $report->{$_} } qw(approval publication publisher);
        my $targets = $json->decode($a->{choice})->{workflows};
        my $children = $json->decode($a->{successors});
        for my $i (0..$#$targets) {
            my $child = $instances{$children->[$i]{instance}};
            my $target = $targets->[$i];
            die "Inconsistent selection receipt\n" unless $child && $child->{predecessor}
                && $child->{predecessor}{instance} eq $source->{id}
                && $child->{predecessor}{selection} eq $target->{selection}
                && $child->{definition} eq $target->{definition};
            my @evidence = grep { $_->{spec} eq $report->{spec} && $_->{approval} eq $report->{approval} }
                @{$checks{$child->{id}} // []};
            # Idle observation only needs the historical result. Rechecking
            # every older artifact on every idle tick could be expensive.
            my $item = member($child,$target,\@evidence,$publication{$child->{id}},defined $index);
            $item->{source} = $source->{id};
            if (defined $source->{refs}{requested_work}) {
                $item->{requested_work} = $source->{refs}{requested_work};
                $assigned{$item->{requested_work}} = 1;
                unless (same_work($child,$source)) {
                    $item->{status} = 'incomplete';
                    $item->{gap} = 'Selected workflow lost its Work binding.';
                    delete $item->{deliverable};
                }
            }
            if (defined $a->{replaces}) {
                die "Duplicate continuation\n" if $replacements{$a->{replaces}};
                $replacements{$a->{replaces}} = $item;
            } else {
                push @{$report->{workflows}},$item;
            }
        }
    }
    my $corrections;
    for my $report (@reports) {
        my @waiting = grep { !$assigned{$_} } @{$pending{$report->{spec}} // []};
        $report->{pending_work} = \@waiting if @waiting;
        next unless @{$report->{workflows}} || @waiting;
        # A continuation discharges exactly one selected obligation. Keep
        # the previous evidence, including gaps, behind its replacement.
        for my $item (@{$report->{workflows}}) {
            my $next = $replacements{$item->{instance}} or next;
            die "Continuation changed Run\n" unless $next->{authorization_id}
                && $next->{authorization_id} eq $item->{authorization_id};
            if (($next->{requested_work}//'') ne ($item->{requested_work}//'')) {
                $item->{gap} = 'Continuation changed the Work request.';
                next;
            }
            $item = {%$next,previous=>$item};
        }
        unless (defined $index) {
            my $load = sub { $corrections //= ProjectCorrections::sources($db,$project) };
            ProjectCorrections::reconcile($report,\%instances,$load);
            require ProjectResolutions;
            ProjectResolutions::review($db,$project,$report,\%instances,$load,$previews);
        }
        if (@waiting) {
            $report->{gap} = 'A Work request is awaiting workflow selection.';
        } elsif (grep { $_->{status} ne 'verified' && !$_->{covered_by} } @{$report->{workflows}}) {
            $report->{gap} = 'One or more selected workflows lack a verified deliverable.';
        } else {
            delete $report->{gap};
            $report->{status} = 'verified';
        }
    }
    return @reports;
}

# Only a settled selection with a measured Run can fund an observation.
# A wait, an external effect, or a previous continuation is never a reason
# to replay execution. Read the original inputs, not today's Spec head.
sub stalled {
    my ($db,$project) = @_;
    my %instances;
    my @reports = reports($db,$project,undef,\%instances);
    return unless @reports;
    my %excluded = map { $_->{instance}=>1 } @{StateDB::query($db,"
        SELECT instance FROM actions WHERE project=$project AND
          (json_type(data,'\$.effect')='object' OR json_type(data,'\$.publication')='object'
           OR json_type(data,'\$.handoff')='object' OR json_type(data,'\$.workflow_select')='object')
        UNION SELECT json_extract(p.body,'\$.delivery.instance')
          FROM project_snapshots p JOIN quiescence_bindings b USING(project,digest)
          JOIN workflow_subscription_receipts r USING(subscription,sequence)
          WHERE p.project=$project AND r.state='started' AND json_type(p.body,'\$.delivery')='object'",1)};
    my @stalled;
    for my $report (@reports) {
        my @items = @{$report->{workflows}};
        my %groups;
        push @{$groups{$_->{requested_work}//''}},$_ for @items;
        for my $item (@items) {
            my $id = $item->{instance};
            my $work = $item->{requested_work};
            my $group = $groups{$work//''};
            next if $item->{previous} || $excluded{$id} || $item->{status} eq 'verified';
            my $run = $item->{authorization_id} or next;
            # A later request has its own Run. Only the original dispatch
            # inherits the publisher's authorization.
            next unless ($instances{$item->{source}}{authorization_id}//'') eq $run;
            next if grep { !$instances{$_->{instance}}{terminal} } @$group;
            next unless defined($work) ? TelosWork::is_open($work)
                : ($instances{$report->{publisher}}{authorization_id}//'') eq $run;
            my $child = $instances{$id};
            next if ($child->{outcome}//'') =~ /\A(?:cancelled|rejected)\z/;
            my $last = $item->{checks}[-1];
            # Do not restart verified work if an output subsequently disappears.
            if ($last) {
                next unless $last->{status} eq 'unresolved' && $last->{sequence} == $child->{sequence};
            } else {
                next unless ($child->{outcome}//'') =~ /\A(?:blocked|succeeded)\z/;
            }
            my $refs = $child->{refs};
            next if grep { ($refs->{$_}//'') ne $report->{$_} } qw(spec approval publication publisher);
            next if ($item->{requested_work}//'') ne ($refs->{requested_work}//'');
            next unless eval { DeliveryEvidence::publication($refs) };
            my %inputs = map { $_=>$refs->{$_} } qw(spec spec_body approval publisher publication title);
            if (defined $item->{requested_work}) {
                @inputs{qw(requested_work work_request)} = @$refs{qw(requested_work work_request)};
            }
            $inputs{contracts} = $refs->{contracts} // TelosContracts::serialize(TelosContracts::empty());
            $inputs{authority} = $refs->{authority} // TelosAuthority::serialize(TelosAuthority::empty());
            $inputs{technical} = $refs->{technical} // '[]';
            my @siblings = sort map { $_->{selection} } grep { $_->{instance} ne $id } @$group;
            push @stalled,{version=>1,delivery=>$item,inputs=>\%inputs,siblings=>\@siblings};
        }
    }
    return @stalled;
}

1;
