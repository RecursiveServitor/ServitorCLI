#!/usr/bin/env perl
use strict;
use warnings;
use FindBin;
use lib "$FindBin::Bin/../docs/workflow-examples/improvement";
use lib "$FindBin::Bin/../docs/workflow-examples/activity";
use Project;
use Timeline;
use File::Temp qw(tempdir);
use JSON::PP;
use Test::More;

my $dir = "$FindBin::Bin/../docs/workflow-examples/activity";
my $archive = decode_json(read_bytes("$dir/later-receipt.json"));
my $temp = tempdir(CLEANUP=>1);
sub replay {
    open my $pipe,'-|',$^X,"$dir/later",'--replay',@_ or die $!;
    my $bytes = do { local $/; <$pipe> };
    close $pipe or die 'trial failed';
    my $result = decode_json($bytes);
    is($result->{selector},'offline replay','no live calls');
    return $result;
}
sub check {
    my ($result,$switch) = @_;
    my @periods = @{$result->{periods}};
    is_deeply([map { scalar @{$_->{wakeups}} } @periods],[1,1,1,1],'one wake per quiet period');
    is_deeply([map { $_->{idle_steps} } @periods],[3,3,3,3],'no self wake during idle checks');
    my @wake = map { $_->{wakeups}[0] } @periods;
    is_deeply([map { exists $_->{answer} ? 1 : 0 } @wake],[0,0,1,0],'one decision on new evidence');
    my %jobs = map { %{$_->{jobs}} } @periods;
    is($jobs{initial}{ref},$jobs{repeat}{ref},'repeated measurement');
    my $changed = $jobs{changed}{run};
    is($changed->{status},0,'program completed');
    isnt($changed->{output},$changed->{expected},'wrong count');
    my $watch = $wake[2];
    is_deeply($watch->{attention}{considered},[$jobs{changed}{ref}],'only new mismatch sent');
    is_deeply([sort map { $_->{instance} } @{$watch->{attention}{uses}}],
        [qw(changed independent initial repeat)],'independent job already completed at snapshot');
    is(Timeline::digest({selector=>$result->{selector},prompt=>$watch->{prompt},answer=>$watch->{answer}}),
        $watch->{attention}{decision},'decision bound to evidence');
    for my $id (keys %jobs) {
        is(Timeline::digest($jobs{$id}{run}),$jobs{$id}{ref},"$id measurement digest");
    }
    for my $id (qw(independent continued)) {
        my $batch = $jobs{$id}{run};
        is($batch->{output},$batch->{expected},"$id matched");
        is($batch->{program},$jobs{independent}{run}{program},'same batch selection');
    }
    my $next = $jobs{followup}{run};
    is($next->{input},$changed->{input},'identical input after decision');
    if ($switch) {
        is_deeply([keys %{$watch->{receipt}{grant}}],['tiny'],'grant scoped to tiny');
        is($watch->{receipt}{decision},$watch->{attention}{decision},'effect applied this decision');
        is($next->{program},$watch->{receipt}{after}{callers}{tiny},'actual later use');
        is($next->{output},$next->{expected},'later output matches');
    } else {
        ok(!exists $watch->{receipt},'retention has no effect');
        is($next->{program},$changed->{program},'project can keep original');
        is($next->{output},$changed->{output},'mismatch remains visible');
        my ($again) = grep { $_->{instance} eq 'followup' } @{$wake[3]{attention}{uses}};
        is($again->{reason},'already considered','repeat cites previous decision');
        is($again->{previous},Timeline::digest($watch->{attention}),'previous evidence resolves');
    }
}
check($archive,1);
check(replay(),1);
my $alternate = $archive->{periods}[2]{wakeups}[0];
$alternate->{answer} = {tiny=>{choice=>'original',reason=>'Scripted retention for comparison'}};
save_bytes("$temp/alternate",encode_json({periods=>[{wakeups=>[$alternate]}]}));
check(replay("$temp/alternate"),0);
done_testing;
