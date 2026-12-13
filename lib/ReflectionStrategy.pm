package ReflectionStrategy;
use strict;
use warnings;
use JSON::PP ();
use StateDB ();
use TelosObligations ();
use WorkflowStore ();

sub provider {
    return defined($_[0]) && !ref($_[0]) && $_[0] =~ /\A[a-z0-9]+(?:[-_][a-z0-9]+)*\z/;
}

sub text {
    my ($value) = @_;
    return defined($value) && !ref($value) && JSON::PP->new->allow_nonref->encode($value) =~ /^"/
        && TelosObligations::text($value);
}

sub validate {
    my ($policy) = @_;
    die "Expected boolean repair permission\n" if exists $policy->{repair} && !JSON::PP::is_bool($policy->{repair});
    die "Invalid successor provider\n" if exists $policy->{replan} && !provider($policy->{replan});
    return unless exists $policy->{improve};
    my $trial = $policy->{improve};
    die "Expected a candidate provider and evaluation cases\n"
        unless ref($trial) eq 'HASH' && keys(%$trial)==2 && provider($trial->{candidate})
            && ref($trial->{cases}) eq 'ARRAY' && @{$trial->{cases}};
    die "A trial candidate cannot also be an unconditional successor\n"
        if ($policy->{replan}//'') eq $trial->{candidate};
    my %inputs;
    for my $case (@{$trial->{cases}}) {
        die "Each evaluation case needs a distinct input and expected answer\n"
            unless ref($case) eq 'HASH' && keys(%$case)==2 && text($case->{input})
                && text($case->{expected}) && !$inputs{$case->{input}}++;
    }
}

# The objective must be the controller's recovery fact. Never resolve an
# action, provider or command from model prose. The action owns the budget.
sub target {
    my ($db,$project,$row,$request) = @_;
    my ($kind,$instance,$visit,$provider,$round,$policy) = @{$request->{inputs}{$row->{subject}}{fact}};
    return unless $kind eq 'recoverable' && $visit =~ /\A[0-9]+\z/;
    my ($action) = @{StateDB::query($db,"SELECT * FROM actions WHERE project=$project
        AND instance=".TelosObligations::quote($instance)." AND sequence=$visit AND state='failed'",1)};
    return unless $action;
    my $d = $action->{data} = JSON::PP->new->decode($action->{data});
    my $head = WorkflowStore::visit_heads([$instance])->{$instance};
    return unless $head && $head->{sequence} == $visit && $d->{policy_digest} eq $policy
        && $d->{provider} eq $provider && $d->{scheduled} && $d->{failure}{settled}
        && $d->{recovery_policy}{read_only} && $d->{recovery_policy}{reflect}
        && !$d->{task} && !$d->{work} && !$d->{effect} && !$d->{publication} && !$d->{reserved}
        && !$d->{archive} && !$d->{recovery} && !$d->{source_attempt}
        && ($d->{reflection_round}//0) == $round && $round < 2;
    my $op = $row->{operation};
    return if $op eq 'repair' && ($round || @{$d->{previous_attempts}//[]});
    my $next = $op eq 'improve' ? $request->{grant}{candidate}
             : $op eq 'replan' ? $request->{grant} : undef;
    return if defined $next && ($next eq $provider || grep { ($_->{provider}//'') eq $next } @{$d->{previous_attempts}//[]});
    return ($action,$next);
}

# Two ordinary scheduled visits receive the same test inputs. Neither gets
# the answer key, the other provider's output or the production request.
sub trial {
    my ($original,$trial) = @_;
    my %stages;
    for my $visit (qw(baseline candidate)) {
        $stages{$visit} = {trial_inputs=>1,provider=>$visit eq 'baseline' ? $original : $trial->{candidate},
            recovery=>{read_only=>JSON::PP::true},outcomes=>{evaluated=>'submit'},
            prompt=>'Answer each independent test input from refs.cases in order. Return evaluated with refs.answers containing a JSON array of answer strings. Use only the supplied inputs. Leave files and external systems untouched.'};
    }
    return {version=>1,id=>'reflection-trial',policy=>{states=>\%stages},definition=>{
        initial=>'baseline',states=>[qw(baseline candidate done superseded)],terminal=>[qw(done superseded)],
        transitions=>[map { +{from=>$_,to=>$_ eq 'baseline' ? 'candidate' : 'done',name=>'submit',requires=>['answers']},
            +{from=>$_,to=>'superseded',name=>'withdraw',requires=>[]} } qw(baseline candidate)]}};
}

sub score {
    my ($cases,$raw) = @_;
    my $answers = eval { JSON::PP->new->decode($raw) };
    return unless ref($answers) eq 'ARRAY' && @$answers == @$cases;
    my $correct = 0;
    for my $i (0..$#$cases) {
        my $answer = $answers->[$i];
        return unless defined $answer && !ref($answer) && JSON::PP->new->allow_nonref->encode($answer) =~ /^"/;
        ++$correct if $answer eq $cases->[$i]{expected};
    }
    return $correct;
}

sub verdict {
    my ($db,$project,$row,$request) = @_;
    my $results = StateDB::query($db,"SELECT state,json_extract(data,'\$.result.refs.answers') AS answers
        FROM actions WHERE project=$project AND instance=".TelosObligations::quote($row->{instance}).
        " ORDER BY sequence",1);
    return ('trial failed',0) if grep { $_->{state} =~ /\A(?:failed|superseded|recovery_blocked)\z/ } @$results;
    return unless @$results==2 && !grep { $_->{state} ne 'applied' } @$results;
    my $cases = $request->{grant}{cases};
    my ($before,$after) = map { scalar score($cases,$_->{answers}) } @$results;
    return ('invalid trial answers',0) unless defined $before && defined $after;
    my $win = $after == @$cases && $after > $before;
    return (sprintf('%s (%d -> %d of %d)', $win ? 'selected' : 'retained', $before,$after,scalar @$cases),$win);
}

1;
