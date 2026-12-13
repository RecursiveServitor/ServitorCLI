#!/usr/bin/env perl
use strict;
use warnings;
use FindBin;
use lib "$FindBin::Bin/../lib";
use Test::More;
use WorkflowRecovery ();

my $data = {failure=>{settled=>1},task=>'T',workspace_revision=>'A',
    recovery_policy=>{resume=>1,decision=>{choices=>['accept']}},recovery=>{source=>'original'},
    role_binding=>{digest=>'role'},candidate_transition=>'submit',outcomes=>{ok=>'submit'},
    result_contract=>{ok=>['report']}};
my $workspace = {state=>'open',revision=>'A'};
sub finding {
    my ($kind,%refs) = @_;
    return WorkflowRecovery::finding({outcome=>$kind,refs=>{report=>'investigator',%refs}})
        // die "Invalid fixture";
}
sub decide {
    my ($d,$finding,$verification,$w) = @_;
    return WorkflowRecovery::disposition($d,$finding,{verification=>$verification,workspace=>$w});
}
for my $invalid ({outcome=>'resume',refs=>{report=>'missing checkpoint'}},
    {outcome=>'other',refs=>{report=>'unrecognized'}},{outcome=>'retry',refs=>{report=>[]}}) {
    ok(!WorkflowRecovery::finding($invalid),'malformed finding rejected');
}
my $resume = finding('resume',checkpoint=>'A');
my $verified = {verified=>'resume',checkpoint=>'A'};
is_deeply(decide($data,$resume,$verified,$workspace),{operation=>'resume',checkpoint=>'A'},'approved resume');
is(decide({%$data,recovery_policy=>{}},$resume,$verified,$workspace)->{operation},'checkpoint',
    'automatic restart needs explicit policy');
for my $case (
    ['workspace advanced',{%$data,workspace_revision=>'older'},$resume,$verified,$workspace],
    ['no recorded checkpoint',{%$data,workspace_revision=>undef},$resume,$verified,$workspace],
    ['different owner',$data,$resume,$verified,{%$workspace,owner=>'other'}],
    ['removed workspace',$data,$resume,$verified,{%$workspace,state=>'removed'}],
    ['missing workspace',$data,$resume,$verified,undef],
    ['investigator mismatch',$data,finding('resume',checkpoint=>'B'),$verified,$workspace],
    ['verifier mismatch',$data,$resume,{%$verified,checkpoint=>'B'},$workspace],
    ['unsettled attempt',{%$data,failure=>{settled=>0}},$resume,$verified,$workspace],
    ['no verifier',$data,$resume,undef,$workspace],
    ['different verification',$data,$resume,{verified=>'retry'},$workspace],
) {
    my ($label,@args) = @$case;
    is(decide(@args)->{operation},'block',$label);
}
my $done = finding('completed',result=>'untrusted');
my $proof = {verified=>'completed',result=>{outcome=>'ok',refs=>{report=>'independent'}}};
my $result = decide($data,$done,$proof,$workspace);
is_deeply($result,{operation=>'complete',result=>{outcome=>'ok',refs=>{report=>'independent',candidate=>'A'},
    role_bundle_digest=>'role'}},'verifier result, checkpoint and role are bound independently');
ok(!exists $proof->{result}{refs}{candidate},'verifier evidence remains unchanged');
for my $refs ({},{report=>'ok',candidate=>'B'}) {
    is(decide($data,$done,{verified=>'completed',result=>{outcome=>'ok',refs=>$refs}},$workspace)->{operation},
        'block','missing required ref or wrong candidate blocks completion');
}
is(decide($data,$done,$proof,{%$workspace,owner=>'other'})->{operation},'block','cannot consume another writer checkpoint');
is(decide($data,finding('retry'),undef,$workspace)->{operation},'block','no retry on claim alone');
is(decide($data,finding('retry'),{verified=>'retry'},$workspace)->{operation},'retry','verified retry');
my $effect = {%$data,effect=>{target=>'dest',candidate=>'A'}};
my $receipt = {state=>'present',target=>'dest',candidate=>'A',release=>'release'};
for my $case ([$receipt,'effect'],[{%$receipt,candidate=>'B'},'block'],[{state=>'unknown'},'block'],
    [{state=>'conflict'},'block'],[{state=>'absent'},'retry']) {
    is(WorkflowRecovery::disposition($effect,$done,{observation=>$case->[0],verification=>$proof})->{operation},
        $case->[1],'destination observation controls effect recovery');
}
my $git = {%$data,publication=>{candidate=>'A'}};
is(WorkflowRecovery::disposition($git,$done,{observation=>{state=>'unknown'},verification=>$proof})->{operation},
    'block','verifier cannot replace Git observation');
is(WorkflowRecovery::disposition($git,$done,{observation=>{state=>'present',result=>{outcome=>'integrated'}}})->{operation},
    'publication','observed publication wins');
my $ask = finding('decision',question=>'Evidence?');
my $request = decide({%$effect,reserved=>1},$ask,undef,undef);
ok($request->{standalone} && !exists $request->{request}{choices},'reserved visit cannot advance on an operator answer');
is($request->{request}{subject},'original','operator inspects the original attempt');
is_deeply(decide($data,$ask,undef,undef)->{request}{choices},['accept'],'free visit keeps policy choices');
done_testing();
