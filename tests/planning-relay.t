#!/usr/bin/env perl
use strict;
use warnings;
use FindBin;
use lib "$FindBin::Bin/../lib";
use Test::More;
use JSON::PP;
use ExecutionCapabilities ();
use ExecutorProfiles ();
use WorkflowDispatch ();
use File::Temp qw(tempdir);
use File::Path qw(make_path);
my $tmp=tempdir(CLEANUP=>1);
END { chdir '/' }
chdir $tmp or die;
delete @ENV{grep { /^SERVITOR_/ } keys %ENV};
make_path('.servitor/providers');
my $record={version=>1,executors=>{
    assess=>{providers=>[{provider=>'critic'}],planning_profile=>'planner'},
    planner=>{providers=>[{provider=>'think'}]}
}};
open my $f,'>','.servitor/executors.json' or die;print $f encode_json($record); close $f;
for(qw(critic think)){open my $p,'>',".servitor/providers/$_" or die;close $p;chmod 0700,".servitor/providers/$_"}
my $read={executor_profile=>'assess',recovery=>{read_only=>1}};
my $review={%$read,delivery_check=>{kind=>'git_commit'}};
my $policy={states=>{plan=>{%$read,retained_candidate=>1},review=>$review,
    diagnose=>{%$read,retained_candidate=>1},job=>{job=>{source=>'retained'}},write=>{executor_profile=>'planner'}}};
my $def={initial=>'plan',transitions=>[map {+{from=>$_->[0],to=>$_->[1],requires=>['candidate']}}
    ['review','plan'],['plan','review'],['write','job'],['job','diagnose'],['diagnose','write']]};
my $instance={state=>'plan',sequence=>0,definition=>'demo',refs=>{}};
my $before=JSON::PP->new->canonical->encode($policy);
my $cap=ExecutionCapabilities::preflight($policy,$instance,sub{$def});
ok(!$cap,'old inferred flags do not require a Git grant to relay a candidate');
is(JSON::PP->new->canonical->encode($policy),$before,'original pin unchanged');
ExecutionCapabilities::annotate($policy,$def);
ok($policy->{states}{write}{retained_candidate},'writer still needs Git');
for my $k(qw(plan diagnose review)){
    my $dispatch=WorkflowDispatch::plan({%$instance,state=>$k},$policy->{states}{$k},[]);
    is($dispatch->{provider},$k eq 'review'?'critic':'think',"$k provider");
    ok(!$dispatch->{executor_route}{git_write},'read only');
}
my $pinned={%$read,pinned_executor=>{provider=>'prior'}};
is(WorkflowDispatch::plan($instance,$pinned,[])->{provider},'prior','never reroute a bound visit');
$policy->{states}{plan}{requires_capabilities}=['git_commit'];
eval {ExecutionCapabilities::preflight($policy,$instance)};
like($@,qr/read-only stage/,'explicit write requirement still fails');
delete $policy->{states}{plan}{requires_capabilities};
shift @{$def->{transitions}};
ExecutionCapabilities::annotate($policy,$def);
ok($policy->{states}{plan}{retained_candidate},'no prior candidate source is not a relay');
$record->{executors}{assess}{planning_profile}='absent';
eval {ExecutorProfiles::parse($record)};
like($@,qr/Invalid planning profile/,'reject unknown target');
done_testing;
