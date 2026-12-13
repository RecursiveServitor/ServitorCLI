#!/usr/bin/env perl
use strict;
use warnings;
use FindBin;
use lib "$FindBin::Bin/../lib";
use Test::More;
use WorkflowResult ();
use ExecutionResult ();
use ProjectWorkflows ();

my $work = ProjectWorkflows::artifact('builtin:telos-delivery')->{children}{work};
my $stage = $work->{policy}{states}{diagnosing};
for my $invalid ({include_history=>0},{recovery=>{read_only=>0}}) {
    eval { WorkflowResult::validate_stage({%$stage,%$invalid}) };
    like($@,qr/read-only scheduled provider and history/,'diagnosis requires history and read-only dispatch');
}
eval { WorkflowResult::validate_stage({decision=>{preview_refs=>['option'],preview=>'stale'}}) };
like($@,qr/exclusive list/,'ambiguous decision preview rejected');
my @edges = grep { $_->{from} eq 'diagnosing' } @{$work->{definition}{transitions}};
sub prepare {
    my (@history) = @_;
    my $d = {history=>\@history,refs=>{candidate=>'original'},outcomes=>$stage->{outcomes},
        result_interpreters=>$stage->{result_interpreters}};
    WorkflowResult::bind_context($d,undef,undef,{});
    (undef,$d->{result_contract}) = ExecutionResult::contracts(\@edges,$d->{outcomes});
    return $d;
}
my $d = prepare();
is($d->{verification}{intent}{status},'unavailable','no invented interview');
my $refs={candidate=>'original',question=>'Which goal?',precedence=>'Neither takes priority',
    first=>'Short loses detail',second=>'Long takes time'};
sub disposition {
    my ($input,$outcome,$fields) = @_;
    return WorkflowResult::interpret({}, {%$input,result=>{outcome=>$outcome,refs=>$fields}});
}
is(disposition($d,'tradeoff',$refs)->{edge},'tradeoff','distinct alternatives permit a question');
for my $invalid ({candidate=>'other'},{second=>$refs->{first}},{precedence=>' '},{preference=>'fabricated'}) {
    ok(disposition($d,'tradeoff',{%$refs,%$invalid})->{verification_error},'invalid result cannot choose a transition');
}
my $limit = disposition($d,'limit',{candidate=>'original',reason=>'No grant to access service'});
is($limit->{edge},'limit','missing permission can settle without asking for a preference');
is((grep { $_->{name} eq 'limit' } @edges)[0]{to},'cancelled','limit releases the slot');
for my $edge (@edges) {
    isnt($edge->{to},'implementing','diagnosis cannot grant write authority');
}
my $repeat = prepare(map { +{name=>$_,refs=>{candidate=>'original'}} } qw(investigate tradeoff));
is_deeply([sort keys %{$repeat->{result_contract}}],[qw(executor_error limit permission)],
    'history bounds retries and questions after restart');
ok(disposition($repeat,'tradeoff',$refs)->{verification_error},'stale question cannot bypass the contract');
my $fresh = prepare({name=>'infer',refs=>{candidate=>'old'}});
ok($fresh->{outcomes}{investigate},'different candidate receives its own budget');
my $decision = $work->{policy}{states}{preference}{decision};
eval { WorkflowResult::decision_request($decision,$refs,{},{}); };
like($@,qr/Missing incoming preview/,'a previous visit cannot supply missing alternatives');

my $candidate = 'verification.candidate.v1';
my $custom = {%$stage,
    outcomes=>{investigate=>'inspect',infer=>'proceed',sample=>'measure'},
    result_interpreters=>{map { $_=>$candidate } qw(investigate infer sample)}};
WorkflowResult::validate_stage($custom);
my $open = {refs=>{candidate=>'original'},history=>$repeat->{history},
    outcomes=>$custom->{outcomes},result_interpreters=>$custom->{result_interpreters}};
WorkflowResult::bind_context($open,undef,undef,{});
is_deeply($open->{verification},$repeat->{verification},'same intent evidence with either policy');
is_deeply([sort keys %{$open->{outcomes}}],[qw(infer investigate sample)],
    'earlier investigation leaves all project choices available');
my @custom_edges = map { +{name=>$_,requires=>[qw(candidate observation)]} } qw(inspect proceed measure);
(undef,$open->{result_contract}) = ExecutionResult::contracts(\@custom_edges,$open->{outcomes});
my $observation = {candidate=>'original',observation=>'new measurement'};
is(disposition($open,'sample',$observation)->{edge},'measure','project chooses outcome and evidence names');
is(disposition($open,'infer',$observation)->{edge},'proceed','project chooses what inference requires');
for my $invalid ({candidate=>'replacement'},{observation=>''},{grant=>'write'}) {
    ok(disposition($open,'sample',{%$observation,%$invalid})->{verification_error},
        'project result still identifies the same candidate and declared references');
}
for my $invalid ({include_history=>0},{recovery=>{read_only=>0}}) {
    eval { WorkflowResult::validate_stage({%$custom,%$invalid}) };
    like($@,qr/read-only scheduled provider and history/,'discretion preserves read-only history contract');
}
eval { WorkflowResult::validate_stage({%$custom,result_interpreters=>{
    %{$custom->{result_interpreters}},investigate=>'verification.v1'}}) };
like($@,qr/Conflicting verification contexts/,'one consistent set of choices before dispatch');
done_testing();
