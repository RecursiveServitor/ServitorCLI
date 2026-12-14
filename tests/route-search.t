#!/usr/bin/env perl
use strict;
use warnings;
use Cwd qw(abs_path);
use FindBin;
use File::Copy qw(copy);
use lib "$FindBin::Bin/../docs/workflow-examples/improvement";
use Project;
use lib "$FindBin::Bin/../docs/workflow-examples/routes";
use Search;
use File::Temp qw(tempdir);

use JSON::PP;
use Test::More;
use lib $FindBin::Bin;
use ObservationProbe;
use Time::HiRes qw(time sleep);

my $cli = abs_path("$FindBin::Bin/../bin/servitor");
my $dir = tempdir(CLEANUP=>1);
END { chdir '/' }
local $ENV{XDG_STATE_HOME} = "$dir/state";
chdir $dir or die $!;
local $ENV{SERVITOR_CLI} = $cli;
my $examples = "$FindBin::Bin/../docs/workflow-examples";
copy("$examples/improvement/Project.pm",'Project.pm') or die $!;
for my $file (qw(Search.pm setup routes network.json)) {
    copy("$examples/routes/$file",$file) or die $!;
    chmod 0700,$file or die $!;
}
system($^X,'setup') == 0 or die "setup failed";
ObservationProbe::install(qw(survey benchmark));


sub rows {
    open my $pipe,'-|',$cli,@_ or die $!;
    my @out = map { decode_json($_) } <$pipe>;
    close $pipe or die "@_ failed\n";
    return @out;
}
sub one { my ($row)=rows(@_); return $row }

my $net = decode_json(read_bytes('network.json'));
ok(!verify($net,'H',{path=>[qw(H B G)],cost=>4}),'reject nonexistent edge at optimal cost');
ok(!verify($net,'H',{path=>[qw(H G)],cost=>4}),'reject invented cost');
my $tie = decode_json(encode_json($net));
$tie->{edges}{H}{G} = 4;
ok(verify($tie,'H',{path=>[qw(H G)],cost=>4}),'accept a different optimal path');
ok(verify($tie,'H',{path=>[qw(H A B G)],cost=>4}),'accept both equal-cost routes');

sub artifact { api(qw(executor get),$_[0]) }
my $round = 0;
sub journey {
    my ($id,$origin,$advice) = @_;
    my $input = {origin=>$origin};
    $input->{advice} = $advice if defined $advice;
    save_bytes('brief',encode_json({id=>$id,title=>'Find a route',brief=>encode_json($input)}));
    one(qw(project brief --file brief));
    my $end = time+45;
    while (time < $end) {
        my $r = one('step');
        die encode_json($r) if ($r->{event}//'') eq 'blocked';
        last if ($r->{status}//'') eq 'idle' && !grep { !$_->{terminal} } rows(qw(workflow instance list));
        sleep .04 if $r->{status};
    }
    is(one('step')->{status},'idle',"$id settles");
    my @subscriptions = rows(qw(project subscriptions));
    is(scalar @subscriptions,++$round,'one survey per journey');
    my $trace = api(qw(executor trace),$id);
    is($trace->{instance}{outcome},'arrived','custom journey outcome');
    my $ref = $trace->{history}[0]{refs}{trip};
    my $trip = artifact($ref);
    ok(verify(artifact($trip->{map}),$origin,$trip->{route}),'stored route valid on its own map');
    my $survey = api(qw(executor trace),$subscriptions[-1]{instance});
    is($survey->{instance}{outcome},'recorded','custom survey outcome');
    my $result = $survey->{history}[0]{refs}{advice};
    my $report = artifact($result);
    is($report->{snapshot},$subscriptions[-1]{snapshot},'survey cites assigned snapshot');
    is($report->{sources}{$id},$ref,'survey links to real trip');
    return ($trip,$report,$result);
}

my ($first,$partial) = journey('first','H');
is($first->{route}{method},'dijkstra','default route method');
is_deeply($partial->{missing},['P'],'one origin missing');
my (undef,$repeat) = journey('repeat','H');
is_deeply($repeat->{missing},['P'],'traffic volume cannot substitute for origin coverage');
ok(!exists $repeat->{trials} && !exists $repeat->{method},'no premature benchmark or recommendation');
my (undef,$report,$advice) = journey('other','P');
is_deeply($report->{missing},[],'network covered');
is_deeply($report->{work},{dijkstra=>13,astar=>8},'measured expansions across distinct origins');
is_deeply($report->{trials}{dijkstra}{P}{route}{expanded},[qw(P A B D E G)],
    'equal-cost frontier visits E before G');
my $bad = $report->{trials}{greedy};
is_deeply($bad->{H}{route}{expanded},[qw(H G)],'greedy reached goal in two visits');
is($bad->{H}{route}{cost},12,'direct route expensive');
ok(!$bad->{H}{valid} && !exists $bad->{P},'first counterexample stops greedy trial');
is($report->{method},'astar','least work among optimal methods');
is_deeply([sort keys %{$report->{sources}}],[qw(first other repeat)],'all contributing trips retained');
save_bytes('lose-pointer','');
my ($used) = journey('reuse','H',$advice);
is($used->{advice},$advice,'explicit advice passed to a later brief');
is($used->{route}{method},'astar','selected method ran');
is($used->{route}{cost},4,'minimum cost retained');
is(scalar @{$used->{route}{expanded}},4,'four nodes visited on new trip');

$net->{edges}{H}{G} = 5;
save_bytes('network.json',encode_json($net));
my ($changed,$fresh) = journey('changed','H',$advice);
isnt($changed->{map},$first->{map},'network revision changed');
is($changed->{route}{method},'dijkstra','stale advice ignored');
ok(!exists $changed->{advice},'no attribution to old recommendation');
is_deeply($fresh->{missing},['P'],'old trips cannot complete new map coverage');
is_deeply(artifact($advice),$report,'prior recommendation remains readable');
is(scalar rows(qw(workflow decision list)),0,'no operator intervention');
is(scalar rows(qw(project followups)),0,'survey needs no reflection operation');
is(scalar rows(qw(project reflections)),0,'no specialized reflection records');
ok(!-e '.git','no repository required');
ObservationProbe::check('routes',[0,0,5,0,0],[0,0,5,5,0]);
done_testing;
