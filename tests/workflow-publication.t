#!/usr/bin/env perl
use strict;
use warnings;
use FindBin;
use lib "$FindBin::Bin/../lib";
use Test::More;
use WorkflowPublication ();
use Digest::SHA qw(sha256_hex);

my $edges = [{name=>'release',requires=>[qw(candidate release)]},
    {name=>'land',requires=>[qw(candidate integrated_commit target_revision verification)]}];
is_deeply(WorkflowPublication::requirements({published=>'release'},'published',$edges),
    [qw(candidate release)],'effect receipt satisfies the release edge');
is_deeply(WorkflowPublication::requirements({integrated=>'land'},'integrated',$edges),
    $edges->[1]{requires},'Git receipt includes the observed target revision');
is_deeply(WorkflowPublication::requirements({published=>undef},'published',[]),[],'retained receipt needs no edge');
for my $name ('release','unknown') {
    eval { WorkflowPublication::requirements({integrated=>$name},'integrated',$edges) };
    like($@,qr/Publication outcome cannot advance/,"Git cannot satisfy $name");
}

my $data = {launch_id=>'op',instance=>'flow',sequence=>4,policy_digest=>'pin',outcomes=>{published=>'release'},
    refs=>{candidate=>'C',work=>'W',draft=>'Body',title=>'Title'},work=>{ref=>'W'}};
my $cfg = {target=>'T',adapter=>'adapter',digest=>'digest',inputs=>{body=>'draft'},
    optional_inputs=>{name=>'title',absent=>'missing'}};
my $approval = [{operation_id=>'approve',refs=>{candidate=>'C'}}];
my $intent = WorkflowPublication::effect($cfg,$data,{},$approval);
is_deeply($intent,{%$cfg,inputs=>{body=>'Body',name=>'Title'},basis=>['approve'],policy=>'pin',
    operation_id=>'op',instance=>'flow',visit=>4,candidate=>'C',precondition=>'absent_or_same'},
    'effect captures operation identity, policy, evidence and resolved inputs');
is($cfg->{inputs}{body},'draft','binding leaves policy intact');
eval { WorkflowPublication::effect($cfg,$data,{},[{refs=>{}}]) };
like($@,qr/incoming transition/,'older candidate cannot stand in for approval');
eval { WorkflowPublication::effect({%$cfg,inputs=>{body=>'missing'}},$data,{},$approval) };
like($@,qr/Missing effect input/,'required input cannot be omitted');
eval { WorkflowPublication::effect({%$cfg,optional_inputs=>{body=>'title'}},$data,{},$approval) };
like($@,qr/Duplicate effect input/,'optional input cannot replace a required binding');
my $digest = 'sha256:'.sha256_hex('Body');
my $checked = {%$cfg,approved_input=>'body',inputs=>{body=>'draft',title=>'initial.title'},
    optional_inputs=>{other=>'initial.work'}};
my $approved = {%$data,refs=>{%{$data->{refs}},candidate=>$digest}};
my $edge = [{operation_id=>'sign',refs=>{candidate=>$digest}}];
my $decision = {id=>'ok',kind=>'transition',status=>'resolved',instance=>'flow',visit=>3,operation_id=>'sign',
    request=>{preview=>'Body',subject=>$digest,choices=>[{id=>'publish',bind_subject=>'candidate'},{id=>'reject'}]},
    response=>{choice=>'publish',subject=>$digest}};
my $bound = WorkflowPublication::effect($checked,$approved,{title=>'Original'},$edge,[$decision]);
is($bound->{approval},'ok','effect pins approval of the preview');
is_deeply($bound->{inputs},{body=>'Body',title=>'Original'},'initial bindings cannot be overridden by later values');
for my $delta ({instance=>'other'},{visit=>1},{operation_id=>'replayed'},{status=>'open'},{kind=>'recovery'},
        {request=>{%{$decision->{request}},preview=>'Other'}},{response=>{choice=>'reject',subject=>$digest}},
        {response=>{choice=>'publish',subject=>'different'}}) {
    eval { WorkflowPublication::effect($checked,$approved,{title=>'Original'},$edge,[{%$decision,%$delta}]) };
    like($@,qr/requires operator approval/,'only the matching resolved decision can authorize the effect');
}
eval { WorkflowPublication::effect($checked,$approved,{title=>'Original'},$edge,[]) };
like($@,qr/requires operator approval/,'a plain transition cannot stand in for the decision');
my $altered = {%$approved,refs=>{%{$approved->{refs}},draft=>'Changed'}};
eval { WorkflowPublication::effect($checked,$altered,{title=>'Original'},$edge,[$decision]) };
like($@,qr/differs from reviewed candidate/,'approved input cannot change after review');
my $receipt = {state=>'present',target=>'T',candidate=>'C',release=>'R'};
ok(WorkflowPublication::effect_matches($intent,$receipt),'exact receipt reconciles');
for my $field (qw(state target candidate release)) {
    ok(!WorkflowPublication::effect_matches($intent,{%$receipt,$field=>''}),"missing $field cannot reconcile");
}

