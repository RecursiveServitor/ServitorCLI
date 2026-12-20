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

# Positive evidence requires a valid whole report. For publication, a
# malformed sibling must never erase a failure for an assigned criterion.
sub parse {
    my ($raw,$assigned) = @_;
    my $report = eval { JSON::PP->new->decode($raw) };
    return {} unless ref($report) eq 'HASH' && $json->encode($report->{version}) eq '1'
        && ref($report->{observations}) eq 'ARRAY';
    my (%by_id,%failed);
    my $valid = 1;
    my $index = 0;
    for my $item (@{$report->{observations}}) {
        unless (ref($item) eq 'HASH' && ref($item->{obligations}) eq 'ARRAY'
            && @{$item->{obligations}} && ($item->{outcome}//'') =~ /\A(?:pass|fail|inconclusive)\z/) {
            $valid = 0;
            next;
        }
        $valid = 0 unless string_value($item->{detail}) && $item->{detail} =~ /\S/ && index($item->{detail},"\0") < 0;
        my %seen;
        for my $id (@{$item->{obligations}}) {
            unless (string_value($id) && $assigned->{$id} && !$seen{$id}++) {
                $valid = 0;
                next;
            }
            $failed{$id} = 1 if $item->{outcome} eq 'fail';
            push @{$by_id{$id}}, {index=>$index,outcome=>$item->{outcome},detail=>$item->{detail},
                (exists $item->{regression} ? (regression=>$item->{regression}) : ())};
        }
        ++$index;
    }
    return {observations=>$valid ? \%by_id : {},failed=>[sort keys %failed]};
}

sub observations { parse(@_)->{observations} // {} }

# A regression is provider evidence, never a command for the controller.
# Preserve each failing check even when several share one obligation.
sub regression {
    my ($check) = @_;
    return unless ref($check) eq 'HASH';
    for my $field (qw(command expected actual)) {
        return unless string_value($check->{$field}) && index($check->{$field},"\0") < 0;
    }
    return $check->{command} =~ /\S/;
}

sub counterexamples {
    my ($raw,$assigned) = @_;
    my $parsed = parse($raw,$assigned);
    my @checks;
    for my $id (@{$parsed->{failed} // []}) {
        my $items = $parsed->{observations}{$id} or return;
        for my $item (@$items) {
            next unless $item->{outcome} eq 'fail';
            my $r = $item->{regression};
            return unless regression($r) && $r->{actual} ne $r->{expected};
            push @checks,{obligation=>$id,command=>$r->{command},expected=>$r->{expected},actual=>$r->{actual}};
        }
    }
    return @checks ? \@checks : undef;
}

sub regression_objection {
    my ($raw,$assigned,$checks) = @_;
    my $observed = observations($raw,$assigned);
    for my $check (@$checks) {
        my $id = $check->{obligation};
        my $items = $observed->{$id} // [];
        my $passed;
        for my $item (@$items) {
            return "Repair did not resolve $id" unless $item->{outcome} eq 'pass';
            my $r = $item->{regression};
            next unless regression($r) && $r->{command} eq $check->{command}
                && $r->{expected} eq $check->{expected};
            return "Regression still fails for $id" unless $r->{actual} eq $check->{expected};
            $passed = 1;
        }
        return "Missing passing regression for $id" unless $passed;
    }
    return;
}

sub publication_check {
    my ($raw,$assigned,$disputed) = @_;
    return check_parsed(parse($raw,$assigned),$disputed);
}

sub check_parsed {
    my ($parsed,$disputed) = @_;
    my $failed = $parsed->{failed} // [];
    return {reason=>'Combined verification reported failure for '.join(', ',@$failed),failed=>$failed}
        if @$failed;
    my @open;
    for my $id (@{$disputed // []}) {
        my $items = $parsed->{observations}{$id};
        push @open,$id if !$items || grep { $_->{outcome} ne 'pass' } @$items;
    }
    return {reason=>'Combined verification did not resolve '.join(', ',@open)} if @open;
    return {};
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
