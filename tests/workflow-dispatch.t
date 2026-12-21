#!/usr/bin/env perl
use strict;
use warnings;
use FindBin;
use lib "$FindBin::Bin/../lib";
use Test::More;
use JSON::PP;
use WorkflowDispatch ();

my $stage = {provider=>'default',provider_ref=>'selected'};
my $initial = {base_commit=>'initial',selected=>'pinned'};
my $refs = {base_commit=>'merged',source=>'project',checkpoint=>'saved'};
my $config = {source_ref=>'source',revision_ref=>'checkpoint',provider=>'git'};
my $history = [
    {name=>'resume_delivery',refs=>{retry_providers=>'{"planning":"old"}'}},
    {name=>'resume_delivery',refs=>{retry_providers=>encode_json({
        planning=>'planner',implementation=>'builder',testing=>'tester',review=>'reviewer'})}},
    {name=>'resume_delivery',refs=>{}},
];
sub unexpected { die "Unexpected batch lookup\n" }
sub workspace {
    my ($plan) = @_;
    my ($cfg,$revision) = WorkflowDispatch::workspace($plan,$config,$initial,$refs);
    return [$cfg->{source},$revision,$cfg->{provider}];
}

my $batch = {definition=>$Actualization::parent,state=>'planning',refs=>$initial};
my $plan = WorkflowDispatch::plan($batch,$stage,$history,\&unexpected);
is($plan->{provider},'planner','planning reuses latest explicit override in observed batch history');
is($plan->{publication_base},'initial','publication remains bound to planning snapshot');
is_deeply(workspace($plan),['merged',undef,'git'],'batch uses current visit base without project checkpoint');

my $dispute = [{name=>'recheck_dispute'}];
for my $state (qw(testing reviewing)) {
    my $visit = {state=>$state,definition=>'copy',refs=>{delivery_role=>'batch'}};
    ok(WorkflowDispatch::plan($visit,$stage,$dispute,\&unexpected)->{fresh_session},"fresh $state on dispute");
    ok(!WorkflowDispatch::plan($visit,$stage,[],\&unexpected)->{fresh_session},"ordinary $state may resume");
    ok(!WorkflowDispatch::plan({%$visit,refs=>{}},$stage,$dispute,\&unexpected)->{fresh_session},
        'unrelated workflow can reuse the edge name');
}

my $child = {definition=>$Actualization::child,state=>'implementing',refs=>{%$initial,parent=>'batch'}};
my @reads;
for my $case ([implementing=>'builder'],[testing=>'tester'],[reviewing=>'reviewer']) {
    my $dispatch = WorkflowDispatch::plan({%$child,state=>$case->[0]},$stage,[],sub { push @reads,$_[0]; return $history });
    is($dispatch->{provider},$case->[1],"retry provider for $case->[0]");
    ok($dispatch->{scheduled} && $dispatch->{verify_candidate_tree} && !exists $dispatch->{publication_base},
        'child verifies candidates without batch publication constraint');
}
is_deeply(\@reads,[('batch') x 3],'one batch history read per legacy child dispatch');
for my $key (qw(executor effect publish_ref)) {
    my $direct = WorkflowDispatch::plan($child,{%$stage,$key=>'direct'},[],\&unexpected);
    ok(!$direct->{scheduled} && $direct->{provider} eq 'pinned',"$key skips scheduled overrides");
}
my $admitted = {%$child,refs=>{%{$child->{refs}},admission=>'approved'}};
is(WorkflowDispatch::plan($admitted,$stage,[],\&unexpected)->{provider},'pinned','admitted delivery keeps original selection');
my $copy = {%$child,definition=>'custom',refs=>{%{$child->{refs}},delivery_role=>'work'}};
my $renamed = WorkflowDispatch::plan($copy,$stage,[],\&unexpected);
is($renamed->{provider},'pinned','project delivery cannot inherit legacy overrides');
ok($renamed->{verify_candidate_tree},'delivery role still requires candidate verification');
is_deeply(workspace($renamed),['merged',undef,'git'],'renamed work uses visit base');
my $single = WorkflowDispatch::plan({%$batch,definition=>$TelosDelivery::definition},$stage,[],\&unexpected);
is_deeply(workspace($single),['initial',undef,'git'],'standalone implementation uses initial base');
my $other = WorkflowDispatch::plan({definition=>'other',refs=>{}},$stage,[],\&unexpected);
is($other->{provider},'default','missing provider input retains stage default');
ok(!$other->{verify_candidate_tree},'ordinary workflow has no delivery constraint');
is_deeply(workspace($other),['project','saved','git'],'ordinary workflow resolves both project inputs');
ok(!exists $config->{source},'resolving inputs leaves configuration unchanged');
for my $missing (qw(source checkpoint)) {
    my %partial = %$refs;
    delete $partial{$missing};
    eval { WorkflowDispatch::workspace($other,$config,$initial,\%partial) };
    like($@,qr/Missing workspace $missing reference/,"missing $missing cannot silently reset workspace");
}
eval { WorkflowDispatch::plan($child,$stage,[],sub { return [$history->[0]] }) };
like($@,qr/Missing retry provider for implementation/,'incomplete retry binding cannot silently fall back');