my $test = {source=>'testing',destination=>'reviewing',operation_id=>'test',refs=>{candidate=>'C',report=>'R'}};
my $review = {source=>'reviewing',destination=>'integrating',operation_id=>'review',refs=>{candidate=>'C',verdict=>'V'}};
my $retry = {source=>'integrating',destination=>'integrating',refs=>{candidate=>'C'}};
my $basis = WorkflowPublication::evidence([$test,$review,$retry,$retry],'C');
is_deeply($basis,{edges=>[$test,$review],verification=>'R'},'repeated retry keeps the original evidence');
eval { WorkflowPublication::evidence([$test,$review,{%$retry,refs=>{candidate=>'other'}},$retry],'C') };
like($@,qr/test and review evidence/,'retry cannot cross a candidate change');
my $records = {test=>{work=>{ref=>'W'},result=>{refs=>{candidate=>'C'}},evidence=>'E'},
    review=>{decision=>{subject=>'C',work=>'W'}}};
sub publish {
    return WorkflowPublication::git_intent('refs/heads/main',$data,{publication_base=>'base'},$basis,$_[0],$_[1]);
}
is_deeply(publish($records,'base'),{ref=>'refs/heads/main',expected=>'base',candidate=>'C',verification=>'R',
    basis=>[qw(test review)]},'legacy test evidence and current decision bind to the same Work');
eval { publish($records,'changed') };
like($@,qr/planning snapshot/,'changed target invalidates admission');
eval { publish({%$records,test=>{}},'base') };
like($@,qr/recorded evidence/,'Work requires a retained record');
eval { publish({%$records,review=>{decision=>{subject=>'C',work=>'other'}}},'base') };
like($@,qr/different subject or work/,'same candidate cannot transfer approval across Work');

my $proof = {expected=>3,name=>'authorize',operation_id=>'probe',refs=>{candidate=>'C',observation=>'O'}};
my $custom = WorkflowPublication::evidence([$proof],'C','observation');
my $record = {sequence=>3,edge=>'authorize',decision=>{subject=>'C',work=>'W',policy=>'pin'},result=>{refs=>$proof->{refs}}};
sub direct {
    WorkflowPublication::git_intent('refs/heads/main',{%$data,policy_digest=>'pin'},{},$custom,{probe=>$_[0]},'base');
}
is_deeply(direct($record)->{basis},['probe'],'project-selected evidence cites its producing action');
for my $bad ({},{%$record,sequence=>1},{%$record,edge=>'disputed'},{%$record,result=>{refs=>{observation=>'changed'}}},
        {%$record,decision=>{%{$record->{decision}},policy=>'other'}}) {
    eval { direct($bad) };
    like($@,qr/recorded result/,'missing or mismatched decision cannot authorize a write');
}
eval { direct({%$record,decision=>{%{$record->{decision}},work=>'older'}}) };
like($@,qr/different subject or work/,'project evidence stays bound to the producing Work revision');
for my $refs ({candidate=>'C'},{candidate=>'other',observation=>'O'}) {
    eval { WorkflowPublication::evidence([$proof,{refs=>$refs}],'C','observation') };
    like($@,qr/incoming transition/,'cannot borrow earlier verification or cross candidates');
}
eval { WorkflowPublication::evidence([$test,{%$review,refs=>{candidate=>'C'}}],'C') };
like($@,qr/test and review evidence/,'conventional names cannot replace the verdict');
done_testing();
