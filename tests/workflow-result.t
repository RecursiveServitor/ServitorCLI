#!/usr/bin/env perl
use strict;
use warnings;
use File::Temp qw(tempdir);
use Digest::SHA qw(sha256_hex);
use Fcntl qw(LOCK_EX);
use FindBin;
use lib "$FindBin::Bin/../lib";
use JSON::PP;
use Test::More;
use Time::HiRes qw(sleep);
use WorkflowResult ();

my $root = "$FindBin::Bin/..";
my $dir = tempdir(CLEANUP=>1);
local $ENV{XDG_STATE_HOME} = "$dir/state";
chdir $dir or die $!;
END { chdir '/' }
sub put {
    open my $fh,'>:raw',$_[0] or die $!;
    print {$fh} $_[1] or die $!;
    close $fh or die $!;
}
sub rows {
    open my $fh,'-|',"$root/bin/servitor",@_ or die $!;
    my @out = map { decode_json($_) } <$fh>;
    close $fh or die "@_ failed";
    return @out;
}
sub one { my ($r) = rows(@_); return $r }
sub until_event {
    my ($event) = @_;
    for (1..32) {
        my $r = one(qw(step --policy policy.json));
        return $r if ($r->{event}//'') eq $event;
        die encode_json($r) if ($r->{event}//'') eq 'blocked';
        sleep .02 if $r->{status};
    }
    die "Never reached $event\n";
}

open my $fh,'<:raw',"$root/workflows/telos-interview.json" or die $!;
my $artifact = decode_json(do { local $/; <$fh> });
close $fh;
my $policy = $artifact->{policy};
my $stage = $policy->{states}{assessing};
my $review = $policy->{states}{awaiting_review}{decision};
my $target = 'refs/heads/delivery';
my $initial = {delivery_target=>$target};
my $criteria = encode_json({version=>1,obligations=>[{id=>'cli',scope=>'help',criterion=>'Print usage'}]});
my $refs = {draft=>'Document help',obligations=>$criteria};
my $copy = {definition=>'custom',revision=>1,refs=>$initial};
my $data = {outcomes=>{propose=>'review',ask=>'ask'},result_interpreters=>$stage->{result_interpreters},
    result=>{outcome=>'propose',refs=>$refs}};
is_deeply(WorkflowResult::interpret($copy,$data),{edge=>'review'},'policy selects the edge');
for my $bad (undef,'{','{}','{"version":1,"obligations":[]}') {
    my $bad_result = {outcome=>'propose',refs=>{draft=>'Changed',obligations=>$bad}};
    my $r = WorkflowResult::interpret($copy,{%$data,result=>$bad_result});
    ok($r->{failure}{settled} && !$r->{edge},'malformed proposal cannot authorize a transition');
}
my $draft = {outcome=>'propose',refs=>{draft=>'Draft only'}};
my $legacy = {definition=>'telos-interview',revision=>2,refs=>$initial};
my $old = {result=>$draft,outcomes=>{propose=>'propose'}};
like(WorkflowResult::interpret($legacy,$old)->{proposal_error},qr/version 1 obligations/,'old v2 actions retain validation');
is(WorkflowResult::interpret({%$legacy,revision=>1},$old)->{edge},'propose','legacy v1 retains draft-only behavior');
is(WorkflowResult::interpret($copy,$old)->{edge},'propose','unbound outcomes have no implicit interview semantics');
is(WorkflowResult::interpret({%$copy,refs=>{}},{%$data,result=>$draft})->{edge},'review','ordinary proposal needs no delivery criteria');
my $forged = {outcome=>'propose',refs=>{%$refs,delivery_target=>'refs/heads/other'}};
like(WorkflowResult::interpret($copy,{%$data,result=>$forged})->{proposal_error},qr/change the delivery target/,'result cannot redirect delivery');
eval { WorkflowResult::decision_request($review,$refs,$initial,$draft->{refs}) };
like($@,qr/version 1 obligations/,'a revision cannot borrow older criteria');
for my $binding ([],{propose=>'unknown'},{missing=>'telos.proposal.v1'}) {
    eval { WorkflowResult::validate_stage({%$stage,result_interpreters=>$binding}) };
    ok($@,'invalid interpreter mapping rejected during policy validation');
}
my $decision = WorkflowResult::evidence({result=>{refs=>{candidate=>'C'},outcome=>'approved'},
    work=>{ref=>'work:3',spec_id=>'S',spec_revision=>2},actual_provider=>'test',attempt_id=>'old',
    policy_digest=>'P',evidence=>'E',recovered_by=>{attempt=>'new',verifier=>'V'}},4);
is_deeply([@$decision{qw(subject authority attempt work spec observed_spec_revision policy evidence)}],
    ['C','recovery-verifier:V','new','work:3',{id=>'S',revision=>2},4,'P','E'],'recovered decisions keep authority, pinned and observed revisions');

# Exercise the standard local executor and retry paths under a renamed definition.
put('definition.json',encode_json($artifact->{definition}));
one(qw(workflow definition publish --id custom --expected 0 --file definition.json));
one(qw(workflow instance start --id intake --definition custom --revision 1 --ref),"delivery_target=$target");
put('executor',<<'EXEC');
#!/usr/bin/env perl
use JSON::PP;
my $refs = {draft=>'Document help'};
if (-e 'criteria') {
    open my $fh,'<','criteria' or die $!;
    $refs->{obligations} = do { local $/; <$fh> };
}
print encode_json({outcome=>'propose',refs=>$refs});
EXEC
chmod 0700,'executor' or die $!;
delete @$stage{qw(provider provider_ref)};
$stage->{executor} = "$dir/executor";
$policy->{definition} = 'custom';
put('policy.json',encode_json($policy));
my $blocked = until_event('blocked');
is($blocked->{state},'failed','invalid result stays retryable at the producing visit');
my $action = one(qw(action show),$blocked->{action});
is($action->{data}{proposal_error},$blocked->{detail},'diagnostic survives restart');
is(scalar rows(qw(workflow transition history --id intake)),0,'no invalid proposal persisted');
is(scalar rows(qw(workflow decision list --id intake)),0,'no approval requested');
put('criteria',$criteria);
put('policy.json','{}');
my @retry = (qw(workflow retry --id),$action->{id},qw(--expected 0 --attempt),$action->{data}{launch_id},
    qw(--operation-id 3ba02c42-f7c8-4355-a716-9f128c62b3e8));
my $lock = "$dir/state/servitor/servitor/" . sha256_hex("dir:$dir") . "/controller.lock";
open my $guard,'>>',$lock or die $!;
flock($guard,LOCK_EX) or die $!;
is(system("$root/bin/servitor",@retry) >> 8,75,'long contention reports a temporary failure');
is(one(qw(action show),$action->{id})->{state},'failed','lock timeout leaves the failed action untouched');
open my $submission,'-|',"$root/bin/servitor",@retry or die $!;
sleep 0.5;
close $guard or die $!;
my $line=<$submission>;
ok(close($submission),'Retry waits for the current controller step');
my $receipt = $line ? decode_json($line) : undef;
is_deeply(one(@retry),$receipt,'retry intent replays');
until_event('decision_requested');
my $applied = one(qw(action show),$action->{id});
is($applied->{data}{policy_digest},$action->{data}{policy_digest},'retry keeps the original policy');
ok(!exists $applied->{data}{proposal_error},'successful retry cleared the diagnostic');
my $request = one(qw(workflow decision list --id intake --open))->{request};
is($request->{subject},TelosInterview::delivery_proposal($refs->{draft},$criteria,$target)->{draft_revision},
    'decision pins exactly the validated draft, criteria and target');
like($request->{preview},qr/Document help.*delivery.*Print usage/s,'preview exposes the reviewed evidence');
done_testing();
