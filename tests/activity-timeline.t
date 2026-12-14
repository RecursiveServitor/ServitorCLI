#!/usr/bin/env perl
use strict;
use warnings;
use FindBin;
use lib "$FindBin::Bin/../docs/workflow-examples/activity";
use lib "$FindBin::Bin/../docs/workflow-examples/improvement";
use Project;
use Timeline;
use IPC::Open2;
use JSON::PP;
use Test::More;

my $dir = "$FindBin::Bin/../docs/workflow-examples/activity";
my $record = decode_json(read_bytes("$dir/selection-receipt.json"));
my $live = decode_json(read_bytes("$dir/timeline-receipt.json"));
sub tool {
    my ($mode,$bytes) = @_;
    my $pid = open2(my $out,my $in,$^X,"$dir/timeline",$mode);
    print {$in} $bytes if defined $bytes;
    close $in;
    my $result = do { local $/; <$out> };
    waitpid($pid,0);
    die "timeline failed" if $?;
    return decode_json($result);
}

my $events = tool('--g3');
is_deeply([map { $_->{sequence} } @$events],[1..6],'all occurrences');
is_deeply(tool('--sort',encode_json([@$events[5,2,4,0,3,1]])),$events,'recover from unordered delivery');
for my $event (@$events) {
    my $use = $record;
    for my $part (split '/',substr($event->{source},1)) {
        $use = ref($use) eq 'ARRAY' ? $use->[$part] : $use->{$part};
    }
    is_deeply($event->{observation},$use,'source pointer resolves');
    is($event->{ref},Timeline::digest([@$event{qw(sequence caller assumption observation)}]),'stable ref');
}
my @tiny = grep { $_->{caller} eq 'tiny' } @$events;
is_deeply([map { $_->{observation}{revision} } @tiny],[1,1,2],'same revision twice');
is_deeply([map { $_->{observation}{match} } @tiny],[1,0,1],'pass then mismatch then pass');
isnt($tiny[0]{assumption},$tiny[1]{assumption},'upstream assumption changed');
is($tiny[1]{observation}{input},$tiny[2]{observation}{input},'retested same input');
my $prompt = Timeline::reconsider($record);
is(Timeline::digest($record),$live->{source},'archived source');
is(Timeline::digest($prompt),$live->{prompt},'live prompt reproducible');
my $facts = decode_json(substr($prompt,length $record->{instructions}));
is_deeply($facts->{observations_in_occurrence_order},[@$events[0..3]],'only available evidence');
delete $record->{rounds}[1]{later};
delete $record->{rounds}[1]{answer};
delete $record->{rounds}[1]{edit}{after};
is(Timeline::reconsider($record),$prompt,'independent of subsequent decision and uses');

my $partial = Timeline::ordered([{sequence=>10},{sequence=>2}]);
is($partial->[0]{sequence},2,'numeric sort with gaps');
for my $invalid ([{},{}],[{sequence=>1},{sequence=>1}]) {
    eval { Timeline::ordered($invalid) };
    like($@,qr/sequence/,'no guessed order');
}
$record->{ordered_uses} = 1;
eval { Timeline::events($record) };
like($@,qr/sequence/,'new records cannot silently fall back to archived call order');
my $next = 0;
for my $uses ($record->{changed},$record->{rounds}[0]{later}) {
    $uses->{$_}{sequence} = ++$next for qw(tiny batch);
}
my $fresh = tool('--record',encode_json($record));
is_deeply([map { $_->{source} } @$fresh],
    [qw(/changed/tiny /changed/batch /rounds/0/later/tiny /rounds/0/later/batch)],
    'explicit occurrence numbers override legacy traversal');
done_testing;
