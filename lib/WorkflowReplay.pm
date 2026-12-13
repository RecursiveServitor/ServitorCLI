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
    my $proposed = delete $args{proposed};
    return compare_many(%args,proposals=>{single=>$proposed})->{single};
}

sub compare_many {
    my (%args) = @_;
    my $evaluator = snapshot('evaluator',delete $args{evaluator});
    my $evaluate = delete $args{evaluate};
    return assess_many(capture=>capture_many(%args),evaluator=>$evaluator,evaluate=>$evaluate);
}

# Freeze all alternatives before invoking the runner. A provider can give
# different answers on successive calls. Each pair gets the same observed
# baseline, and its own copy of the receipt. Labels stay outside evaluation.
sub capture_many {
    my (%args) = @_;
    my $case = snapshot('case',$args{case});
    for my $field (qw(inputs grants)) {
        die "Expected case $field object\n" unless ref($case->{$field}) eq 'HASH';
    }
    my $runner = snapshot('runner',$args{runner});
    my $current = snapshot('current',$args{current});
    my $proposals = snapshot('proposals',$args{proposals});
    my @names = sort keys %$proposals;
    for my $name (@names) {
        die "Expected proposed policy object\n"
            unless ref($proposals->{$name}) eq 'HASH' && keys %{$proposals->{$name}};
    }
    my $execute = sub {
        my ($policy) = @_;
        my $result = $args{run}->(snapshot('runner',$runner),
            snapshot('policy',$policy),snapshot('case',$case));
        return {policy=>$policy,policy_digest=>digest($policy),result=>snapshot('run result',$result)};
    };
    my $base = {version=>1,case=>$case,case_digest=>digest($case),
        runner=>$runner,current=>$execute->($current)};
    my %alternatives;
    for my $name (@names) {
        $alternatives{$name} = $execute->($proposals->{$name});
    }
    my $runs = {base=>$base,alternatives=>\%alternatives};
    return {runs=>$runs,digest=>digest($runs)};
}

# Later observations belong to assessment. Never invoke a runner here.
# The digest detects accidental changes, not forgery by an untrusted caller.
sub assess_many {
    my (%args) = @_;
    my $capture = snapshot('capture',$args{capture});
    my $runs = $capture->{runs};
    die "Replay capture changed\n" unless ref($runs) eq 'HASH'
        && digest($runs) eq ($capture->{digest}//'');
    my $evaluator = snapshot('evaluator',$args{evaluator});
    my $alternatives = snapshot('alternatives',$runs->{alternatives});
    my %receipts;
    for my $name (sort keys %$alternatives) {
        my $pair = snapshot('baseline',$runs->{base});
        $pair->{proposed} = $alternatives->{$name};
        my $assessment = $args{evaluate}->(snapshot('evaluator',$evaluator),snapshot('pair',$pair));
        $receipts{$name} = {pair=>$pair,pair_digest=>digest($pair),
            evaluator=>snapshot('evaluator',$evaluator),assessment=>snapshot('assessment',$assessment)};
    }
    return \%receipts;
}

1;
