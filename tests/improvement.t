#!/usr/bin/env perl
use strict;
use warnings;
use FindBin;
use lib "$FindBin::Bin/../lib";
use Test::More;
use JSON::PP;
use ProjectDeliveries ();
use WorkflowCatalog ();
use WorkflowSelection ();
use SubscriptionSources ();

my $root = "$FindBin::Bin/..";
my $grant = {executor_profiles=>['default']};
my $prior = {artifact=>ProjectWorkflows::read_artifact('builtin:improvement',$root)};
sub copy_policy { decode_json(encode_json($prior->{artifact})) }
my $custom = copy_policy();
$custom->{policy}{states}{assess}{prompt} = 'Compare the prior checks to every chapter.';
ok(eval { WorkflowCatalog::permitted($custom,$prior,$grant); 1 },'customize the assessment') or diag $@;
for my $case (
    ['install outside scope', sub { push @{$_[0]{install}{workflow_install}{selections}},'other' }],
    ['select outside scope', sub { push @{$_[0]{select}{workflow_select}{selections}},'other' }],
    ['rebind published text', sub { $_[0]{select}{workflow_select}{handoff}{inputs}{spec_body}='initial.title' }],
    ['copy a catalog capability', sub { $_[0]{another} = $_[0]{install} }],
    ['mutating assessment', sub { delete $_[0]{assess}{recovery} }],
    ['new effect', sub { $_[0]{assess}{effect}={adapter=>'target'} }],
) {
    my $copy = copy_policy();
    $case->[1]->($copy->{policy}{states});
    eval { WorkflowCatalog::permitted($copy,$prior,$grant) };
    ok($@,"reject $case->[0]");
}
my $quiet = {event=>'project.quiescent',version=>1};
my $scope = {scope=>'stalled_delivery'};
ok(!SubscriptionSources::source($quiet)->{origin_instance},'project-wide observation is unbound');
is(SubscriptionSources::source({%$quiet,%$scope})->{origin_instance},'instance','scoped origin');
for my $invalid ({%$quiet,scope=>'all'},{%$quiet,%$scope,event=>'telos.spec.published'}) {
    eval { SubscriptionSources::source($invalid) };
    like($@,qr/Unsupported subscription scope/,'invalid scope');
}

# Resolve real catalog entries through the controller's validation path.
# Rejected choices must fail before definition activation or handoff.
my $artifact = ProjectWorkflows::read_artifact('builtin:document-delivery',$root);
my $stage = {selections=>[qw(a b)],continuation=>{instance=>'earlier',revision=>'r1',
    artifact_digest=>WorkflowCatalog::digest($artifact)}};
