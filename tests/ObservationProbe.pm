#!/usr/bin/env perl
package ObservationProbe;
use strict;
use warnings;
use FindBin;
use lib $FindBin::Bin;
use Project;
use JSON::PP;
use IPC::Open2;
use File::Copy qw(copy);

# Replace only the read-only comparison stage in a disposable project.
sub install {
    my ($workflow,$visit) = @_;
    my $file = ".servitor/$workflow.json";
    my $spec = decode_json(read_bytes($file));
    $spec->{policy}{states}{$visit}{executor} = 'probe';
    save_bytes($file,encode_json($spec));
    copy(__FILE__,'probe') or die $!;
    chmod 0700,'probe' or die $!;
}

sub run {
    my ($program,$request,$mode) = @_;
    local $ENV{PROJECT_REPLAY} = $mode eq 'full' ? 1 : 0;
    local $ENV{PROJECT_METRICS} = "$mode.jsonl";
    my $pid = open2(my $out,my $in,$^X,$program);
    print {$in} $request or die $!;
    close $in or die $!;
    my $answer = <$out>;
    waitpid($pid,0);
    die "$mode observation failed" if $?;
    return JSON::PP->new->canonical->encode(decode_json($answer));
}

unless (caller) {
    my $request = <STDIN>;
    my $visit = decode_json($request)->{visit};
    my ($program,$name) = $visit eq 'compare' ? qw(observe format) : qw(routes routes);
    my $full = run($program,$request,'full');
    my $reuse = run($program,$request,'reuse');
    die "different report refs: $full vs $reuse" unless $full eq $reuse;
    if (-e 'lose-pointer') {
        unlink 'lose-pointer' or die $!;
        unlink ".servitor/$name.checkpoint" or die $!;
        die 'lost pointer changed report' unless run($program,$request,'cold') eq $full;
    }
    print "$reuse\n";
    exit;
}

sub check {
    my ($name,$expected,$baseline) = @_;
    my %data;
    for my $mode (qw(full reuse cold)) {
        my @rows = map { decode_json($_) } split /\n/,read_bytes("$mode.jsonl");
        $data{$mode} = \@rows;
        my %sum;
        for my $row (@rows) {
            $sum{$_} += $row->{$_} for keys %$row;
        }
        Test::More::diag("$name $mode ".encode_json(\%sum));
    }
    Test::More::is_deeply([map { $_->{trials} } @{$data{full}}],$baseline,'full replay runs all eligible trials');
    Test::More::is_deeply([map { $_->{trials} } @{$data{reuse}}],$expected,'only new trials run');
    Test::More::is_deeply([map { $_->{snapshot} } @{$data{reuse}}],
        [map { $_->{snapshot} } @{$data{full}}],'same snapshot bytes at every comparison');
    Test::More::is_deeply($data{cold},[$data{full}[3]],'lost pointer triggers complete replay');
    Test::More::cmp_ok($data{reuse}[3]{trials},'<',$data{cold}[0]{trials},'checkpoint avoids repeating the fourth comparison');
    Test::More::cmp_ok($data{reuse}[1]{cli},'<',$data{full}[1]{cli},'repeat reads less history');
    Test::More::cmp_ok($data{reuse}[-1]{snapshot},'>',$data{reuse}[0]{snapshot},'snapshot still grows');
}
1;
