#!/usr/bin/env perl
use strict;
use warnings;
use File::Temp qw(tempdir);
use FindBin;
use lib "$FindBin::Bin/../lib";
use JSON::PP;
use Test::More;

my $tmp = tempdir(CLEANUP=>1);
END { chdir '/' }
chdir $tmp or die $!;
local $ENV{XDG_STATE_HOME} = $tmp;
delete @ENV{grep { /^SERVITOR_/ } keys %ENV};
require DeliveryEvidence;
require WorkflowResult;
require ProjectDeliveries;

open my $input,'>','content' or die $!;
print {$input} "A document\n";
close $input or die $!;
open STDIN,'<','content' or die $!;
open my $stored,'-|',"$FindBin::Bin/../bin/servitor",qw(executor put) or die $!;
my $candidate = decode_json(<$stored>)->{ref};
close $stored or die $!;
my $spec = 'telos:spec:field:2';
my $stage = {executor_profile=>'default',include_history=>JSON::PP::true,recovery=>{read_only=>JSON::PP::true},
    outcomes=>{verified=>'close',incomplete=>'repeat',repair=>'return',unresolved=>'end'},
    delivery_check=>{kind=>'artifact',obligations=>[qw(a b)],followups=>1}};
ok(eval { WorkflowResult::validate_stage($stage); 1 },'valid declaration');
{
    my $timed = {%$stage,project_attempt_timeout_seconds=>30};
    is(DeliveryEvidence::effective_check($timed)->{attempt_timeout_seconds},30,'eligible visit inherits limit');
    is_deeply(DeliveryEvidence::effective_check($timed,{id=>'task'}),$stage->{delivery_check},
        'task workspace does not inherit a deadline');
    my $verifier = {%$timed,recovery=>{%{$stage->{recovery}},verify=>'local'}};
    is_deeply(DeliveryEvidence::effective_check($verifier),$stage->{delivery_check},
        'existing recovery verifier keeps its policy');
    ok(!exists $stage->{delivery_check}{attempt_timeout_seconds},'binding never mutates the original rule');
    local $timed->{delivery_check}{attempt_timeout_seconds} = 10;
    eval { DeliveryEvidence::effective_check($timed,{id=>'task'}) };
    like($@,qr/task workspace/,'explicit incompatible limit still rejected');
}
for my $mutate (
    sub { $_[0]{delivery_check}{kind}='path' },
    sub { $_[0]{delivery_check}{obligations}=['a','a'] },
    sub { $_[0]{delivery_check}{obligations}=[] },
    sub { $_[0]{delivery_check}{followups}=-1 },
    sub { $_[0]{delivery_check}{target}='main' },
    sub { $_[0]{outcomes}{unresolved}='close' },
    sub { delete $_[0]{outcomes}{incomplete} },
    sub { delete $_[0]{recovery} },
    sub { delete $_[0]{include_history} },
) {
    my $copy = decode_json(encode_json($stage));
    $mutate->($copy);
    eval { WorkflowResult::validate_stage($copy) };
    ok($@,'invalid declaration rejected');
}
for my $value (0, -1, 0.1, '30', undef, JSON::PP::true, [], {}) {
    my $copy = decode_json(encode_json($stage));
    $copy->{delivery_check}{attempt_timeout_seconds} = $value;
    eval { WorkflowResult::validate_stage($copy) };
    like($@,qr/attempt_timeout_seconds/,'reject invalid attempt limit');
}
my $prior = {source=>'compose',operation_id=>'source',refs=>{candidate=>$candidate}};
my $data = {%$stage,visit=>'inspect',history=>[$prior],initial_refs=>{spec=>$spec,approval=>'approved',
    publication=>'issued',publisher=>'author'},refs=>{spec=>'forged',candidate=>'older'}};