my $visit = {visit=>'build',provider=>'p',refs=>{work=>'w1',candidate=>'c1'}};
sub prior {
    my ($seq,%overrides) = @_;
    return {sequence=>$seq,data=>{visit=>'build',provider=>'p',refs=>{work=>'w1'},
        attempt_id=>"attempt-$seq",result=>{refs=>{candidate=>'c1'}},%overrides}};
}
my $role = {digest=>'worker'};
my @history = (prior(3),prior(1),prior(4,actual_provider=>'fallback'),prior(2));
is(WorkflowDispatch::source_attempt($visit,\@history),'attempt-3','latest compatible visit wins regardless of row order');
is(WorkflowDispatch::source_attempt({%$visit,provider=>'fallback'},\@history),'attempt-4',
    'actual provider determines session identity after fallback');
for my $case (
    ['different provider',provider=>'other'],
    ['different visit',visit=>'review'],
    ['different work',refs=>{work=>'w2'}],
    ['different candidate',result=>{refs=>{candidate=>'c2'}}],
    ['no attempt',attempt_id=>undef],
    ['recovered result',recovered_by=>{attempt=>'investigation'}],
    ['prior role only',role_binding=>$role],
) {
    my ($label,%change) = @$case;
    ok(!WorkflowDispatch::source_attempt($visit,[prior(1,%change)]),"$label cannot supply the source");
}
ok(!WorkflowDispatch::source_attempt($visit,[prior(1),prior(2,delivery_check=>{},failure=>{settled=>1})]),
    'an interrupted check starts fresh even after a previous compatible session');
ok(!WorkflowDispatch::source_attempt({%$visit,sequence=>3},[prior(1),prior(2,
    actual_provider=>'fallback',delivery_receipt=>{timeout=>{retry_limit=>1,disposition=>'repeat'}})]),
    'explicit timeout repeat starts fresh even after a fallback provider');
my $bound = {%$visit,role_binding=>$role};
ok(!WorkflowDispatch::source_attempt($bound,[prior(1)]),'new role cannot resume an unbound session');
ok(!WorkflowDispatch::source_attempt($bound,[prior(1,role_binding=>{digest=>'other'})]),'role changes require fresh context');
is(WorkflowDispatch::source_attempt($bound,[prior(1,role_binding=>$role)]),'attempt-1','same role can resume');
my $retry = {%$bound,source_attempt=>'attempt-1'};
WorkflowDispatch::replace_provider($retry,'p');
is($retry->{source_attempt},'attempt-1','same provider keeps continuation');
WorkflowDispatch::replace_provider($retry,'replacement');
is($retry->{provider},'replacement','retry adopts the new provider');
ok(!exists $retry->{source_attempt},'provider change drops stale continuation');
my $route = {profile=>'developer',provider=>'p',model=>'base',effort=>'low'};
my $profiled = {%$visit,executor_route=>$route};
is(WorkflowDispatch::source_attempt($profiled,[prior(1,executor_route=>{%$route})]),
    'attempt-1','identical pinned route can resume');
for my $different (undef,{%$route,profile=>'reviewer'},{%$route,model=>'new'},{%$route,effort=>'high'}) {
    ok(!WorkflowDispatch::source_attempt($profiled,[prior(1,executor_route=>$different)]),
        'route settings participate in session identity');
}
my $moved = {%$profiled,launch_id=>'old',source_attempt=>'attempt-1',queue_id=>'item',queue_operation_id=>'settle',
    replacement=>{from=>'old',to=>'new',provider=>'q'}};
WorkflowDispatch::reassign($moved,'unused');
is_deeply($moved->{reassignments}[0]{previous_route},$route,'preserve prior profile on reassignment');
ok(!exists($moved->{executor_route}) && !exists($moved->{source_attempt}),
    'a different provider cannot inherit profile settings or session');
is($moved->{queue_operation_id},'settle','reassignment keeps the settlement for the same item');
WorkflowDispatch::restart($moved,'retry','q');
ok(!exists($moved->{queue_operation_id}),'a new submission gets a separate settlement');
is($moved->{previous_attempts}[0]{queue_operation_id},'settle','retired settlement is traceable');
done_testing();
