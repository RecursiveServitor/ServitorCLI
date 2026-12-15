#!/usr/bin/env perl
use strict;
use warnings;
use FindBin;
use File::Temp qw(tempdir);
use Digest::SHA qw(sha256_hex);
use lib "$FindBin::Bin/../lib";
use CodexUsage ();
use JSON::PP;
use Test::More;

my $root = "$FindBin::Bin/..";
my $cli = "$root/bin/servitor";
my $dir = tempdir(CLEANUP=>1);
END { chdir '/' }
chdir $dir or die $!;
delete @ENV{grep { /^SERVITOR_/ } keys %ENV};
local $ENV{PATH} = "$dir:$ENV{PATH}";
local $ENV{XDG_STATE_HOME} = "$dir/state";
my $a = 'c138e113-68dc-4da0-8dce-a1a2afa399e9';
my $b = '8580bc7b-30a6-42c5-a72d-3364713a560a';

sub put {
    my ($path,$body,$exe) = @_;
    open my $fh,'>',$path or die $!;
    print {$fh} $body;
    close $fh or die $!;
    chmod 0700,$path or die $! if $exe;
}
sub one {
    open my $fh,'-|',@_ or die $!;
    my @items = map { decode_json($_) } <$fh>;
    close $fh or die "@_ failed";
    die "Expected one response" unless @items == 1;
    return $items[0];
}
sub thread { return {type=>'thread.started',thread_id=>$_[0]} }
sub completed { return {type=>'turn.completed',usage=>$_[0]} }
sub counts {
    return {input_tokens=>$_[0],cached_input_tokens=>$_[1],output_tokens=>$_[2],
        reasoning_output_tokens=>$_[3],cache_write_input_tokens=>0};
}
sub events { put('events',join('',map { encode_json($_)."\n" } @_)) }
mkdir '.servitor';
put('.servitor/resources.json',encode_json({version=>1,providers=>{codex=>'plan'},resources=>{plan=>{}}}));
put('at',"#!/bin/sh\nsh || :\necho 'job 1 at now' >&2\n",1);
put('codex',<<'SH',1);
#!/bin/sh
cat events
exit "$STATUS"
SH
local $ENV{STATUS} = 0;
sub launch {
    my ($source,$id,$usage) = @_;
    events(thread($id),completed($usage));
    my @route = $source ? ('--resume-attempt',$source) : ('--provider','codex');
    my $run = one($cli,qw(schedule --json --generation 1 --countdown 0 --prompt test),@route)->{run_id};
    my $attempt = one($cli,qw(run sessions),$run);
    is($attempt->{session_mode},$source ? 'resumed' : 'fresh','expected session mode');
    my $entry = one($cli,qw(resource usage --run),$run)->{entries}[0];
    return ($attempt->{attempt_id},$entry);
}

# Replay the observed cumulative counters from the live link checker.
my ($origin,$initial) = launch(undef,$a,counts(949295,884061,18216,5732));
is_deeply($initial->{metrics},counts(949295,884061,18216,5732),'fresh attempt reports entire first turn');
my ($repair,$first) = launch($origin,$a,counts(1780039,1689907,22782,7449));
is_deeply($first->{metrics},counts(830744,805846,4566,1717),'first repair pays only its increment');
my (undef,$second) = launch($origin,$a,counts(2423260,2313811,24843,7926));
is_deeply($second->{metrics},counts(643221,623904,2061,477),'resuming the original handle uses its latest totals');
is_deeply(one($cli,qw(resource list))->{used},counts(2423260,2313811,24843,7926),'ledger counts each token once');
my $lock = "$dir/state/servitor/session-locks/" . sha256_hex($a);
unlink $lock or die $!;
my (undef,$gap) = launch($repair,$a,counts(2500000,2350000,25000,8200));
is($gap->{state},'missing','legacy session without baseline leaves a visible gap');
is_deeply($gap->{metrics},{},'gap is neither zero nor lifetime usage');

