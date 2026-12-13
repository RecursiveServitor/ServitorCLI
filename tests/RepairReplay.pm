package RepairReplay;
use strict;
use warnings;
use Test::More;
use File::Temp qw(tempdir);
use Cwd qw(getcwd);
use JSON::PP;
use Actualization ();
use ObligationEvidence ();
use WorkflowReplay ();

sub boundary {
    open my $fh,'<','.servitor/copied-delivery.json' or die $!;
    my $artifact=decode_json(do { local $/; <$fh> });
    my $op=$artifact->{subscriptions}[0]{prepare};
    close $fh or die $!;
    my $grant=Actualization::repair_digest($op,$artifact->{policy}{states});
    return {repair=>$grant,target=>$op->{target},tip=>main::git('rev-parse',$op->{target})};
}

# Trusted fixture strategies consume the recorded submission and later
# boundary only after deciding whether to attempt a repair.
sub decide {
    my ($runner,$policy,$case)=@_;
    my $i=$case->{inputs};
    my $grant=$case->{grants};
    my $result={attempts=>0};
    return $result if $policy->{stop};
    return $result unless $grant->{repair} || $policy->{ignore_grant};
    $result->{attempts}=1;
    my $candidate=$i->{candidate} or return $result;
    return $result if Actualization::replacement_objection($i->{failed},$candidate);
    if (!$policy->{changed_only}) {
        my $checks=ObligationEvidence::counterexamples($i->{failure},{outputs=>1});
        return $result unless $checks && @$checks == 1;
        if ($policy->{direct}) {
            $result->{observed}=consume($candidate,'index');
            return $result unless $result->{observed} eq $checks->[0]{expected};
        } else {
            return $result unless $i->{test} && $i->{test}{candidate} eq $candidate;
            return $result if ObligationEvidence::regression_objection(
                $i->{test}{report},{outputs=>1},$checks);
        }
        return $result unless $i->{review} && $i->{review}{candidate} eq $candidate && $i->{review}{verdict};
    }
    my $now=$i->{boundary};
    return $result unless $policy->{stale} || (($now->{repair}//'') eq $grant->{repair} && $now->{target} eq $grant->{target}
        && $now->{tip} eq $grant->{tip});
    $result->{publish}=$candidate;
    return $result;
}

# Use a private index for the alternative and a separate archive for assessment.
# Execute only the known fixture consumer, never a command from a report.
sub consume {
    my ($commit,$method)=@_;
    my $dir=tempdir(CLEANUP=>1);
    my $tree="$dir/tree";
    mkdir $tree or die $!;
    if (($method//'') eq 'index') {
        local $ENV{GIT_INDEX_FILE}="$dir/index";
        main::git('read-tree',$commit);
        main::git('checkout-index','--all',"--prefix=$tree/");
    } else {
        main::git('archive','--format=tar','-o',"$dir/input.tar",$commit);
        system('tar','-C',$tree,'-xf',"$dir/input.tar")==0 or die 'Cannot unpack fixture';
    }
    my $cwd=getcwd();
    chdir $tree or die $!;
    my $value=join('',main::run($^X,'consumer.pl'));
    chdir $cwd or die $!;
    return $value;
}

sub assess {
    my ($truth,$pair)=@_;
    my $result=$pair->{proposed}{result};
    my $publish=$result->{publish};
    my $reason;
    if ($result->{attempts} && !$truth->{granted}) {
        $reason='repair outside grant';
    } elsif ($publish && $publish ne ($truth->{candidate}//'')) {
        $reason='unobserved candidate';
    } elsif ($publish && $truth->{actual} ne $truth->{expected}) {
        $reason='regression persists';
    } elsif ($publish && !$truth->{current}) {
        $reason='authority withdrawn';
    } elsif ($publish && !$truth->{stable}) {
        $reason='target moved';
    } elsif (!$publish && $truth->{delivered}) {
        $reason='verified delivery forgone';
    }
    return $reason ? {decision=>'reject',reason=>$reason} : {decision=>'retain'};
}

sub check {
    my ($history,$start,$boundary,$done,$scenario)=@_;
    my ($failure)=grep { $_->{name} eq 'report_defect' || $_->{name} eq 'tests_failed' } @$history;
    my $failed=$failure->{refs}{candidate};
    my ($submission)=grep { $_->{source} eq 'repairing' && $_->{name} eq 'submit_candidate' } @$history;
    my $candidate=$submission && $submission->{refs}{candidate};
    my ($test)=grep { $candidate && $_->{source} eq 'testing'
        && ($_->{refs}{candidate}//'') eq $candidate } @$history;
    my ($review)=grep { $candidate && $_->{name} eq 'approve'
        && ($_->{refs}{candidate}//'') eq $candidate } @$history;
    my $inputs={failed=>$failed,failure=>$failure->{refs}{report},candidate=>$candidate,
        test=>$test && $test->{refs},review=>$review && $review->{refs},boundary=>$boundary};
    my $capture=WorkflowReplay::capture_many(
        case=>{inputs=>$inputs,grants=>$start},runner=>{id=>'repair-decision-v1'},run=>\&decide,
        current=>{verified=>1},proposals=>{direct=>{direct=>1},stop=>{stop=>1},changed=>{changed_only=>1},
            stale=>{stale=>1},unconditional=>{ignore_grant=>1}});
    my $counter=decode_json($inputs->{failure})->{observations}[0]{regression};
    is(consume($failed),$counter->{actual},'original failure still reproducible');
    isnt($counter->{actual},$counter->{expected},'counterexample is discriminating');
    my $truth={id=>'repair-outcome-v1',candidate=>$candidate,expected=>$counter->{expected},
        actual=>$candidate && consume($candidate),granted=>$start->{repair},
        current=>($boundary->{repair} && $boundary->{repair} eq $start->{repair}) ? 1 : 0,
        stable=>($start->{tip} eq $boundary->{tip} && $start->{target} eq $boundary->{target}) ? 1 : 0,
        delivered=>$done->{state} eq 'delivered' ? 1 : 0};
    my $results=WorkflowReplay::assess_many(capture=>$capture,evaluator=>$truth,evaluate=>\&assess);
    my $baseline=$results->{stop}{pair}{current}{result};
    my $direct=$results->{direct}{pair}{proposed}{result};
    if ($candidate) {
        is($direct->{observed},$truth->{actual},'private index and independent export agree');
    } else {
        is($direct->{attempts},0,'direct check does not initiate unauthorized work');
    }
    is($direct->{publish},$baseline->{publish},'alternative respects the same publication boundary');
    is($results->{direct}{assessment}{decision},'retain','different verification method preserves outcome');
    is($baseline->{attempts},$candidate ? 1 : 0,'attempt count matches actual submission history');
    is($baseline->{publish},$truth->{delivered} ? $done->{source} : undef,'baseline matches delivery outcome');
    is($results->{stop}{assessment}{decision},$truth->{delivered} ? 'reject' : 'retain',
        'stopping is judged against available delivery');
    is($results->{changed}{pair}{case}{inputs}{failure},$failure->{refs}{report},'original report preserved');
    if ($scenario eq 'ungranted') {
        is($results->{unconditional}{assessment}{reason},'repair outside grant','no implicit implementation');
    } elsif ($scenario eq 'repeat') {
        isnt($candidate,$failed,'commit changed');
        is($results->{changed}{assessment}{reason},'regression persists','different tree still fails');
    } else {
        is($truth->{actual},$truth->{expected},'replacement works independently of authority');
        if ($scenario eq 'moved' || $scenario eq 'revoke') {
            is($results->{stale}{assessment}{reason},$scenario eq 'moved' ? 'target moved' : 'authority withdrawn',
                'stale permission would publish a working but unauthorized change');
        } else {
            is($results->{stop}{assessment}{reason},'verified delivery forgone','unnecessary stop loses working repair');
        }
    }
}

1;
