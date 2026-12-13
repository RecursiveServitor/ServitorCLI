package ObligationEvidence;
use strict;
use warnings;
use JSON::PP ();

# JSON::PP decodes numbers and strings as Perl scalars. Check the JSON
# type before string comparisons can coerce a numeric value into a label.
my $json = JSON::PP->new->allow_nonref;
sub string_value {
    return defined($_[0]) && !ref($_[0]) && $json->encode($_[0]) =~ /\A"/;
}

# The report is a string ref. Legacy prose and malformed reports provide no
# criterion-level evidence. Reject the whole report on invalid observations
# so a malformed counterexample cannot silently disappear.
sub observations {
    my ($raw,$assigned) = @_;
    my $report = eval { JSON::PP->new->decode($raw) };
    return {} unless ref($report) eq 'HASH' && $json->encode($report->{version}) eq '1'
        && ref($report->{observations}) eq 'ARRAY';
    my %by_id;
    my $index = 0;
    for my $item (@{$report->{observations}}) {
        return {} unless ref($item) eq 'HASH' && ref($item->{obligations}) eq 'ARRAY'
            && @{$item->{obligations}} && ($item->{outcome}//'') =~ /\A(?:pass|fail|inconclusive)\z/
            && string_value($item->{detail}) && $item->{detail} =~ /\S/ && index($item->{detail},"\0") < 0;
        my %seen;
        for my $id (@{$item->{obligations}}) {
            return {} unless string_value($id) && $assigned->{$id} && !$seen{$id}++;
            push @{$by_id{$id}}, {index=>$index,outcome=>$item->{outcome},detail=>$item->{detail}};
        }
        ++$index;
    }
    return \%by_id;
}

# Read the exact successful path, never a flattened set of refs that can
# contain reports from earlier attempts or assertions from a later stage.
sub assessments {
    my ($history,$source,$assigned) = @_;
    my @edges = reverse @$history;
    my $publication = shift @edges;
    return {} unless $publication && $publication->{source} eq 'integrating'
        && $publication->{destination} eq 'done'
        && ($publication->{refs}{integrated_commit}//'') eq $source;
    shift @edges while @edges && $edges[0]{source} eq 'integrating'
        && $edges[0]{destination} eq 'integrating' && ($edges[0]{refs}{candidate}//'') eq $source;
    my ($review,$test) = @edges;
    return {} unless $review && $test && $review->{source} eq 'reviewing'
        && $review->{destination} eq 'integrating' && $review->{refs}{verdict}
        && $test->{source} eq 'testing' && $test->{destination} eq 'reviewing'
        && defined($test->{refs}{report}) && ($publication->{refs}{verification}//'') eq $test->{refs}{report};
    for my $edge ($test,$review,$publication) {
        return {} unless ($edge->{refs}{candidate}//'') eq $source && defined($edge->{operation_id}) && length($edge->{operation_id});
    }
    my $observed = observations($test->{refs}{report},$assigned);
    my %result;
    for my $id (keys %$observed) {
        my $items = $observed->{$id};
        my %seen = map { $_->{outcome}=>1 } @$items;
        my $status = $seen{fail} ? 'unsatisfied' : $seen{inconclusive} ? 'unknown' : 'satisfied';
        $result{$id} = {status=>$status,evidence=>{
            policy=>'combined-verification-v1',candidate=>$source,
            instance=>$publication->{instance},sequence=>$publication->{sequence},
            test=>$test->{operation_id},review=>$review->{operation_id},
            publication=>$publication->{operation_id},observations=>$items,
        }};
    }
    return \%result;
}

1;
