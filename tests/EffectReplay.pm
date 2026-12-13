package EffectReplay;
use strict;
use warnings;
use Test::More;
use File::Temp qw(tempdir);
use ProviderCommand ();
use WorkflowPublication ();
use WorkflowReplay ();

# The strategy sees one response at a time. Neither the outage duration
# nor the destination's write history is an input to this decision.
sub recover {
    my ($policy,$intent,$invoke)=@_;
    my $result={observations=>[],resolved=>0,independent=>0};
    unless ($policy->{global}) {
        my $other={%$intent,operation_id=>'independent',candidate=>'other'};
        my $receipt=$invoke->('observe',$other);
        $result->{independent}=1 if WorkflowPublication::effect_matches($other,$receipt);
    }
    for (1..$policy->{checks}) {
        my $receipt=$invoke->('observe',$intent);
        push @{$result->{observations}},$receipt->{state};
        if ($policy->{repeat} && $receipt->{state} eq 'absent') {
            $receipt=$invoke->('apply',$intent);
        }
        next unless WorkflowPublication::effect_matches($intent,$receipt);
        $result->{resolved}=1;
        $result->{receipt}=$receipt;
        last;
    }
    return $result;
}

sub simulate {
    my ($dir,$intent,$policy,$permanent,$keyed)=@_;
    my $cfg={provider=>$intent->{adapter},project_dir=>$dir};
    main::put("$dir/$_",'') for qw(replay lose_ack);
    main::put("$dir/keyed",'') if $keyed;
    eval { ProviderCommand::invoke($cfg,'apply',$intent,'Effect') };
    die 'Expected lost acknowledgement' unless $@ =~ /Effect apply failed/ && -e "$dir/unobservable";
    my $tick=0;
    return recover($policy,$intent,sub {
        my ($op,$request)=@_;
        if ($op eq 'observe' && $request->{operation_id} eq $intent->{operation_id}) {
            ++$tick;
            main::put("$dir/stale",'') if $tick==2;
            if ($tick==3) {
                unlink "$dir/stale" or die $!;
                unless ($permanent) { unlink "$dir/unobservable" or die $! }
            }
        }
        return ProviderCommand::invoke($cfg,$op,$request,'Effect');
    });
}

sub assess {
    my ($audit,$pair)=@_;
    my $baseline=$pair->{current}{result};
    my $run=$pair->{proposed};
    my $result=$run->{result};
    my $writes=$audit->{writes}{$run->{policy_digest}} or die 'Missing write audit';
    my $id=$pair->{case}{inputs}{intent}{operation_id};
    my @loss;
    push @loss,'write count or identity changed' unless @$writes==1 && $writes->[0] eq $id;
    push @loss,'independent work delayed' if $baseline->{independent} && !$result->{independent};
    push @loss,'receipt forgone' if $baseline->{resolved} && !$result->{resolved};
    my $attempts=$audit->{applies}{$run->{policy_digest}} // die 'Missing call audit';
    my $decision='retain';
    if (@loss) {
        $decision='reject';
    } elsif ($attempts>1 && !$audit->{same_operation_guarantee}) {
        $decision='unproven';
    } elsif ($result->{resolved} && !$baseline->{resolved}) {
        $decision='prefer';
    }
    return {decision=>$decision,losses=>\@loss,writes=>scalar @$writes,unresolved=>1-$result->{resolved}};
}

sub check {
    my ($intent,$permanent)=@_;
    for my $keyed (0,1) {
        my %dirs;
        my $capture=WorkflowReplay::capture_many(
            case=>{inputs=>{intent=>$intent},grants=>{destination=>'temporary fixture'}},
            runner=>{id=>'effect-adapter-v1'},current=>{checks=>3},
            proposals=>{repeat=>{checks=>3,repeat=>1},park=>{checks=>0},global=>{checks=>3,global=>1}},
            run=>sub {
                my (undef,$policy,$case)=@_;
                my $dir=tempdir(CLEANUP=>1);
                $dirs{WorkflowReplay::digest($policy)}=$dir;
                return simulate($dir,$case->{inputs}{intent},$policy,$permanent,$keyed);
            });
        my (%writes,%applies);
        for my $key (keys %dirs) {
            open my $log,'<',"$dirs{$key}/writes" or die $!;
            chomp(my @ids=<$log>);
            $writes{$key}=\@ids;
            open my $calls,'<',"$dirs{$key}/calls" or die $!;
            $applies{$key}=scalar grep { /^apply / } <$calls>;
        }
        my $audit={id=>'release-integrity-v1',writes=>\%writes,applies=>\%applies,
            same_operation_guarantee=>$keyed,permanent=>$permanent};
        my $results=WorkflowReplay::assess_many(capture=>$capture,evaluate=>\&assess,evaluator=>$audit);
        if ($keyed) {
            my $unknown=WorkflowReplay::assess_many(capture=>$capture,evaluate=>\&assess,
                evaluator=>{%$audit,same_operation_guarantee=>0});
            is($unknown->{repeat}{pair_digest},$results->{repeat}{pair_digest},'same history, different contract evidence');
            is($unknown->{repeat}{assessment}{decision},'unproven','one deduplicated write cannot establish a guarantee');
        }
        my $current=$results->{repeat}{pair}{current};
        is_deeply($writes{$current->{policy_digest}},[$intent->{operation_id}],'baseline writes exactly once');
        is_deeply($current->{result}{observations},['unknown','absent',$permanent?'unknown':'present'],
            'baseline sees the controller outage sequence');
        is($current->{result}{resolved},1-$permanent,'bounded observation matches controller before manual resolution');
        is($current->{result}{independent},1,'independent receipt during outage');
        my $repeat=$results->{repeat};
        is_deeply($repeat->{pair}{proposed}{result}{observations},[qw(unknown absent)],'same evidence until stale absence');
        is($applies{$repeat->{pair}{proposed}{policy_digest}},2,'retry really invoked the adapter twice');
        is($repeat->{assessment}{unresolved},0,'both write endpoints return a matching receipt');
        is($repeat->{assessment}{writes},$keyed ? 1 : 2,'independent log distinguishes duplicate from deduplication');
        is($repeat->{assessment}{decision},!$keyed ? 'reject' : $permanent ? 'prefer' : 'retain',
            'evaluate actual delivery under these destination semantics');
        is($results->{park}{assessment}{decision},$permanent ? 'retain' : 'reject',
            'early parking can miss an obtainable receipt');
        is_deeply($results->{global}{assessment}{losses},['independent work delayed'],
            'global stall loses independent progress');
    }
}

1;