my $pass = {obligations=>['a','b'],outcome=>'pass',detail=>'Compared the sections to the outline.'};
my $good = {version=>1,spec=>$spec,candidate=>$candidate,observations=>[$pass]};
sub assess {
    my ($report,%extra) = @_;
    my $result = {outcome=>'verified',refs=>{verification=>ref($report) ? encode_json($report) : $report,%extra}};
    return WorkflowResult::interpret({}, {%$data,result=>$result});
}
my $out = assess($good,delivery=>'forge',spec=>'other');
is($out->{edge},'close','complete check succeeds');
is($out->{delivery_receipt}{spec},$spec,'source revision wins');
is($out->{delivery_receipt}{candidate},$candidate,'bind only the incoming candidate');
is($out->{delivery_receipt}{basis},'source','producing visit recorded');
ok(!exists $out->{result}{refs}{spec},'extra verifier fields do not propagate');
for my $invalid ('{',{}, {%$good,spec=>'telos:spec:field:1'}, {%$good,candidate=>'older'},
    {%$good,observations=>[]}, {%$good,observations=>[{%$pass,obligations=>['a']}]},
    {%$good,observations=>[$pass,{%$pass,outcome=>'inconclusive'}]},
    {%$good,observations=>[$pass,{%$pass,detail=>' '}]}) {
    is(assess($invalid)->{edge},'repeat','missing or stale evidence requires another observation');
}
is(assess($good,candidate=>'other')->{edge},'repeat','conflicting subject rejected');
my $fail = {%$good,observations=>[$pass,{%$pass,outcome=>'fail'}]};
is(assess($fail)->{edge},'return','failed sibling outweighs pass');
unshift @{$data->{history}},{source=>'inspect',name=>'return',refs=>{candidate=>'original'}};
is(assess($fail)->{edge},'end','repair limit applies across candidates');
is(assess($good)->{edge},'close','successful check still accepted at the limit');
{
    local $data->{history} = [$prior];
    local $data->{initial_refs}{contracts} = encode_json({entities=>[
        {id=>'ledger',revision=>3,depends_on=>[]},
        {id=>'report',revision=>2,depends_on=>['ledger']},
        {id=>'theme',revision=>1,depends_on=>[]}]});
    my $report = {%$good,observations=>[{%$pass,entities=>['report'],pins=>[]}]};
    ok(!exists assess($report)->{delivery_receipt}{coverage},'old policies cannot silently claim coverage');
    local $data->{delivery_check}{contract_coverage} = 'observations';
    ok(eval { WorkflowResult::validate_stage($data); 1 },'configurable observation coverage');
    is(assess($good)->{edge},'repeat','require an explicit scope for each observation');
    for my $bad (['unknown'],['theme','theme'],undef,'report') {
        is(assess({%$good,observations=>[{%$pass,entities=>$bad}]})->{edge},'repeat','invalid scope is incomplete');
    }
    is(assess($fail)->{edge},'return','missing links cannot suppress a failed check');
    my $links = assess($report)->{delivery_receipt}{coverage};
    is_deeply($links,[{index=>0,obligations=>[qw(a b)],entities=>['report'],pins=>[
        {id=>'ledger',relation=>'dependency',revision=>3},{id=>'report',relation=>'direct',revision=>2}]}],
        'controller derives direct and supporting contracts, ignoring supplied pins');
    $data->{delivery_check}{contract_coverage} = 'complete';
    like(assess($report)->{delivery_receipt}{gap},qr/ledger, theme/,'indirect references do not establish direct coverage');
    my $complete = {%$report,observations=>[@{$report->{observations}},{%$pass,entities=>['ledger','theme']}]};
    is(assess($complete)->{edge},'close','combine the explicit findings for one delivery');
    local $data->{initial_refs}{work_request} = encode_json({entities=>['report']});
    local $data->{initial_refs}{requested_work} = 'telos:work:first:1';
    is(assess($complete)->{edge},'repeat','same Spec and candidate cannot substitute for Work evidence');
    $report->{requested_work} = 'telos:work:first:1';
    $report->{work_digest} = DeliveryEvidence::work_digest('{"entities":["report"],"criteria":"old"}');
    is(assess($report)->{edge},'repeat','different request digest requires a new check');
    $report->{work_digest} = DeliveryEvidence::work_digest($data->{initial_refs}{work_request});
    is(assess({%$report,requested_work=>'telos:work:other:1'})->{edge},'repeat','other Work rejected');
    is(assess($report)->{edge},'close','scoped Work requires only its own direct commitments');
    $data->{delivery_check}{contract_coverage} = 'anything';
    eval { WorkflowResult::validate_stage($data) };
    like($@,qr/Invalid contract coverage/,'invalid workflow policy rejected');
}
{
    require StructuredResult;
    local $data->{initial_refs}{contracts} = encode_json({entities=>[
        {id=>'report',revision=>2,depends_on=>[]},{id=>'ledger',revision=>1,depends_on=>[]}]});
    local $data->{delivery_check}{contract_coverage} = 'complete';
    local $data->{initial_refs}{work_request} = encode_json({entities=>['report','ledger']});
    local $data->{initial_refs}{requested_work} = 'telos:work:first:1';
    my $ok = {%$pass,entities=>['ledger'],pins=>[{revision=>12}]};
    my $bad = {%$pass,entities=>['report'],outcome=>'fail',detail=>'Totals disagree.'};
    my $mixed = {%$good,requested_work=>$data->{initial_refs}{requested_work},
        work_digest=>DeliveryEvidence::work_digest($data->{initial_refs}{work_request}),
        observations=>[$ok,$bad]};
    my $explicit = sub {
        my ($outcome,$report) = @_;
        my $extra = defined $report ? [{key=>'verification',value=>encode_json($report)}] : [];
        my $wire = {result=>{$outcome=>{refs=>{gap=>'Totals need checking.'},extra_refs=>$extra}}};
        my $result = StructuredResult::decode_result({$outcome=>['gap']},$wire);
        return WorkflowResult::interpret({}, {%$data,history=>[$prior],result=>$result});
    };
    for my $choice (qw(unresolved repair incomplete)) {
        my $answer = $explicit->($choice,$mixed);
        my $receipt = $answer->{delivery_receipt};
        is($receipt->{status},$choice,"preserve the verifier's $choice route");
        is($receipt->{gap},'Totals need checking.','keep the original diagnostic');
        is($receipt->{coverage}[0]{pins}[0]{revision},1,'derive the passing scope from the bound publication');
        is($receipt->{observations}[1]{detail},'Totals disagree.','keep independent failure detail');
        ok(!exists $answer->{result}{refs}{verification},'failed report cannot supply a success reference');
    }
    my $stopped = assess($mixed);
    is($stopped->{edge},'end','failure overrides a claimed pass when retries are exhausted');
    is_deeply([map { $_->{outcome} } @{$stopped->{delivery_receipt}{observations}}],[qw(pass fail)],
        'exhaustion preserves the final findings');
    my $unknown = $explicit->('incomplete',{%$mixed,observations=>[$ok,{%$bad,outcome=>'inconclusive'}]});
    is($unknown->{delivery_receipt}{observations}[1]{outcome},'inconclusive','inconclusive stays distinct');
    for my $invalid (undef,{%$mixed,spec=>'other'},{%$mixed,candidate=>'other'},
        {%$mixed,requested_work=>'telos:work:first:2'},{%$mixed,work_digest=>'old'},
        {%$mixed,observations=>[$ok,{%$bad,detail=>' '}]},
        {%$mixed,observations=>[$ok,{%$bad,entities=>['invented']}]},
        {%$mixed,observations=>[$ok,{%$bad,outcome=>'pass'}]}) {
        my $receipt = $explicit->('unresolved',$invalid)->{delivery_receipt};
        is($receipt->{status},'unresolved','invalid or absent optional evidence cannot reopen the workflow');
        ok(!exists($receipt->{observations}) && !exists($receipt->{coverage}),'no credit from unbound or contradictory evidence');
    }
    is(assess({%$mixed,observations=>[$bad,{%$ok,detail=>' '}] })->{edge},'end',
        'malformed evidence cannot conceal an explicit failure');
}
my $safe = {delivery_check=>$data->{delivery_check},recovery_policy=>{read_only=>1},attempt_id=>'one'};
my $lost = {%$safe,scheduled=>1,run_id=>'original'};
ok(WorkflowRecovery::can_retest($lost,sub { $_[0]{run_id} eq 'original' }),
    'explicit Retry can retest a read-only check after the original launch settles');