my $entry = {artifact=>$artifact,revision=>'r1'};
sub rejection {
    my $plan = encode_json({selections=>[@_],rationale=>'recover'});
    my ($result,$activation) = WorkflowSelection::resolve($root,sub { die "unexpected validation" },
        $stage,$plan,{a=>$entry->{revision},b=>'r1'});
    ok(!$activation && !$result->{ok},'no activation');
    return $result->{error};
}
{
    no warnings 'redefine';
    local *ProjectWorkflows::registry = sub { {installation=>{a=>$grant}} };
    local *WorkflowCatalog::selected = sub { $entry };
    like(rejection(qw(a b)),qr/exactly one/,'single continuation');
    like(rejection('a'),qr/changed strategy/,'same revision');
    $entry->{revision}='r2';
    like(rejection('a'),qr/changed strategy/,'same content after reinstall');
    $artifact->{policy}{states}{publish} = {publish_ref=>'refs/heads/main'};
    like(rejection('a'),qr/publish_ref/,'cannot repeat publication through a privileged workflow');
}
# Vary the persisted observations independently of the active catalog.
# The same terminal state can describe a deliberate stop or a missing output.
{
    no warnings 'redefine';
    my $refs = {spec=>'telos:spec:book:2',approval=>'ok',publisher=>'pub',
        publication=>'event',title=>'Guide',spec_body=>'Write the guide'};
    my $execution = {terminal=>1,refs=>$refs,outcome=>'blocked'};
    my $owner = {authorization_id=>'run'};
    my $item = {instance=>'attempt',selection=>'draft',source=>'source',checks=>[],
        authorization_id=>'run',status=>'incomplete'};
    my $excluded = [];
    my $valid = 1;
    my $open = 1;
    my $other = {terminal=>1};
    my $sibling = {instance=>'other',selection=>'notes',status=>'verified'};
    local *StateDB::query = sub { $excluded };
    local *TelosWork::is_open = sub { $open };
    local *DeliveryEvidence::publication = sub { die "changed" unless $valid; return {revision=>2} };
    local *ProjectDeliveries::reports = sub {
        %{$_[3]} = (pub=>$owner,source=>{authorization_id=>'run'},attempt=>$execution,other=>$other);
        return {%$refs,workflows=>[$item,$sibling]};
    };
    my $observe = sub { [ProjectDeliveries::stalled('test','project')] };
    my $published = {%$refs,contracts=>TelosContracts::serialize(TelosContracts::empty()),
        authority=>TelosAuthority::serialize(TelosAuthority::empty()),technical=>'[]'};
    is_deeply($observe->(),[{version=>1,inputs=>$published,delivery=>$item,siblings=>['notes']}],
        'no checks on terminal work is a gap and sibling names are reserved');
    { local $execution->{terminal}=0; is_deeply($observe->(),[],'parked work is still active') }
    { local $owner->{authorization_id}='second'; is_deeply($observe->(),[],'publisher belongs to another Run') }
    {
        local $owner->{authorization_id}='original';
        local $item->{requested_work}='telos:work:repair:1';
        local $refs->{requested_work}=$item->{requested_work};
        local $refs->{work_request}='scope';
        is_deeply($observe->(),[{version=>1,inputs=>{%$published,requested_work=>$item->{requested_work},
            work_request=>'scope'},delivery=>$item,siblings=>[]}],
            'corrective Work keeps its own Run and scope apart from earlier delivery');
        {
            local $other->{terminal}=0;
            is(scalar @{$observe->()},1,'active unrelated delivery does not block the correction');
            local $sibling->{requested_work}=$item->{requested_work};
            is_deeply($observe->(),[],'active selection for the same Work blocks recovery');
        }
        $open=0;
        is_deeply($observe->(),[],'closed Work cannot start Improvement');
        $open=1;
    }
    { local $item->{authorization_id}; is_deeply($observe->(),[],'no implicit Run') }
    { local $item->{previous}={}; is_deeply($observe->(),[],'no recursive improvement') }
    { local $item->{checks}=[{status=>'verified'}]; is_deeply($observe->(),[],'never repeat a verified submission') }
    { local $execution->{outcome}='cancelled'; is_deeply($observe->(),[],'respect cancellation') }
    $valid = 0;
    is_deeply($observe->(),[],'unverifiable publication');
    $valid = 1;
    $excluded = [{instance=>'attempt'}];
    is_deeply($observe->(),[],'exclude a consumed or externally committed attempt');
}
{
    no warnings 'redefine';
    local *ProjectWorkflows::project = sub { "'project'" };
    my @checked;
    local *StateDB::query = sub {
        push @checked,$_[1];
        return [{work=>'telos:work:repair:1'}];
    };
    local *TelosWork::is_open = sub { 0 };
    my $observer = {id=>'observer',refs=>{trigger=>'quiescence:1'}};
    my $replacement = {id=>'child',refs=>{},predecessor=>{instance=>'observer'}};
    like(ProjectWorkflows::obsolete_continuation($_),qr/no longer open/,
        'durable recovery scope applies without a canonical Work input') for $observer,$replacement;
    like($_,qr/r\.instance='observer'/,'look up the observer receipt') for @checked;
}
done_testing;
