#!/usr/bin/env perl
use strict;
use warnings;
use FindBin;
use lib "$FindBin::Bin/../lib";
use File::Temp qw(tempdir);
use File::Copy qw(copy);
use Cwd qw(abs_path getcwd);
use JSON::PP;
use Time::HiRes qw(clock_gettime CLOCK_MONOTONIC sleep);
use Getopt::Long qw(GetOptions);
use ProjectScope ();
use StateDB ();
use Runs ();

my $root = abs_path("$FindBin::Bin/..");
my $cli = "$root/bin/servitor";
my $cwd = getcwd();
my %size = (idle=>0,completed=>10000,suspended=>100,delayed=>100,children=>100,
    history=>1000,recovery=>1);
my ($samples,$scale,$profile) = (3,undef,0);
GetOptions('samples=i'=>\$samples,'size=i'=>\$scale,'profile'=>\$profile)
    or die "Usage: $0 [--samples N] [--size N] [--profile] [CASE ...]\n";
die "Expected positive sample count and nonnegative size\n" if $samples<1 || defined($scale) && $scale<0;
$| = 1;

sub put {
    my ($path,$body) = @_;
    open my $fh,'>:raw',$path or die "$path: $!";
    print {$fh} $body or die $!;
    close $fh or die $!;
}
sub output {
    open my $fh,'-|',@_ or die $!;
    local $/;
    my $out = <$fh> // '';
    close $fh or die "@_ failed\n";
    return $out;
}
sub one { decode_json(output($cli,@_)) }
sub now { clock_gettime(CLOCK_MONOTONIC) }
sub seed {
    my ($project,$case,$n) = @_;
    my $wf = "$Runs::dir/workflow.sqlite3";
    my $db = "$Runs::dir/servitor.sqlite3";
    my $p = Runs::quote_sql($project);
    put('workflow.json',encode_json({initial=>'ready',states=>[qw(ready waiting done)],terminal=>['done'],
        transitions=>[{name=>'finish',from=>'ready',to=>'done'},
                      {name=>'wait',from=>'ready',to=>'waiting'}]}));
    one(qw(workflow definition publish --id sample --expected 0 --file workflow.json));
    my $idle = one('step');
    die encode_json($idle) unless ($idle->{status}//'') eq 'idle';
    return if $case eq 'idle';
    my $series = "CREATE TEMP TABLE ids AS WITH RECURSIVE numbers(i) AS
        (SELECT 1 UNION ALL SELECT i+1 FROM numbers WHERE i<$n)
        SELECT printf('sample-%06d',i) AS id FROM numbers WHERE i<=$n;";
    my $done = $case eq 'completed' || $case eq 'history';
    my ($state,$seq) = $done ? ('done',1) : ('ready',0);
    my $sql = $series . "INSERT INTO instances SELECT $p,id,'sample',1,'$state',$seq,unixepoch() FROM ids;";
    $sql .= "INSERT INTO transitions SELECT $p,id,1,'finish-'||id,'finish','ready','done',unixepoch() FROM ids;" if $done;
    if ($case eq 'history') {
        put('body','Check a new requirement.');
        my $spec = one(qw(telos spec publish --title Benchmark --body-file body))->{id};
        one(qw(telos obligation define --spec-id),$spec,qw(--revision 1 --id test --scope repo --criterion verify));
        mkdir '.servitor' or die $!;
        put('.servitor/actualization.json',encode_json({spec_id=>$spec,target=>'refs/heads/delivery',provider=>'codex'}));
        my $spec_sql = Runs::quote_sql($spec);
        $sql .= "INSERT INTO instance_refs SELECT $p,id,'delivery_role','batch' FROM ids;
            INSERT INTO instance_refs SELECT $p,id,'spec_id',$spec_sql FROM ids;
            INSERT INTO instance_refs SELECT $p,id,'target','refs/heads/delivery' FROM ids;
            INSERT INTO transition_refs SELECT $p,id,1,'integrated_commit',printf('%040x',rowid) FROM ids;";
    }
    if ($case eq 'children' || $case eq 'recovery') {
        $sql .= "INSERT INTO instances VALUES($p,'parent','sample',1,'waiting',1,unixepoch());
            INSERT INTO transitions VALUES($p,'parent',1,'wait','wait','ready','waiting',unixepoch());
            INSERT INTO child_requests SELECT $p,'parent',1,id,'done' FROM ids;";
        put('worker',qq{#!/bin/sh\nprintf '%s\\n' '{"outcome":"ok","refs":{}}'\n});
        chmod 0700,'worker' or die $!;
        put('policy.json',encode_json({definition=>'sample',states=>{
            ready=>{executor=>abs_path('worker'),outcomes=>{ok=>'finish'}}}}));
    } else {
        my $action = $done ? 'applied' : 'failed';
        my $at = $case eq 'delayed' ? 'unixepoch()+3600' : 'NULL';
        StateDB::transaction($db,$series . "INSERT INTO actions(id,project,instance,sequence,state,data,retry_at)
            SELECT 'action-'||id,$p,id,0,'$action','{}',$at FROM ids;");
    }
    StateDB::transaction($wf,$sql);
}

sub interrupt_submission {
    my $sqlite = (grep { -x $_ } map { "$_/sqlite3" } split /:/,$ENV{PATH})[0] // die "sqlite3 missing\n";
    mkdir 'cut' or die $!;
    copy("$root/tests/servitor-test-sqlite","cut/sqlite3") or die $!;
    chmod 0700,'cut/sqlite3' or die $!;
    local $ENV{PATH} = getcwd() . "/cut:$ENV{PATH}";
    local $ENV{SERVITOR_TEST_SQLITE} = $sqlite;
    local $ENV{SERVITOR_TEST_CUT} = 'submission_receipt';
    local $ENV{SERVITOR_TEST_CUT_MARKER} = getcwd() . '/marker';
    system($cli,'step','--policy','policy.json');
    die "Missed interruption\n" unless ($? & 127) == 9 && -f 'marker';
}

sub sample {
    my ($case,$n) = @_;
    my $tmp = tempdir(CLEANUP=>1);
    local $ENV{XDG_STATE_HOME} = "$tmp/state";
    local $Runs::dir = "$tmp/state/servitor";
    local %ENV = %ENV;
    delete @ENV{grep { /^(?:SERVITOR_|GIT_)/ } keys %ENV};
    chdir $tmp or die $!;
    output(qw(git init -q -b main));
    output(qw(git -c user.name=Benchmark -c user.email=bench@example.invalid commit -qm base --allow-empty));
    output(qw(git branch delivery));
    seed(ProjectScope::key(),$case,$n);
    my %expected = (idle=>'idle',completed=>'idle',delayed=>'waiting',suspended=>'waiting',
        history=>'planning_requested',children=>'launch_dispatched',recovery=>'submission_receipt');
    my @events = qw(prepare handoff_receipt submission_receipt handoff_linked claim_receipt launch_dispatched);
    if ($case eq 'recovery') {
        for (1..2) {
            my $r = one(qw(step --policy policy.json));
            die encode_json($r) unless $r->{event} eq shift @events;
        }
        interrupt_submission();
    }
    my @cmd = $profile ? ($^X,"-I$FindBin::Bin",'-MReconciliationProfile',"$root/servitor") : ($cli);
    push @cmd,'step';
    push @cmd,'--policy','policy.json' if -f 'policy.json';
    my $start = now();
    my @steps;
    do {
        my $r = decode_json(output(@cmd));
        my $event = $r->{event} // $r->{status};
        push @steps,$event;
        my $want = $case eq 'children' ? shift @events : $expected{$case};
        die "Unexpected $case result: ".encode_json($r) unless $event eq $want && !$r->{blocker};
    } until ($steps[-1] eq $expected{$case});
    my $ms = 1000*(now()-$start);
    if ($case eq 'children') {
        my $until = now()+10;
        my @results;
        until (@results = glob("$Runs::dir/servitor/*/launches/*/result.json")) {
            die "Worker did not finish\n" if now()>$until;
            sleep .02;
        }
        die "Unexpected launch count\n" unless @results == 1;
        open my $fh,'<:raw',$results[0] or die $!;
        local $/;
        die "Worker did not succeed\n" unless decode_json(<$fh>)->{outcome} eq 'ok';
    }
    if ($case eq 'recovery') {
        my @items = split /\n/,output($cli,'queue','list');
        die "Duplicate submission\n" unless @items == 1;
    }
    chdir $cwd or die $!;
    return (0+sprintf('%.2f',$ms),\@steps);
}

for my $case (@ARGV ? @ARGV : sort keys %size) {
    die "Unknown case $case\n" unless exists $size{$case};
    my $n = $case =~ /^(idle|recovery)$/ ? $size{$case} : $scale // $size{$case};
    die "Zero size only supported for history and completed\n" if !$n && $case !~ /^(idle|completed|history)$/;
    my (@times,$steps);
    for (1..$samples) {
        my ($ms,$events) = sample($case,$n);
        push @times,$ms;
        $steps = $events;
    }
    my @t = sort {$a<=>$b} @times;
    print encode_json({case=>$case,size=>$n,steps=>$steps,ms=>\@times,
        median_ms=>($t[int(@t/2)]+$t[int((@t-1)/2)])/2}),"\n";
}
