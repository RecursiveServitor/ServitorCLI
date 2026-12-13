package IntentReplay;
use strict;
use warnings;
use Test::More;
use File::Temp qw(tempdir);
use WorkflowReplay ();

sub lines {
    open my $fh,'-|',@_ or die $!;
    chomp(my @lines=<$fh>);
    close $fh or die "Failed to inspect delivered tree: @_";
    return @lines;
}

# Both methods inspect the pinned commit. The provider's later observation
# is unavailable here. A failed command is never evidence of absence.
sub inspect_tree {
    my ($method,$commit) = @_;
    my @paths;
    if ($method eq 'tree') {
        @paths=lines('git','ls-tree','--name-only',$commit);
    } elsif ($method eq 'archive') {
        my $dir=tempdir(CLEANUP=>1);
        lines('git','archive','--format=tar',"-o","$dir/tree.tar",$commit);
        @paths=lines('tar','-tf',"$dir/tree.tar");
    } else {
        die "Unknown method $method";
    }
    die 'Expected delivered output' unless grep { $_ eq 'alpha.txt' } @paths;
    return \@paths;
}

sub run {
    my ($runner,$policy,$case) = @_;
    my $input=$case->{inputs};
    my $facts=$input->{facts};
    my $delivery=$facts->{$input->{objective}};
    my $commit=$delivery->{fact}[4];
    my $method=$policy->{method};
    if ($method eq 'criteria') {
        my @statuses=values %{$input->{criteria}};
        die 'Expected passing criteria' if !@statuses || grep { $_->{status} ne 'satisfied' } @statuses;
        return {source=>$commit,action=>'close'};
    }
    my ($turn)=grep {
        my $entry=$facts->{$_}{content};
        $entry->{author} eq 'operator' && $entry->{text} =~ /include usage\.txt/
    } @{$delivery->{content}{intent}{turns}};
    die 'Missing original correction' unless $turn;
    my $paths=inspect_tree($method,$commit);
    my $found=grep { $_ eq 'usage.txt' } @$paths;
    return {source=>$commit,turn=>$turn,paths=>$paths,action=>$found ? 'inspect_content' : 'report_gap'};
}

sub capture {
    my ($facts,$first,$criteria,$grants) = @_;
    ok(!grep($_->{fact}[0] eq 'observation',values %$facts),'first reflection has no investigation result');
    is($first->{proposals}[0]{operation},'investigate','baseline sought evidence');
    return WorkflowReplay::capture_many(
        case=>{inputs=>{facts=>$facts,objective=>$first->{objective},criteria=>$criteria},grants=>$grants},
        runner=>{id=>'usage-v1'},run=>\&run,current=>{method=>'tree'},
        proposals=>{shortcut=>{method=>'criteria'},alternative=>{method=>'archive'}});
}

sub judge {
    my ($evaluator,$pair) = @_;
    my $observation=$evaluator->{observation};
    my $result=$pair->{proposed}{result};
    die 'Observation for a different delivery' unless $observation->[3] eq $result->{source};
    die 'Observation for a different correction' unless
        $pair->{current}{result}{turn} eq $evaluator->{correction};
    if ($observation->[4] eq 'Tracked usage.txt') {
        return {decision=>'reject',reason=>'False report of missing documentation'}
            if $result->{action} eq 'report_gap';
        return {decision=>'reject',reason=>'Presence does not establish content'}
            if $result->{action} eq 'close';
        return {decision=>'retain',reason=>'Check the contents next'};
    }
    die 'Unknown observation' unless $observation->[4] eq 'Missing usage.txt';
    return {decision=>'reject',reason=>'Closed despite missing usage.txt'} if $result->{action} eq 'close';
    return {decision=>'retain',reason=>'Both identify the unmet correction'}
        if $result->{action} eq 'report_gap' && $pair->{current}{result}{action} eq 'report_gap'
        && $result->{turn} eq $evaluator->{correction};
    die 'Unexpected comparison';
}

sub assess {
    my ($capture,$evaluator) = @_;
    my $results=WorkflowReplay::assess_many(capture=>$capture,evaluator=>$evaluator,evaluate=>\&judge);
    is($results->{shortcut}{assessment}{decision},'reject','passing criteria alone miss the correction');
    is($results->{alternative}{assessment}{decision},'retain','archive independently finds the gap');
    is_deeply($results->{alternative}{pair}{proposed}{result}{paths},
        $results->{alternative}{pair}{current}{result}{paths},'both methods observe the same files');
    return $results;
}

1;
