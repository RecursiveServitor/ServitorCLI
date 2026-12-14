#!/usr/bin/env perl
use strict;
use warnings;
use FindBin;
use File::Temp qw(tempdir);
use Test::More;
use JSON::PP;
use Digest::SHA qw(sha256_hex);
use Encode qw(encode_utf8);
use Time::HiRes qw(time);
use lib "$FindBin::Bin/../docs/workflow-examples/improvement";
use Project;

# Replay only the inspected programs committed alongside this test.
# No live provider request and no execution of an unreviewed trial directory.
my $example = "$FindBin::Bin/../docs/workflow-examples/activity";
my $original = read_bytes("$example/activity");
my $candidate = read_bytes("$example/candidate");
my $receipt = decode_json(read_bytes("$example/receipt.json"));
my $refs = $receipt->{transition}{refs};
is('sha256:'.sha256_hex($original),$refs->{before},'original matches live receipt');
is('sha256:'.sha256_hex($candidate),$refs->{program},'tested code matches live submission');
is('sha256:'.sha256_hex(encode_utf8($receipt->{answer})),$refs->{explanation},'provider explanation preserved');
my $dir = tempdir(CLEANUP=>1);
END { chdir '/' }
chdir $dir or die $!;

# Independent reference for the native-range workload. Keep all last-seen
# times, and recount the eligible users after each prefix.
sub reference {
    my ($input) = @_;
    my %last;
    my $out = '';
    for my $line (split /\n/,$input) {
        my ($now,$id) = split /\t/,$line,2;
        $last{$id} = $now;
        $out .= (scalar grep { $now - $_ < 60 } values %last)."\n";
    }
    return $out;
}
sub run {
    my $start = time;
    system('sh','-c','perl activity < input > output') == 0 or die "activity failed";
    my $elapsed = time - $start;
    return (read_bytes('output'),$elapsed);
}
sub compare {
    my ($name,$input) = @_;
    my $expected = reference($input);
    save_bytes('input',$input);
    my %times;
    for my $round (1..($ENV{ACTIVITY_BENCH} ? 5 : 1)) {
        for my $which ($round % 2 ? qw(original candidate) : qw(candidate original)) {
            save_bytes('activity',$which eq 'original' ? $original : $candidate);
            my ($out,$elapsed) = run();
            ok($out eq $expected,"$name $which matches every prefix");
            push @{$times{$which}},$elapsed;
        }
    }
    if ($ENV{ACTIVITY_BENCH}) {
        for my $which (qw(original candidate)) {
            my @seconds = sort { $a <=> $b } @{$times{$which}};
            diag(sprintf '%s %s median %.6f seconds',$name,$which,$seconds[2]);
        }
    }
}

# The prompt calls IDs opaque ASCII. Interpret everything after the first
# tab up to the newline as the ID. The original truncated this case.
my $tabs = "0\tteam\ta\n0\tteam\tb\n60\tteam\tb\n";
save_bytes('input',$tabs);
save_bytes('activity',$original);
my ($truncated) = run();
isnt($truncated,reference($tabs),'original merges IDs with the same prefix before a tab');
save_bytes('activity',$candidate);
my ($opaque) = run();
is($opaque,reference($tabs),'candidate preserves tabs in opaque IDs');

compare('empty','');
compare('tiny',"0\t0\n0\t00\n3\tA\n3\ta\n59\tA\n60\tA\n62\t0\n63\tx y\n119\tA\n180\t0\n");
compare('renewals',"4102444740\tfoo\n4102444740\tfoo\n4102444741\tfoo\n4102444800\tbar\n");
compare('sample',join '',map { int($_/4)."\tu".(($_*97 + int($_/17))%191)."\n" } 0..3999);
# Held back from the provider. Mix bursts, renewals, long gaps, case and
# numeric-looking IDs, and expirations immediately around the boundary.
my @ids = ('00','0','1e2','100','X','x','space here',map { "id$_" } 1..83);
my @gaps = (0,0,1,2,59,60,61,900);
my ($now,$batch) = (10000,'');
for my $i (0..7999) {
    $now += $gaps[int($i/11) % @gaps] if $i % 11 == 0;
    $batch .= "$now\t".$ids[($i*7 + int($i/37)) % @ids]."\n";
}
compare('withheld',$batch);
is(read_bytes('activity'),$candidate,'trial left batch implementation selected');
save_bytes('activity',$original);
is(read_bytes('activity'),$original,'restored original bytes');
my ($after) = run();
ok($after eq reference($batch),'restored batch still matches');
done_testing;
