package WorkflowReplay;
use strict;
use warnings;
use JSON::PP ();
use Digest::SHA qw(sha256_hex);

my $json = JSON::PP->new->canonical->utf8;

# Trusted adapters own execution and resource isolation. Copy JSON at every
# handoff so one run cannot change the other run's inputs or the record.
sub snapshot {
    my ($name,$value) = @_;
    die "Expected $name object\n" unless ref($value) eq 'HASH' && keys %$value;
    return $json->decode($json->encode($value));
}

sub digest { sha256_hex($json->encode($_[0])) }

sub compare {
    my (%args) = @_;
    my $case = snapshot('case',$args{case});
    for my $field (qw(inputs grants)) {
        die "Expected case $field object\n" unless ref($case->{$field}) eq 'HASH';
    }
    my $pair = {
        version=>1, case=>$case, case_digest=>digest($case),
        runner=>snapshot('runner',$args{runner}),
    };
    for my $side (qw(current proposed)) {
        my $policy = snapshot($side,$args{$side});
        $pair->{$side} = {policy=>$policy, policy_digest=>digest($policy)};
    }
    my $evaluator = snapshot('evaluator',$args{evaluator});
    for my $side (qw(current proposed)) {
        my $run = $pair->{$side};
        my $result = $args{run}->(snapshot('runner',$pair->{runner}),
            snapshot('policy',$run->{policy}),snapshot('case',$case));
        $run->{result} = snapshot('run result',$result);
    }
    my $assessment = $args{evaluate}->(snapshot('evaluator',$evaluator),snapshot('pair',$pair));
    return {pair=>$pair, pair_digest=>digest($pair), evaluator=>$evaluator,
        assessment=>snapshot('assessment',$assessment)};
}

1;
