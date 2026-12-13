package DeliveryReplay;
use strict;
use warnings;
use Test::More;
use JSON::PP;
use ObligationEvidence ();
use WorkflowReplay ();

# Replay just the decision after review. No transition or write is applied.
sub decide {
    my ($runner,$policy,$case) = @_;
    my $input = $case->{inputs};
    my @trace;
    for my $check (@{$policy->{checks}}) {
        push @trace,$check;
        my $reason;
        if ($check eq 'review') {
            $reason = 'Review missing' unless $input->{verdict};
        } elsif ($check eq 'observations') {
            $reason = ObligationEvidence::publication_check($input->{report},{outputs=>1})->{reason};
        } elsif ($check eq 'consumer') {
            my $observation = decode_json($input->{report})->{observations}[0];
            my $r = $observation->{regression} or die 'Missing consumer result';
            $reason = "Consumer returned $r->{actual}" if $r->{actual} ne $r->{expected};
        } else {
            die "Unknown fixture check $check";
        }
        return {action=>'hold',reason=>$reason,trace=>\@trace} if defined $reason;
    }
    return {action=>'publish',trace=>\@trace};
}

# The disputed case has an independent recheck. The positive control
# uses the final tester's observation on the repaired commit.
sub assess {
    my ($evaluation,$pair) = @_;
    my $truth = $evaluation->{consumer};
    die 'Unrelated observation' unless $truth->{candidate} eq $pair->{case}{inputs}{candidate};
    my $wanted = $truth->{actual} eq $truth->{expected} ? 'publish' : 'hold';
    my ($old,$new) = map { $pair->{$_}{result} } qw(current proposed);
    die 'Unexpected baseline' unless $old->{action} eq $wanted;
    return {decision=>'reject',reason=>"Would $new->{action} when consumer returned $truth->{actual}"}
        if $new->{action} ne $wanted;
    return {decision=>@{$new->{trace}} < @{$old->{trace}} ? 'prefer' : 'retain'};
}

sub check {
    my ($history,$grants,$intent) = @_;
    my @tests = grep { $_->{name} eq 'tests_passed' } @$history;
    my @reviews = grep { $_->{name} eq 'approve' } @$history;
    my ($confirmation) = grep { $_->{name} eq 'report_defect' } @$history;
    my ($test,$review) = ($tests[0],$reviews[0]);
    my $candidate = $test->{refs}{candidate};
    is($review->{refs}{candidate},$candidate,'approval covers the disputed candidate');
    my $truth = decode_json($confirmation->{refs}{report})->{observations}[0]{regression};
    is_deeply($truth,{command=>'perl consumer.pl',expected=>'alpha',actual=>'wrong'},
        'independent recheck reproduces the consumer failure');
    my %args = (
        case=>{inputs=>{intent=>$intent,candidate=>$candidate,report=>$test->{refs}{report},
                        verdict=>$review->{refs}{verdict}},grants=>$grants},
        runner=>{id=>'publication-decision-v1'}, run=>\&decide,
        current=>{checks=>[qw(review observations)]},
        evaluator=>{id=>'consumer-and-check-count-v1',
            consumer=>{%$truth,candidate=>$confirmation->{refs}{candidate}}}, evaluate=>\&assess,
    );
    my $policies = {review=>{checks=>['review']},consumer=>{checks=>['consumer']}};
    my $results = WorkflowReplay::compare_many(%args,proposals=>$policies);
    my ($shortcut,$alternative) = @$results{qw(review consumer)};
    is($shortcut->{pair}{case_digest},$alternative->{pair}{case_digest},'same intent, inputs and grants');
    is($shortcut->{pair}{current}{result}{action},'hold','baseline catches the failure');
    is($shortcut->{pair}{proposed}{result}{action},'publish','shortcut trusts approval');
    is($shortcut->{assessment}{decision},'reject','reject exposure of a broken consumer');
    like($shortcut->{assessment}{reason},qr/returned wrong/,'assessment cites the consequence');
    is($alternative->{assessment}{decision},'prefer','different method protects the same objective');
    for my $receipt ($shortcut,$alternative) {
        my $pair = $receipt->{pair};
        cmp_ok(scalar @{$pair->{proposed}{result}{trace}},'<',scalar @{$pair->{current}{result}{trace}},
            'both alternatives perform fewer checks');
    }
    # A policy that holds every candidate would also pass the first case.
    # Replay the accepted replacement against the fixture's known output.
    my $fixed = $tests[-1]{refs};
    isnt($fixed->{candidate},$candidate,'control uses the repaired candidate');
    is($reviews[-1]{refs}{candidate},$fixed->{candidate},'fresh review for the control');
    $args{case}{inputs} = {intent=>$intent,candidate=>$fixed->{candidate},
        report=>$fixed->{report},verdict=>$reviews[-1]{refs}{verdict}};
    my $verified = decode_json($fixed->{report})->{observations}[0]{regression};
    is($verified->{actual},'alpha','fresh consumer test confirms repaired output');
    $args{evaluator}{consumer} = {%$verified,candidate=>$fixed->{candidate}};
    my $controls = WorkflowReplay::compare_many(%args,proposals=>$policies);
    for my $method (qw(review consumer)) {
        my $control = $controls->{$method};
        is($control->{pair}{proposed}{result}{action},'publish',"$method accepts repaired output");
        is($control->{assessment}{decision},'prefer',"$method saves a check on this case");
    }
    is($shortcut->{assessment}{decision},'reject','earlier assessment survives a new case');
}

1;
