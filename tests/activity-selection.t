#!/usr/bin/env perl
use strict;
use warnings;
use FindBin;
use lib "$FindBin::Bin/../docs/workflow-examples/improvement";
use lib "$FindBin::Bin/../docs/workflow-examples/activity";
use Project;
use Selection;
use Timeline;
use Cwd qw(abs_path);
use File::Temp qw(tempdir);
use Digest::SHA qw(sha256_hex);
use JSON::PP;
use Test::More;


my $example = "$FindBin::Bin/../docs/workflow-examples/activity";
my $live = decode_json(read_bytes("$example/selection-receipt.json"));
my $proposal = decode_json(read_bytes("$example/receipt.json"))->{transition}{refs};
open my $pipe,'-|',$^X,"$example/selection",'--replay' or die $!;
my $run = decode_json(do { local $/; <$pipe> });
close $pipe or die 'replay failed';
is($run->{selector},'offline replay','recorded answers only');
is_deeply([map { $_->{observation}{sequence} } @{Timeline::events($run)}],[1..6],
    'driver records serial occurrences');
my ($base,$candidate) = @$proposal{qw(before program)};
my $json = JSON::PP->new->canonical->ascii;
sub digest { 'sha256:'.sha256_hex($json->encode($_[0])) }
for my $result ($live,$run) {
    for my $evaluation (values %{$result->{evaluation}}) {
        is(digest($evaluation->{report}),$evaluation->{ref},'report digest');
    }
    for my $index (0,1) {
        my $round = $result->{rounds}[$index];
        my $facts = {current=>$round->{edit}{before},evaluation=>$result->{evaluation},
            assumption=>$round->{assumption}};
        if ($index) {
            $facts->{previous} = $result->{rounds}[0];
            $facts->{changed} = $result->{changed};
            is(digest($facts->{previous}{edit}),$facts->{current}{receipt},'previous selection linked');
        }
        my $prompt = $index && $result->{ordered_uses} ? Timeline::reconsider($result)
            : $result->{instructions}.$json->encode($facts);
        is(digest({selector=>$result->{selector},prompt=>$prompt,answer=>$round->{answer}}),
            $round->{edit}{decision},'reconstructed decision matches receipt');
    }
    my ($start,$end) = @{$result->{rounds}};
    is($result->{evaluation}{original}{report}{program},$base,'evaluated original');
    is($result->{evaluation}{candidate}{report}{program},$candidate,'evaluated proposal');
    is_deeply($start->{edit}{after}{callers},{batch=>$candidate,tiny=>$base},'recorded split');
    for my $stage ($start,$end) {
        for my $caller (qw(batch tiny)) {
            my $use = $stage->{later}{$caller};
            is($use->{program},$stage->{edit}{after}{callers}{$caller},'used selected bytes');
            ok($use->{match},"$caller matches reference");
        }
    }
    my $change = $result->{changed}{tiny};
    is($change->{program},$base,'same selection before reconsideration');
    is($change->{status},0,'program completed');
    isnt($change->{actual},$change->{expected},'changed input exposes wrong count');
    is($end->{later}{tiny}{input},$change->{input},'same input checked after change');
    is($end->{later}{tiny}{program},$candidate,'recorded switch');
}

my $dir = tempdir(CLEANUP=>1);
END { chdir '/' }
local $ENV{SERVITOR_CLI} = abs_path("$FindBin::Bin/../bin/servitor");
local $ENV{XDG_STATE_HOME} = "$dir/state";
chdir $dir or die $!;
mkdir '.servitor' or die $!;
my $state = '.servitor/current.json';
my $grant = '.servitor/selection-grant.json';
save_bytes($state,encode_json({revision=>0,callers=>{batch=>$base,tiny=>$base}}));
save_bytes($grant,encode_json({batch=>[$candidate]}));
my $decision = store_json({reason=>'scripted trial'});
my $trial = Selection::apply(0,{batch=>$candidate},$decision);
my $selected = read_bytes($state);
is_deeply(api(qw(executor get),decode_json($selected)->{receipt}),$trial,'receipt recoverable');
my $undo = {batch=>$trial->{before}{callers}{batch}};
for my $case ([0,{batch=>$candidate},qr/stale/],[1,$undo,qr/outside/],
        [1,{batch=>$candidate,tiny=>$candidate},qr/outside/]) {
    eval { Selection::apply($case->[0],$case->[1],$decision) };
    like($@,$case->[2],'stale or unauthorized');
    is(read_bytes($state),$selected,'no partial update');
}
save_bytes($grant,'{}');
eval { Selection::apply(1,{batch=>$candidate},$decision) };
like($@,qr/outside/,'revoked');
save_bytes($grant,encode_json({batch=>[$base]}));
my $restored = Selection::apply(1,$undo,store_json({undo=>decode_json($selected)->{receipt}}));
is_deeply($restored->{after}{callers},$trial->{before}{callers},'restore from receipt under fresh grant');
is($restored->{after}{revision},2,'rollback advances revision');
done_testing;
