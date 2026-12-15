#!/usr/bin/env perl
use strict;
use warnings;
use File::Temp qw(tempdir);
use FindBin;
use JSON::PP;
use Test::More;

# Exercise the shipped adapter, scheduler and Run ledger without a live CLI.
my $root = "$FindBin::Bin/..";
my $cli = "$root/bin/servitor";
my $dir = tempdir(CLEANUP=>1);
END { chdir '/' }
chdir $dir or die $!;
local %ENV = (HOME=>$dir, XDG_STATE_HOME=>"$dir/state", PATH=>"$dir:/usr/bin:/bin");

sub put {
    my ($path,$body,$exe) = @_;
    open my $fh,'>:raw',$path or die $!;
    print {$fh} ref($body) ? encode_json($body) : $body;
    close $fh or die $!;
    chmod 0700,$path or die $! if $exe;
}
sub read_file {
    open my $fh,'<:raw',$_[0] or die "$_[0]: $!";
    local $/;
    return <$fh>;
}
sub one {
    open my $fh,'-|',$cli,@_ or die $!;
    my @rows = map { decode_json($_) } <$fh>;
    close $fh or die "servitor @_ failed";
    die "Expected one row from @_" unless @rows == 1;
    return $rows[0];
}

put('at',<<'SH',1);
#!/bin/sh
sh || :
echo 'job 1 at now' >&2
SH
put('codex',<<'SH',1);
#!/bin/sh
set -eu
cat >/dev/null
echo "$SERVITOR_ATTEMPT_ID $SERVITOR_AUTHORIZATION_ID" >> calls
printf '{"type":"thread.started","thread_id":"%s"}\n' "$SERVITOR_ATTEMPT_ID"
cat turn
SH

my $provider = 'codex-sol-medium-forge';
mkdir '.servitor' or die $!;
put('.servitor/resources.json',{version=>1,providers=>{$provider=>'subscription'},
    resources=>{subscription=>{}},reports=>{$provider=>['output_tokens']}});
put('.servitor/run-defaults.json',{version=>1,grants=>{}});

sub create {
    my ($name,$amount) = @_;
    put('grant',{mode=>'measured',objective=>'Offline trial',operation_id=>$name,
        run_overrides=>{subscription=>{access=>'subscription',limits=>{output_tokens=>$amount}}}});
    return one(qw(authorization create --file grant))->{authorization_id};
}
sub balance { one(qw(authorization balance --id),$_[0])->{resources}{subscription} }
sub launch {
    my ($run,$counts) = @_;
    put('turn',$counts ? encode_json({type=>'turn.completed',usage=>$counts})."\n" : '');
    return one(qw(schedule --json --generation 1 --countdown 0 --provider),$provider,
        qw(--prompt offline --authorization-id),$run)->{run_id};
}
sub denied {
    my ($run,$reason) = @_;
    my $before = read_file('calls');
    my $id = launch($run,undef);
    my $record = one(qw(run show),$id);
    is($record->{state},'admission_wait','deferred before provider entry');
    like($record->{detail},qr/\Q$reason\E/,$reason);
    is(read_file('calls'),$before,'no extra invocation');
}

put('grant',{mode=>'measured',objective=>'No default access',operation_id=>'empty'});
my $empty = one(qw(authorization create --file grant))->{authorization_id};
put('calls','');
denied($empty,'unallocated');

my $source = decode_json(read_file("$root/docs/reviews/live-spec-amendment-2026-12-15.json"));
my $run = create('replay',30000);
for my $a (@{$source->{attempts}}) {
    my $launch = launch($run,$a->{metrics});
    my $entry = one(qw(resource usage --run),$launch)->{entries}[0];
    is_deeply([@$entry{qw(authorization_id units metrics)}],[$run,['output_tokens'],$a->{metrics}],
        "replayed $a->{visit} through the adapter");
}
my $pool = balance($run);
is_deeply([@$pool{qw(attempts pending)}],[8,0],'all eight attempts settled');
for my $unit (sort keys %{$source->{balance}{resources}{subscription}{units}}) {
    is($pool->{units}{$unit}{reported},$source->{balance}{resources}{subscription}{units}{$unit}{reported},
        "original $unit total");
}
is($pool->{units}{output_tokens}{remaining},14193,'only output debits the grant');

my $counts = {%{$source->{attempts}[0]{metrics}},output_tokens=>14194};
launch($run,$counts);
my $spent = balance($run)->{units}{output_tokens};
is_deeply([@$spent{qw(reported remaining overrun)}],[30001,0,1],'an admitted call can overshoot');
denied($run,'exhausted output_tokens');

my $other = create('missing',1000);
my $id = launch($other,undef);
is(one(qw(run show),$id)->{state},'finished','missing counters preserve the result');
my $uncertain = balance($other)->{units}{output_tokens};
is_deeply([@$uncertain{qw(unknown remaining)}],[1,undef],'missing usage stays unknown');
denied($other,'run_unknown output_tokens');
is_deeply(balance($run)->{units}{output_tokens},$spent,'other Run has no effect on the first');

# Capture the original event before the adapter parses it. A second entry
# cannot overwrite the receipt or invoke even the fake CLI again.
mkdir 'probe' or die $!;
symlink "$root/docs/plans/r6/capture-codex",'probe/codex' or die $!;
local $ENV{PATH} = "$dir/probe:$ENV{PATH}";
local $ENV{R6_CODEX} = "$dir/codex";
local $ENV{R6_RECEIPT} = "$dir/receipt";
my $probe = create('probe',1000);
my $sample = {%$counts,output_tokens=>100};
my $trial = launch($probe,$sample);
my $usage = one(qw(resource usage --run),$trial)->{entries}[0];
my $receipt = read_file('receipt');
is_deeply(decode_json($receipt),{attempt=>$usage->{attempt},usage=>$sample},'independent event receipt');
is_deeply($usage->{metrics},$sample,'ledger matches probe stream');
is(balance($probe)->{units}{output_tokens}{remaining},900,'probe charges only its Run');
my $before = read_file('calls');
{
    local $ENV{SERVITOR_ATTEMPT_ID} = 'duplicate';
    system("$dir/probe/codex",'--json');
    ok($? > 0,'duplicate probe refused');
}
is(read_file('receipt'),$receipt,'receipt preserved');
is(read_file('calls'),$before,'duplicate stopped before Codex');
done_testing;