# Exercise the adapter directly for malformed, failed and mixed streams.
local $ENV{SERVITOR_ATTEMPT_ID} = 'fixture';
local $ENV{SERVITOR_RECORDER} = '/bin/true';
local $ENV{SERVITOR_WORKER} = 'codex';
local $ENV{SERVITOR_RESUME_PROVIDER} = 'codex';
sub invoke {
    my ($resume,@events) = @_;
    local $ENV{SERVITOR_RESUME_HANDLE} = $resume // '';
    local $ENV{SERVITOR_USAGE_FILE} = $ENV{UNMETERED} ? '' : "$dir/usage";
    events(@events);
    unlink 'usage';
    my $status = system("$root/providers/codex");
    is($status >> 8,$ENV{STATUS},'preserves provider exit status');
    return undef unless -f 'usage';
    open my $fh,'<','usage' or die $!;
    return decode_json(scalar <$fh>);
}
sub input { completed({input_tokens=>$_[0]}) }
is_deeply(invoke($a,thread($a),input(2500005)),{input_tokens=>5},'confirmed snapshot repairs baseline after gap');
is_deeply(invoke(undef,thread($b),input(50)),{input_tokens=>50},'separate fresh session');
is_deeply(invoke($a,thread($a),thread($a),input(2500010),input(2500014)),{input_tokens=>9},
    'duplicate thread event and multiple cumulative completions');
is_deeply(invoke($b,thread($b),completed({input_tokens=>50,output_tokens=>8,extra=>1})),{input_tokens=>0},
    'known zero is reported and new metric has no baseline');
is_deeply(invoke($b,thread($b),completed({input_tokens=>53,output_tokens=>9})),{input_tokens=>3,output_tokens=>1},
    'newly observed metric becomes measurable');
is(invoke($b,thread($b),input(4)),undef,'counter regression is unknown');
is(invoke($b,thread($b),input(12)),undef,'regressed counters cannot seed the next report');
is(invoke($b,thread($b),input("15")),undef,'nonnumeric JSON type cannot establish a baseline');
is(invoke($b,thread($b),input(20)),undef,'malformed turn consumed the previous baseline');
{
    local $ENV{STATUS} = 75;
    is(invoke($b,thread($b),{type=>'turn.started'}),undef,'interrupted turn has no report');
}
is(invoke($b,thread($b),input(32)),undef,'interrupted work is never charged to a later attempt');
{
    local $ENV{UNMETERED} = 1;
    is(invoke($b,thread($b),input(36)),undef,'unmetered resume writes no report');
}
is(invoke($b,thread($b),input(40)),undef,'unmetered gap prevents stale subtraction');
is(invoke($b,thread($b),thread($a),input(55)),undef,'conflicting thread identity suppresses usage');
is(invoke($b,thread($b),input(65)),undef,'conflict did not seed a new baseline');
put($lock,'{"input_tokens":');
is(invoke($a,thread($a),input(2500020)),undef,'incomplete stored snapshot treated as unknown');
is_deeply(invoke($a,thread($a),input(2500023)),{input_tokens=>3},'recovers after damaged snapshot');
{
    my $inflight = CodexUsage->new($a);
    is(-s $lock,0,'previous snapshot invalidated before the provider starts');
    eval { CodexUsage->new($a) };
    like($@,qr/already running a continuation/,'concurrent resume cannot consume or overwrite state');
    # Simulate adapter exit without a chance to process provider output.
}
is(invoke($a,thread($a),input(2500030)),undef,'abandoned continuation leaves unknown usage');
{
    local $ENV{STATUS} = 1;
    is_deeply(invoke($a,thread($a),input(2500032),{type=>'turn.failed'}),{input_tokens=>2},
        'known completed work remains attributable on provider failure');
}
is(invoke($a,thread($a),input(2500040)),undef,'failed visit cannot leave a partial snapshot');
is(invoke($a,thread($a),input(2500048),input(2500044)),undef,'inconsistent cumulative events leave a gap');
done_testing;