ok(!WorkflowRecovery::can_retest($lost,sub { 0 }),'live or uncertain launch cannot be replayed');
for my $key (qw(task effect publication)) {
    ok(!WorkflowRecovery::can_retest({%$lost,$key=>1},sub { 1 }),"no replay for $key");
}
for my $key (qw(scheduled run_id delivery_check recovery_policy)) {
    ok(!WorkflowRecovery::can_retest({%$lost,$key=>undef},sub { 1 }),"requires $key");
}
ok(!WorkflowRecovery::can_retest({%$lost,recovery_policy=>{read_only=>1,verify=>'check'}},sub { 1 }),
    'preserve an explicit verification policy');
ok(WorkflowRecovery::missing_verification($safe,1,'bad result'),'settled check can be repeated');
ok(!WorkflowRecovery::missing_verification($safe,0,'lost'),'unknown admission is not replayed');
ok(!WorkflowRecovery::missing_verification($safe,1,'stopped','stopped'),'explicit stop is respected');
ok(!WorkflowRecovery::missing_verification({%$safe,task=>'T'},1,'failed'),'workspace recovery left intact');
ok(!WorkflowRecovery::missing_verification({%$safe,recovery_policy=>{}},1,'failed'),'no automatic writable replay');
my $child = {id=>'work',terminal=>1,outcome=>'succeeded',state=>'done',sequence=>3};
is(ProjectDeliveries::member($child,{},[],undef)->{status},'incomplete','unverified terminal success is insufficient');
is(ProjectDeliveries::member($child,{},[{%{$out->{delivery_receipt}},sequence=>2}],undef)->{status},
    'incomplete','a previous successful check cannot verify a later unrelated transition');
done_testing;
