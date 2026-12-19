#!/usr/bin/env perl
use strict;
use warnings;
use File::Temp qw(tempdir);
use FindBin;
use lib "$FindBin::Bin/../lib";
use Test::More;
use JSON::PP;
use ExecutorProfiles ();
use Runs ();
use WorkflowDispatch ();

my $root = tempdir(CLEANUP=>1);
local $ENV{SERVITOR_READ_ONLY} = 1;
delete $ENV{SERVITOR_RECOVERY};
my $request = {launch_id=>'example',executor_route=>{profile=>'default',provider=>'test'},
    executor_plan=>[{provider=>'test'}],delivery_check=>{attempt_timeout_seconds=>1}};
sub dispatch_plan {
    my ($launch,$provider) = @_;
    open my $out,'>',"$root/request" or die $!;
    print {$out} encode_json($request);
    close $out or die $!;
    my ($route,$plan) = split /\n/,ExecutorProfiles::request_route("$root/request",$launch//'example',$provider//'test',1);
    return decode_json($plan);
}
is(dispatch_plan()->{attempt_timeout_seconds},1,'deadline pinned with executor alternatives');
{
    local $ENV{SERVITOR_READ_ONLY}=0;
    ok(!eval { dispatch_plan() },'writable invocation cannot use the deadline');
}
{
    local $request->{task}='occupied';
    ok(!eval { dispatch_plan() },'workspace excluded');
}
$request->{provider} = 'test';
$request->{source_attempt} = 'old';
$request->{replacement} = {to=>'new',provider=>'alternate'};
WorkflowDispatch::reassign($request,undef);
my $policy = dispatch_plan('new','alternate');
is($policy->{attempt_timeout_seconds},1,'alternate provider inherits the bound deadline');
is_deeply($policy->{routes},[{provider=>'alternate'}],'retire previous provider alternatives');
ok(!exists $request->{source_attempt},'retire previous session');
{
    local $request->{executor_plan};
    delete $request->{executor_plan};
    ok(!eval { dispatch_plan('new','alternate') },'never launch a timed verifier without its policy');
}
delete $request->{delivery_check};
ok(!exists(dispatch_plan('new','alternate')->{attempt_timeout_seconds}),'no deadline inferred from elapsed time');

my $marker = "$root/marker";
my $worker = "$root/adapter";
sub run {
    my ($script) = @_;
    open my $out,'>',$worker or die $!;
    print {$out} "#!/bin/sh\n$script\n";
    close $out or die $!;
    chmod 0700,$worker or die $!;
    return system($^X,"$FindBin::Bin/../lib/check-deadline",1,$marker,$worker) >> 8;
}
is(run('exit 0'),0,'ordinary adapter exit');
is(run('exit 124'),124,'preserve provider status');
ok(!-e $marker,'a matching provider code alone cannot establish timeout');
is(run("sleep 30 & echo \$! > '$root/child'; wait"),124,'overdue adapter interrupted');
ok(-f $marker,'deadline recorded separately');
open my $child,'<',"$root/child" or die $!;
chomp(my $pid=<$child>);
for (1..100) { last unless Runs::identity($pid); select undef,undef,undef,.01 }
ok(!Runs::identity($pid),'provider process group stopped');
done_testing;
