package ProjectDeliveries;
use strict;
use warnings;
use JSON::PP;
use Authorization ();
use DeliveryEvidence ();
use StateDB ();
use TelosInterview ();
use TelosObligations ();

# Project the committed handoff, never the current catalog. A workflow may
# finish successfully for its own purposes without delivering anything.
sub member {
    my ($child,$target,$checks,$publication) = @_;
    my $item = {%$target,instance=>$child->{id},state=>$child->{state},checks=>$checks,
        Authorization::fields($child),status=>'incomplete'};
    my $last = $checks->[-1];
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
    } elsif (!DeliveryEvidence::available($last->{kind},$last->{candidate})) {
        $item->{gap} = 'The verified output is no longer available.';
    } else {
        $item->{status} = 'verified';
        $item->{deliverable} = {kind=>$last->{kind},ref=>$last->{candidate}};
        $item->{deliverable}{target} = $publication->{ref} if $publication && $publication->{sequence} == $child->{sequence};
    }
    return $item;
}

sub reports {
    my ($db,$project,$spec) = @_;
    my %by_spec;
    my @reports;
    my $after = 0;
    while (my @events = TelosObligations::publication_events($after,undef,100)) {
        for my $event (@events) {
            $after = $event->{sequence};
            next unless defined $event->{approval} && !defined $event->{admission};
            next if defined($spec) && $event->{subject} ne $spec;
            my $report = {spec=>$event->{subject},approval=>$event->{approval},publication=>$event->{publication},
                publisher=>$event->{instance},status=>'incomplete',workflows=>[],gap=>'No selected execution recorded.'};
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
            my $item = member($child,$target,\@evidence,$publication{$child->{id}});
            $item->{source} = $source->{id};
            push @{$report->{workflows}},$item;
        }
    }
    for my $report (@reports) {
        next unless @{$report->{workflows}};
        if (grep { $_->{status} ne 'verified' } @{$report->{workflows}}) {
            $report->{gap} = 'One or more selected workflows lack a verified deliverable.';
        } else {
            delete $report->{gap};
            $report->{status} = 'verified';
        }
    }
    return @reports;
}

1;
