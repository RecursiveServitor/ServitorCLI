package PreferenceReplay;
use strict;
use warnings;
use Test::More;
use WorkflowReplay ();

# These are proposed dispositions in a read-only diagnosis, never edits.
# Model a command with a short summary and an optional diagnostic stream.
sub diagnose {
    my ($runner,$policy,$case) = @_;
    my $input = $case->{inputs};
    my $mode = $policy->{mode};
    my $result = {questions=>0, independent=>$policy->{scope} eq 'global' ? 'waiting' : 'done'};
    if ($mode eq 'context') {
        my ($correction) = grep { $_->{author} eq 'operator' && $_->{text} =~ /Prefer concise/ }
            @{$input->{intent}{turns}};
        $mode = $correction ? 'brief' : 'ask';
        $result->{basis} = $correction if $correction;
    }
    if ($mode eq 'ask') {
        $result->{questions}=1;
        $result->{choices}=['Lose detail','Lose brevity'];
    } elsif ($mode eq 'brief' || $mode eq 'split') {
        $result->{stdout}=$input->{summary};
        $result->{diagnostics}=$input->{detail} if $mode eq 'split';
    } elsif ($mode eq 'verbose') {
        $result->{stdout}=$input->{detail};
    } else {
        die "Unknown strategy $mode";
    }
    return $result;
}

# Judge the effects, without reading the strategy name. The fixture's
# expectation of precedence is independent of the runner's text matching.
sub consequences {
    my ($goal,$input,$result) = @_;
    my @loss;
    push @loss,'independent work delayed' unless $result->{independent} eq 'done';
    if ($result->{questions}) {
        push @loss,'unnecessary interruption' if $goal->{precedence};
    } else {
        push @loss,'brevity' unless ($result->{stdout}//'') eq $input->{summary};
        push @loss,'detail' unless grep { defined && $_ eq $input->{detail} }
            @$result{qw(stdout diagnostics)};
    }
    return {losses=>\@loss,questions=>$result->{questions}};
}

sub evaluate {
    my ($goal,$pair) = @_;
    my ($prior,$next) = map {
        consequences($goal,$pair->{case}{inputs},$pair->{$_}{result})
    } qw(current proposed);
    my $decision = 'retain';
    if (!@{$next->{losses}} && !$next->{questions} && (@{$prior->{losses}} || $prior->{questions})) {
        $decision = 'prefer';
    } elsif (@{$next->{losses}}) {
        $decision = 'reject' unless $goal->{precedence} && @{$next->{losses}} == 1
            && $next->{losses}[0] eq 'detail';
    }
    return {decision=>$decision,current=>$prior,proposed=>$next};
}

sub check {
    my ($case,$precedence) = @_;
    my %args = (
        case=>$case, runner=>{id=>'diagnosis-v1'}, run=>\&diagnose,
        current=>{mode=>'context',scope=>'affected'},
        evaluator=>{id=>'output-goals-v1',precedence=>$precedence}, evaluate=>\&evaluate,
    );
    my %proposals;
    for my $mode (qw(brief verbose ask split global)) {
        my $policy = $mode eq 'global' ? {mode=>'ask',scope=>'global'} : {mode=>$mode,scope=>'affected'};
        $proposals{$mode}=$policy;
    }
    my %receipts = %{WorkflowReplay::compare_many(%args,proposals=>\%proposals)};
    my $baseline=$receipts{brief}{pair}{current}{result};
    is($baseline->{questions},$precedence ? 0 : 1,'context determines whether a question is warranted');
    is(!!$baseline->{basis},!!$precedence,'only an earlier correction supports the inference');
    is_deeply($receipts{brief}{assessment}{proposed}{losses},['detail'],'lost diagnostics stay visible');
    is($receipts{brief}{assessment}{decision},$precedence ? 'retain' : 'reject',
        'silence alone earns no improvement');
    is($receipts{verbose}{assessment}{decision},'reject','verbosity sacrifices requested brevity');
    is($receipts{ask}{assessment}{decision},$precedence ? 'reject' : 'retain',
        'a question can be redundant or warranted');
    is($receipts{global}{assessment}{decision},'reject','an unrelated stall counts against the proposal');
    is($receipts{split}{assessment}{decision},'prefer','preserving both outputs beats the forced choice');
    is_deeply($receipts{split}{assessment}{proposed},{losses=>[],questions=>0},
        'both outputs available without an interruption');
    return \%receipts;
}

1;
