package ProjectReconciliation;
use strict;
use warnings;
use JSON::PP;
use DeliveryEvidence ();
use ProjectDeliveries ();
use TelosAuthority ();
use TelosContracts ();
use TelosObligations ();
use TelosWork ();

my $json = JSON::PP->new->canonical;

# Compare the Project prose separately from the generated operator view.
# An unassigned technical choice can constrain any part of the Project.
sub snapshot {
    my ($row) = @_;
    my $graph = defined $row->{contracts} ? $json->decode($row->{contracts}) : TelosContracts::empty();
    my $authority = defined $row->{authority} ? $json->decode($row->{authority}) : TelosAuthority::empty();
    my $body = TelosContracts::project_prose($row->{body},$graph,$authority) // $row->{body};
    my %index = map { $_->{id}=>$_ } @{$graph->{entities}};
    my %cited = map { $_=>1 } map { @{$_->{technical}} } values %index;
    my @global = grep { !$cited{$_->{id}} } @{$authority->{technical}};
    return {graph=>$graph,index=>\%index,body=>$row->{body},technical=>$authority->{technical},
        project=>$json->encode({prose=>$body,decision=>$authority->{decisions},technical=>\@global})};
}

# Distinguish a changed requirement from a new explanation of the same
# requirement. Both still need workflow review. Keep prose out of receipts.
sub project_changes {
    my ($prior,$target) = @_;
    return [] if $prior->{project} eq $target->{project};
    my ($old,$new) = map { $json->decode($_->{project}) } ($prior,$target);
    my @changes;
    push @changes,{kind=>'prose',change=>'changed'} if $old->{prose} ne $new->{prose};
    push @changes,record_changes($_,$old->{$_},$new->{$_}) for qw(decision technical);
    return \@changes;
}

# Record lists are keyed by stable IDs. Contract references are already
# sorted at publication, while Project decisions can change order.
sub record_changes {
    my ($kind,$old,$new) = @_;
    my @changes;
    my %before = map { $_->{id}=>$_ } @{$old};
    my %after = map { $_->{id}=>$_ } @{$new};
    my %ids = (%before,%after);
    for my $id (sort keys %ids) {
        my ($a,$b) = ($before{$id},$after{$id});
        if (!$a || !$b) {
            push @changes,{kind=>$kind,id=>$id,change=>$a ? 'removed' : 'added'};
            next;
        }
        my @fields = grep { $a->{$_} ne $b->{$_} } sort keys %$a;
        push @changes,{kind=>$kind,id=>$id,change=>'changed',fields=>\@fields} if @fields;
    }
    my @from = map { $_->{id} } grep { $after{$_->{id}} } @{$old};
    my @to = map { $_->{id} } grep { $before{$_->{id}} } @{$new};
    push @changes,{kind=>$kind,change=>'reordered'} if join(' ',@from) ne join(' ',@to);
    return @changes;
}

# Describe only the direct edits that advanced this contract's revision.
# Resolve each choice against its own publication, even for an unchanged ID.
sub contract_changes {
    my ($old,$new,$before,$after) = @_;
    my @changes;
    push @changes,{kind=>'operator',change=>'changed'} if $old->{operator} ne $new->{operator};
    push @changes,record_changes('dependency',
        [map { +{id=>$_} } @{$old->{depends_on}}], [map { +{id=>$_} } @{$new->{depends_on}}]);
    push @changes,record_changes('technical',
        [map { $before->{$_} } @{$old->{technical}}], [map { $after->{$_} } @{$new->{technical}}]);
    return \@changes;
}

# Walk reverse product links on both sides, including removed links.
# Cycles are valid. A dependent's own revision does not have to change.
sub affected {
    my ($prior,$target,$global) = @_;
    my ($old,$new) = map { $_->{index} } ($prior,$target);
    my ($before,$after) = map { TelosContracts::choices($_) } ($prior,$target);
    my (%incoming,%change);
    for my $side ($old,$new) {
        for my $entry (values %$side) {
            push @{$incoming{$_}},$entry->{id} for @{$entry->{depends_on}};
        }
    }
    for my $id (keys %$old,keys %$new) {
        if (!$old->{$id}) { $change{$id} = 'added' }
        elsif (!$new->{$id}) { $change{$id} = 'retired' }
        elsif ($old->{$id}{revision} != $new->{$id}{revision}) { $change{$id} = 'changed' }
    }
    my @queue = keys %change;
    while (@queue) {
        my $id = pop @queue;
        for my $dependent (@{$incoming{$id} // []}) {
            next if $change{$dependent};
            $change{$dependent} = 'dependency';
            push @queue,$dependent;
        }
    }
    if ($global) {
        $change{$_} //= 'project' for keys %$new;
    }
    return [map { my $id = $_;
        +{id=>$id,kind=>($new->{$id}//$old->{$id})->{kind},reason=>$change{$id},
            ($change{$id} eq 'changed' ? (changes=>contract_changes($old->{$id},$new->{$id},$before,$after)) : ()),
            from=>$old->{$id} ? $old->{$id}{revision} : undef,
            to=>$new->{$id} ? $new->{$id}{revision} : undef}
    } sort keys %change];
}

sub changed_pins {
    my ($request,$target) = @_;
    my %pins = map { $_->{id}=>$_->{revision} } @{$request->{pins}};
    my @remaining = grep { $target->{index}{$_} } @{$request->{entities}};
    my $scope = TelosWork::scope($target->{graph},\@remaining);
    my %next = map { $_->{id}=>$_->{revision} } @$scope;
    my %ids = (%pins,%next);
    return grep { ($pins{$_}//0) != ($next{$_}//0) } sort keys %ids;
}

# Compare to the actual origin, even across intervening amendments. An
# amended Work revision has no right to inherit the first request's pins.
sub assess_work {
    my ($row,$source,$target) = @_;
    my $request = defined $row->{record} ? $json->decode($row->{record}) : undef;
    my @reasons;
    push @reasons,'project' if $source->{project} ne $target->{project};
    push @reasons,'superseded' if $row->{state} eq 'superseded' || $row->{revision} != $row->{current_revision};
    my @changes;
    if (!$request || !@{$request->{entities} // []}) {
        push @reasons,'unscoped';
    } else {
        push @reasons,'quote' if defined $request->{quote} && index($target->{body},$request->{quote}) < 0;
        @changes = changed_pins($request,$target);
        push @reasons,'contracts' if @changes;
    }
    return {work=>$row->{ref},spec=>$row->{spec},state=>$row->{state},
        applicability=>@reasons ? 'recheck' : 'unchanged',reasons=>\@reasons,
        changed_pins=>\@changes,entities=>$request ? $request->{entities} : [],
        evidence=>$json->decode($row->{evidence})};
}

sub prior_work {
    my ($project,$key,$rev) = @_;
    my $scope = TelosWork::scope_expression('w.id','w.revision');
    return TelosObligations::read_rows("SELECT w.ref,w.state,w.revision,w.current_revision,$scope AS record,
        'telos:spec:'||w.spec_id||':'||w.spec_revision AS spec,
        (SELECT json_group_array(json_object('execution',x.id,'id',e.id,'kind',e.kind,'ref',e.ref))
            FROM executions x JOIN evidence e ON e.execution=x.seq
            WHERE x.project=w.project AND x.work_id=w.id AND x.work_revision=w.revision) AS evidence
        FROM telos_work w
        WHERE w.project=$project AND w.spec_id=$key AND w.spec_revision<$rev
        ORDER BY w.spec_revision,w.id,w.revision");
}

# Keep the original receipt status separate from applicability. Even an
# unchanged result is a candidate for reuse, never a new verification.
sub deliveries {
    my ($db,$project,$sources,$work,$target) = @_;
    my (%instances,@items);
    for my $report (ProjectDeliveries::reports($db,$project,undef,\%instances,sub { $sources->{$_[0]} })) {
        my $spec = $report->{spec};
        for my $item (@{$report->{workflows}}) {
            my $last = $item->{checks}[-1];
            my $ref = $item->{requested_work};
            my $basis = $work->{$ref//''};
            my $technical = $instances{$item->{instance}}{refs}{technical};
            my $review = ProjectDeliveries::repository_review($last);
            my $partial = $last && $last->{observations} && $last->{status} ne 'verified'
                && ProjectDeliveries::same_work($instances{$item->{instance}},$instances{$item->{source}});
            my $reason;
            if (defined $ref && (!$basis || $basis->{spec} ne $spec)) { $reason = 'unscoped' }
            elsif ($basis && grep { $_ ne 'contracts' } @{$basis->{reasons}}) { $reason = 'work' }
            elsif ((!$partial && $item->{status} ne 'verified') || ($last->{requested_work}//'') ne ($ref//'')) { $reason = 'unverified' }
            elsif (!$review && !DeliveryEvidence::available($last->{kind},$last->{candidate})) { $reason = 'unavailable' }
            elsif (($technical//'') ne $json->encode($sources->{$spec}{technical})) { $reason = 'technical_override' }
            elsif ($target && $sources->{$spec}{project} ne $target->{project}) { $reason = 'project' }
            my @coverage;
            for my $link (@{$last ? ($last->{coverage}//[]) : []}) {
                my @changes = changed_pins($link,$target);
                my $gap = $reason // (!@{$link->{entities}} ? 'unscoped' : @changes ? 'contracts' : undef);
                my $finding = ($last->{observations} // [])->[$link->{index}];
                $gap //= 'unverified' if $partial && (!$finding || $finding->{outcome} ne 'pass');
                $gap //= 'repositories' if $review &&
                    ($review->{observations}[$link->{index}]{applicability}//'') ne 'unchanged';
                push @coverage,{%$link,changed_pins=>\@changes,
                    ($finding ? (outcome=>$finding->{outcome}) : ()),
                    ($gap ? (applicability=>'recheck',reason=>$gap) : (applicability=>'unchanged'))};
            }
            # A changed contract can leave an independent observation intact.
            # The full Work still needs review even if no link mentions it.
            $reason //= 'unverified' if $partial;
            $reason //= 'work' if $basis && $basis->{applicability} ne 'unchanged';
            $reason //= 'repositories' if $review && $review->{applicability} eq 'recheck';
            $reason //= 'unscoped' unless $basis || @coverage;
            $reason //= 'coverage' if grep { $_->{applicability} eq 'recheck' } @coverage;
            push @items,{spec=>$spec,instance=>$item->{instance},historical_status=>$item->{status},
                (@coverage ? (coverage=>\@coverage) : ()),
                ($review ? (repository_review=>$review,snapshot=>$last->{snapshot}) : ()),
                ($last && $last->{reused} ? (reused=>$last->{reused}) : ()),
                (defined $ref ? (work=>$ref) : ()),
                ($last ? (action=>$last->{action},candidate=>$last->{candidate},obligations=>$last->{obligations}) : ()),
                ($reason ? (applicability=>'recheck',reason=>$reason) : (applicability=>'unchanged'))};
        }
    }
    return \@items;
}

sub report {
    my ($db,$project,$id,$rev) = @_;
    die "Invalid target revision\n" unless defined $rev && $rev =~ /\A[1-9][0-9]{0,17}\z/;
    my $key = TelosObligations::quote($id);
    my $rows = TelosObligations::read_rows("SELECT r.revision,r.body,c.record AS contracts,a.record AS authority
        FROM spec_revisions r JOIN specs s ON s.id=r.spec_id
        LEFT JOIN spec_contracts c USING(spec_id,revision)
        LEFT JOIN spec_authority a USING(spec_id,revision)
        WHERE s.project=$project AND r.spec_id=$key AND r.revision<=$rev ORDER BY r.revision");
    die "Unknown target revision\n" unless @$rows && $rows->[-1]{revision} == $rev;
    my $result = {version=>1,spec=>"telos:spec:$id:$rev",work=>[],deliveries=>[],affected=>[]};
    return $result if $rev == 1;
    my $target = snapshot(pop @$rows);
    my %sources = map { ("telos:spec:$id:$_->{revision}"=>snapshot($_)) } @$rows;
    my $base = $result->{base} = "telos:spec:$id:" . ($rev-1);
    my $prior = $sources{$base} or die "Missing preceding revision\n";
    my $global = $prior->{project} ne $target->{project};
    $result->{project_changed} = $global ? JSON::PP::true : JSON::PP::false;
    $result->{project_changes} = project_changes($prior,$target);
    $result->{affected} = affected($prior,$target,$global);
    my %work;
    for my $row (@{prior_work($project,$key,$rev)}) {
        my $item = assess_work($row,$sources{$row->{spec}},$target);
        push @{$result->{work}},$item;
        $work{$row->{ref}} = $item;
    }
    $result->{deliveries} = deliveries($db,$project,\%sources,\%work,$target);
    return $result;
}

1;
