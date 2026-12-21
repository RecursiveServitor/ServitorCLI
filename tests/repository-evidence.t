#!/usr/bin/env perl
use strict;
use warnings;
use File::Temp qw(tempdir);
use FindBin;
use lib "$FindBin::Bin/../lib";
use JSON::PP;
use Test::More;

my $root = "$FindBin::Bin/..";
my $cli = "$root/bin/servitor";
my $dir = tempdir(CLEANUP=>1);
END { chdir '/' }
delete @ENV{grep { /^(?:SERVITOR|GIT)_/ } keys %ENV};
local $ENV{XDG_STATE_HOME} = "$dir/state";
local $ENV{PATH} = "$dir:$ENV{PATH}";
local $ENV{FIXTURE} = $dir;
my $json = JSON::PP->new->canonical;
chdir $dir or die $!;
require WorkflowCheck;
sub put {
    my ($path,$body,$executable) = @_;
    open my $fh,'>:raw',$path or die "$path: $!";
    print {$fh} ref $body ? encode_json($body) : $body;
    close $fh or die $!;
    chmod 0700,$path or die $! if $executable;
}
sub read_json {
    open my $fh,'<:raw',$_[0] or die $!;
    local $/;
    return decode_json(<$fh>);
}
sub rows {
    my ($status,$out,$err) = WorkflowCheck::command('',$cli,@_);
    die "@_: $err" if $status;
    return map { decode_json($_) } split /\n/,$out;
}
sub one { (rows(@_))[0] }
sub reject {
    my ($why,@args) = @_;
    my ($status,$out,$err) = WorkflowCheck::command('',$cli,@args);
    ok($status && $err =~ $why,"@args rejected") or diag $out,$err;
}
sub advance {
    my ($event) = @_;
    for (1..130) {
        my $step = one('step');
        my $got = $step->{event}//$step->{status}//'';
        return $step if $got eq $event;
        if ($event eq 'repair' && $got eq 'transition_receipt') {
            my $action = one(qw(action show),$step->{action});
            return $action if ($action->{data}{delivery_receipt}{status}//'') eq 'repair'
                && $action->{data}{delivery_receipt}{observations};
        }
        die encode_json($step) if $got =~ /blocked|failed|recovery|idle/;
    }
    die "Never reached $event\n";
}
sub git { my $out = WorkflowCheck::git(@_); chomp $out; return $out }
put('at',"#!/bin/sh\nsh || :\necho 'job 1 at now' >&2\n",1);
put('atq',"#!/bin/sh\nprintf '1 now\\n'\n",1);
put('fixture',<<'SCRIPT',1);
#!/usr/bin/env perl
use strict;
use warnings;
use JSON::PP;
sub call {
    open my $cmd,'-|',@_ or die $!;
    local $/;
    my $out = <$cmd>;
    close $cmd or die "@_ failed";
    return $out;
}
my $cli = $ENV{SERVITOR_CLI};
my $ctx = decode_json(call($cli,qw(executor context)));
my $initial = $ctx->{initial_refs};
my $result;
if ($ctx->{visit} eq 'design') {
    $result = {outcome=>'ready',refs=>{plan=>encode_json({selections=>['implementation'],rationale=>'Check both ends.'})}};
} elsif ($ctx->{visit} eq 'assess') {
    my $prior = decode_json($initial->{evidence});
    die "Missing mixed evidence" unless $prior->{checks}[-1]{observations}[0]{outcome} eq 'pass'
        && $prior->{checks}[-1]{observations}[1]{outcome} eq 'fail';
    $result = {outcome=>'rest',refs=>{rationale=>'Field mismatch requires an implementation change.'}};
} elsif ($ctx->{visit} eq 'collect') {
    my $pins = decode_json(call($cli,qw(project repositories --spec),$initial->{spec}));
    # A stale producer gets one ordinary repair without consuming a verifier.
    my $old = $initial->{requested_work} && !grep { $_->{source} eq 'collect' } @{$ctx->{history}};
    $result = {outcome=>'submitted',refs=>{candidate=>$old ? 'repositories:stale' : $pins->{candidate}}};
} elsif ($ctx->{visit} eq 'implement') {
    my $receipt = decode_json($ctx->{refs}{delivery});
    my $edit = {path=>'field',before=>'other',after=>'amount'};
    if ($receipt->{observations} && $receipt->{observations}[0]{outcome} eq 'fail') {
        $edit = {client=>[$edit],service=>[
            {path=>'response.json',before=>'1988',after=>'1990'},
            {path=>'source',before=>'old primary',after=>'primary'},
            {path=>'source',before=>'old secondary',after=>'new secondary'}]};
    }
    $result = $receipt->{observations}
        ? {outcome=>'proposed',refs=>{candidate=>$receipt->{candidate},edit=>encode_json($edit)}}
        : {outcome=>'refresh',refs=>{gap=>'Stale input.'}};
} elsif ($ctx->{visit} eq 'review') {
    my $rule = $ctx->{delivery_check};
    my $pins = $rule->{snapshot}{repositories};
    my @observations;
    my $failed;
    for my $id (@{$rule->{required_obligations}}) {
        my ($pass,$detail);
        if ($id eq 'service') {
            my $row = decode_json(call('git','-C','../service','show',"$pins->{service}:response.json"));
            $pass = $row->{amount} == 1990;
            $detail = "Response contains $row->{amount} cents.";
        } elsif ($id eq 'client') {
            chomp(my $field = call('git','-C','../client','show',"$pins->{client}:field"));
            $pass = $field eq 'amount';
            $detail = "The client reads $field.";
        } elsif ($id eq 'integration') {
            my $row = decode_json(call('git','-C','../service','show',"$pins->{service}:response.json"));
            chomp(my $field = call('git','-C','../client','show',"$pins->{client}:field"));
            $pass = ($row->{$field}//0) == 1990;
            $detail = $pass ? 'The client reads 1990 cents.' : 'The selected field does not return 1990 cents.';
        } else { die "Unexpected obligation $id" }
        $failed = 1 unless $pass;
        push @observations,{obligations=>[$id],entities=>['payout'],outcome=>$pass ? 'pass' : 'fail',
            repositories=>$rule->{selective_reverification}{$id},detail=>$detail};
    }
    my $report = {version=>1,spec=>$initial->{spec},candidate=>$ctx->{refs}{candidate},
        ($initial->{requested_work} ? (requested_work=>$initial->{requested_work},work_digest=>$ctx->{delivery_check}{work_digest}) : ()),
        observations=>\@observations};
    my $repair = $initial->{requested_work} && decode_json($initial->{work_request})->{kind} eq 'correction';
    $result = {outcome=>$failed ? ($repair ? 'repair' : 'unresolved') : 'verified',
        refs=>{verification=>encode_json($report),($failed ? (gap=>'Incorrect client field.') : ())}};
} else {
    open my $in,'<',"$ENV{FIXTURE}/result" or die $!;
    $result = decode_json(<$in>);
}
open my $out,'>',$ENV{SERVITOR_RESULT_FILE} or die $!;
print {$out} encode_json($result);
SCRIPT
my %heads;
for my $name (qw(client service)) {
    git(qw(init -q -b main),$name);
    if ($name eq 'client') { put('client/field',"amount\n") }
    else { put('service/response.json',{amount=>1990}) }
    git('-C',$name,qw(add .));
    git('-C',$name,qw(-c user.name=Tester -c user.email=test@example.invalid commit -qm Initial));
    $heads{$name} = git('-C',$name,qw(rev-parse HEAD));
}
git(qw(init -q --bare -b main Payout.Specification));
mkdir 'project' or die $!;
chdir 'project' or die $!;
one(qw(init --provider mock --executable),"$dir/fixture",'--subscription');
my $catalog = read_json('.servitor/workflows.json');
$catalog->{workflows}{implementation} = 'verify.json';
put('verify.json',read_json("$root/workflows/repository-delivery.json"));
put('.servitor/workflows.json',$catalog);
my $registry = {version=>1,repositories=>{map { $_=>{path=>"../$_",branch=>'main'} } keys %heads}};
put('.servitor/repositories.json',$registry);
ok(one(qw(workflow check implementation))->{ok},'workflow validates the registered names');
one(qw(telos spec track --repository ../Payout.Specification --branch main));
my $quote = 'Show every payout in cents.';
my $graph = {version=>1,retired=>[],entities=>[
    {id=>'payout',operator=>$quote,kind=>'feature',depends_on=>[],technical=>[]}]};
my $authority = {version=>1,decisions=>[],technical=>[]};
my $ready = {outcome=>'ready',refs=>{authority=>$json->encode($authority),contracts=>$json->encode($graph),
    intent=>'Display payouts',basis=>'Operator feedback',deliverables=>'A payout statement'}};
sub brief {
    my ($id,$result) = @_;
    put('brief',{id=>$id,title=>'Payouts',brief=>'Show the correct amount.'});
    put("$dir/result",$result);
    one(qw(project brief --file brief));
}
brief('start',$ready);
advance('successor_started');
put("$dir/result",{outcome=>'propose',refs=>{draft=>'Payouts.'}});
my $decision = advance('decision_requested')->{decision};
my $review = one(qw(workflow decision show --id),$decision);
put('approval',{expected=>$review->{visit},subject=>$review->{request}{subject},operation_id=>'sign',choice=>'approve'});
one(qw(workflow decision respond --id),$decision,qw(--file approval));
advance('idle');
my $before = one(qw(project deliveries));
is($before->{status},'verified','initial delivery across both repositories');
my $ref = $before->{spec};
my @capture = (qw(project repositories --spec),$ref);
my $pins = one(@capture);
is_deeply($pins->{snapshot}{repositories},\%heads,'both exact independent tips');
is($pins->{snapshot}{specification}{commit},git(qw(-C ../Payout.Specification rev-parse main)),'exact publication commit');
is($pins->{snapshot}{specification}{ref},$ref,'exact Telos reference');
is_deeply(one(@capture,qw(--repository service --repository client)),$pins,'order independent');
my $request = {kind=>'correction',quote=>$quote,basis=>'Reported field mismatch.',
    instructions=>'Check the service and its client.',criteria=>'Display 1990 cents.',entities=>['payout']};
brief('repair',{outcome=>'work',refs=>{request=>$json->encode($request)}});
advance('idle');
my $work = one(qw(telos work list));
my $report = one(qw(project deliveries --spec),$ref);
my ($item) = grep { $_->{requested_work} } @{$report->{workflows}};
is($item->{requested_work},$work->{ref},'the corrective Work owns its verification');
is($item->{status},'verified','real joint check succeeded');
my $check = $item->{checks}[-1];
my $stale = $item->{checks}[0];
is($stale->{status},'repair','reject an old candidate before launching a verifier');
my $skipped = one(qw(action show),$stale->{action})->{data};
ok(!$skipped->{run_id} && !$skipped->{provider_result} && !$skipped->{queue_id},'no invented verification attempt');
is($skipped->{decision}{authority},'policy:'.$skipped->{policy_digest},'stale candidate decision belongs to policy');
is_deeply($check->{snapshot},$pins->{snapshot},'receipt pins both implementations and specification');
is($check->{candidate},$pins->{candidate},'single candidate binds the complete input');
is($check->{approval},$decision,'keeps the original approval');
is($check->{coverage}[2]{pins}[0]{id},'payout','joint observation pins the Feature');
is($check->{coverage}[2]{pins}[0]{revision},1,'Feature revision retained');
put('reason','Service and client checked.');
my @accept = (qw(telos work accept --id),$work->{id},qw(--expected 1 --verified-delivery --authority fixture --rationale-file reason));
put('../client/field',"other\n");
is_deeply(one(@capture),$pins,'uncommitted edits are not input');
my @output = (qw(project deliverable --instance),$item->{instance});
is(one(@output)->{repositories}{client}{commit},$heads{client},'verified member identity');
reject(qr/Choose one verified/,@output,qw(--export ../ambiguous));
reject(qr/Choose one verified/,@output,qw(--repository missing --open ../missing));
reject(qr/Choose --instance/,qw(project deliverable --export ../ambiguous));
my $view = one(@output,qw(--repository client --open ../preview));
is($view->{git}{commit},$heads{client},'open exact verified member');
is(git(qw(-C ../preview rev-parse HEAD)),$heads{client},'independent member checkout');
is(git(qw(-C ../preview status --porcelain)),'','uncommitted change excluded');
git(qw(-C ../client -c user.name=Tester -c user.email=test@example.invalid commit -qam Changed));
my $changed = git(qw(-C ../client rev-parse HEAD));
isnt(one(@capture)->{candidate},$pins->{candidate},'only client advances');
my ($after) = grep { $_->{requested_work} } @{one(qw(project deliveries))->{workflows}};
is($after->{status},'incomplete','joint pass cannot certify a moved client');
reject(qr/no verified deliverable/,@output,qw(--repository service --export ../stale));
ok(!-e '../stale','a stale set cannot export even an unchanged member');
is_deeply($after->{checks}[-1],$check,'original receipt is immutable');
is_deeply($after->{repository_review}{changed},{client=>$changed},'report names the changed input');
is_deeply([map { $_->{applicability} } @{$after->{repository_review}{observations}}],
    [qw(unchanged recheck recheck)],'only the independent service observation survives');
reject(qr/verified result/,@accept);
# Ask a new verifier about the broken pair under the same approval.
brief('investigate',{outcome=>'work',refs=>{request=>$json->encode({%$request,kind=>'investigation'})}});
advance('idle');
my ($negative) = grep { $_->{ref} ne $work->{ref} } rows(qw(telos work list));
my ($failed) = grep { ($_->{requested_work}//'') eq $negative->{ref} } @{one(qw(project deliveries))->{workflows}};
my $mixed = $failed->{checks}[-1];
is($mixed->{status},'unresolved','failed review stops as requested');
is($mixed->{gap},'Incorrect client field.','stop explanation survives');
is($mixed->{snapshot}{repositories}{client},$changed,'the failing candidate is pinned');
is_deeply([map { $_->{outcome} } @{$mixed->{observations}}],[qw(pass fail fail)],'separate validated findings');
is_deeply([map { $_->{applicability} } @{$failed->{repository_review}{observations}}],
    [qw(unchanged recheck recheck)],'only passing evidence can be reused even before moving refs');
my @deny = @accept;
$deny[4] = $negative->{id};
reject(qr/verified result/,@deny);
rename '../client','../moved' or die $!;
my ($missing) = grep { $_->{requested_work} } @{one(qw(project deliveries))->{workflows}};
is_deeply($missing->{repository_review}{unavailable},['client'],'missing checkout fails closed');
reject(qr/verified result/,@accept);
# Rebind the original submission with a missing repository between visits.
require DeliveryEvidence;
my $workflow = read_json('verify.json');
my $stage = $workflow->{policy}{states}{review};
my $retry = {initial_refs=>$skipped->{initial_refs},visit=>'review',outcomes=>$stage->{outcomes},
    history=>[{source=>'collect',operation_id=>'resubmit',refs=>{candidate=>$pins->{candidate}}}]};
DeliveryEvidence::bind($retry,$stage,$workflow->{definition}{transitions});
like($retry->{repository_gap},qr/unavailable/,'missing input preempts verifier dispatch');
is(DeliveryEvidence::assess($retry)->{edge},'refresh','missing input follows the configured repair route');
ok(!-e '../client','registration never provisions a checkout');
rename '../moved','../client' or die $!;
# A different Work starts fresh. This time the workflow routes through
# repair, giving the operator a chance to replace only the faulty client.
brief('recheck',{outcome=>'work',refs=>{request=>$json->encode({%$request,basis=>'Recheck corrected pair.'})}});
my $first = advance('repair');
is_deeply($first->{data}{delivery_check}{required_obligations},[qw(service client integration)],
    'no reuse across requests, even for the same publication and pair');
git(qw(-C ../client checkout -q --detach));
git(qw(-C ../client branch -f main),$heads{client});
advance('idle');
my $again = $first->{data}{initial_refs}{requested_work};
my ($rechecked) = grep { ($_->{requested_work}//'') eq $again } @{one(qw(project deliveries))->{workflows}};
my $final = $rechecked->{checks}[-1];
is($rechecked->{status},'verified','selective review verifies the repaired pair');
my $fresh = one(qw(action show),$final->{action})->{data};
is_deeply($fresh->{delivery_check}{required_obligations},[qw(client integration)],
    'only changed and failed checks dispatched');
my $submitted = $json->decode($fresh->{provider_result}{refs}{verification});
is_deeply([map { $_->{obligations}[0] } @{$submitted->{observations}}],[qw(client integration)],
    'executor supplies only fresh findings');
is_deeply($final->{reused},[{index=>2,action=>$first->{id},source_index=>0,
    candidate=>$first->{data}{delivery_receipt}{candidate}}],'source action and observation pinned');
is($final->{candidate},$pins->{candidate},'final receipt binds the current candidate');
is_deeply([map { $_->{obligations}[0] } @{$json->decode($final->{verification})->{observations}}],
    [qw(client integration service)],'effective report includes fresh and reused evidence');
my @accept_recheck = @accept;
$accept_recheck[4] = (split /:/,$again)[2];
is(one(@accept_recheck)->{work_revision},1,'complete combined evidence can support explicit acceptance');
my $accepted = one(qw(telos evidence list --work-id),$accept_recheck[4]);
is_deeply($json->decode($accepted->{note})->{reused},$final->{reused},'acceptance preserves provenance');
is(one(@accept)->{work_revision},1,'exact verified pair can be accepted again');
reject(qr/verified result/,@deny);
my ($restored) = grep { ($_->{requested_work}//'') eq $negative->{ref} } @{one(qw(project deliveries))->{workflows}};
is_deeply($restored->{checks}[-1],$mixed,'restoring the client leaves failed evidence intact');
is_deeply($restored->{repository_review}{changed},{client=>$heads{client}},'changed client is rechecked against failed pins');
my $evidence = one(qw(telos evidence list --work-id),$work->{id});
is_deeply($json->decode($evidence->{note})->{snapshot},$pins->{snapshot},'acceptance evidence preserves all pins');
is(git(qw(-C ../service rev-parse main)),$heads{service},'service branch never moved');

# Exercise the opt-in workflow against the same broken client, without
# handing a working tree or a write command to the implementation provider.
put('verify.json',read_json("$root/workflows/repository-repair.json"));
{
    my ($code,$out) = WorkflowCheck::command('',$cli,qw(workflow check implementation));
    ok($code && decode_json($out)->{error} =~ /repair grant/,'check rejects missing write authority');
}
$registry->{repositories}{client}{repair_paths} = ['field'];
put('.servitor/repositories.json',$registry);
git(qw(-C ../client branch -f main),$changed);
ok(one(qw(workflow check implementation))->{ok},'repair workflow validates');
brief('autofix',{outcome=>'work',refs=>{request=>$json->encode({%$request,instructions=>'Correct the client field.'})}});
my $bad = advance('repair');
my $intent_step = advance('effect_apply_intent');
my $effect = one(qw(action show),$intent_step->{action})->{data}{effect};
is($effect->{repair}{review},$bad->{id},'write intent bound to failed review');
is($effect->{target},'client','policy owns target');
sub adapter {
    my ($op,$input) = @_;
    my ($status,$out,$err) = WorkflowCheck::command(encode_json($input),"$root/effect-providers/repository-repair",$op);
    die $err if $status;
    return decode_json($out);
}
is(adapter('observe',$effect)->{state},'absent','observation before commit');
for my $case (['../service/response.json','other',qr/outside/],['field','missing',qr/exact match/]) {
    my $bad_edit = $json->encode({path=>$case->[0],before=>$case->[1],after=>'amount'});
    like(adapter('observe',{%$effect,inputs=>{edit=>$bad_edit}})->{detail},$case->[2],'unsafe edit rejected');
}
git(qw(-C ../client branch -f main),$heads{client});
like(adapter('observe',$effect)->{detail},qr/candidate changed/,'moved branch prevents repair');
git(qw(-C ../client branch -f main),$changed);
{
    local $registry->{repositories}{client}{repair_paths} = ['field','extra'];
    put('.servitor/repositories.json',$registry);
    like(adapter('observe',$effect)->{detail},qr/grant changed/,'grant pinned at review');
}
put('.servitor/repositories.json',$registry);
advance('effect_receipt');
my $commit = git(qw(-C ../client rev-parse main));
is(git(qw(-C ../client rev-parse main^)),$changed,'new commit on the actual failing parent');
is(git(qw(-C ../client show main:field)),'amount','literal edit applied');
is(git(qw(-C ../client rev-parse HEAD)),$changed,'detached checkout untouched');
is(adapter('observe',$effect)->{release},$commit,'lost acknowledgement recoverable');
is(adapter('apply',$effect)->{release},$commit,'replay returns original commit');
is(git(qw(-C ../client rev-parse main)),$commit,'no second commit');
advance('idle');
my $correction = $bad->{data}{initial_refs}{requested_work};
my $awaiting = one(qw(project deliveries));
my ($fixed) = grep { ($_->{requested_work}//'') eq $correction } @{$awaiting->{workflows}};
my ($original) = grep { !$_->{requested_work} } @{$awaiting->{workflows}};
ok(!$original->{covered_by},'verification alone cannot cover the old delivery');
is($fixed->{status},'verified','automatic repair reverified');
is($fixed->{checks}[-1]{snapshot}{repositories}{client},$commit,'verified the new commit');
is($fixed->{checks}[-1]{reused}[0]{action},$bad->{id},'service provenance survives implementation visit');
my @approve = @accept;
$approve[4] = (split /:/,$correction)[2];
is(one(@approve)->{work_revision},1,'explicit acceptance of automatic repair');
my $result = one(qw(project deliveries --spec),$ref);
my ($baseline) = grep { !$_->{requested_work} } @{$result->{workflows}};
is_deeply($baseline->{covered_by},{requested_work=>$correction,instance=>$fixed->{instance},
    action=>$fixed->{checks}[-1]{action},candidate=>$fixed->{checks}[-1]{candidate},
    evidence=>'delivery-'.$fixed->{checks}[-1]{action}},'accepted correction covers the original selection');
is_deeply($baseline->{checks},$original->{checks},'baseline receipt remains unchanged');
is($baseline->{status},'incomplete','old pair remains stale');
is($result->{status},'incomplete','unrelated failed investigation remains outstanding');
ok(!grep({ $_->{requested_work} && $_->{covered_by} } @{$result->{workflows}}),'never substitute one Work for another');
git(qw(-C ../client branch -f main),$changed);
my ($moved_again) = grep { !$_->{requested_work} } @{one(qw(project deliveries))->{workflows}};
ok(!$moved_again->{covered_by},'moving the client again reopens the gap');
git(qw(-C ../client branch -f main),$heads{client});
is(adapter('observe',$effect)->{release},$commit,'receipt remains available after later movement');
put('verify.json',$workflow);

# Both implementation branches now fail independent checks. Prepare all
# commits, lose the first acknowledgement, and restart on a partial pair.
put('verify.json',read_json("$root/workflows/repository-repair-set.json"));
$registry->{repositories}{service}{repair_paths} = ['response.json','source'];
put('.servitor/repositories.json',$registry);
ok(one(qw(workflow check implementation))->{ok},'coordinated workflow validates');
git(qw(-C ../client branch -f main),$changed);
put('../service/response.json',{amount=>1988});
put('../service/source',"old primary and old secondary\n");
git(qw(-C ../service add .));
git(qw(-C ../service -c user.name=Tester -c user.email=test@example.invalid commit -qm Broken));
my $broken = git(qw(-C ../service rev-parse main));
git(qw(-C ../service checkout -q --detach));
brief('both',{outcome=>'work',refs=>{request=>$json->encode({%$request,instructions=>'Correct the client and service.'})}});
my $pair = advance('repair');
my $repair_step = advance('repair_prepared');
my $set_id = $repair_step->{action};
my $set = one(qw(action show),$set_id)->{data}{effect};
my $plan = $set->{plan};
is($plan->{client}{parent},$changed,'plan binds failed client');
is($plan->{service}{parent},$broken,'plan binds failed service');
is_deeply($plan->{service}{paths},['response.json','source'],'one commit for both service files');
is(git(qw(-C ../client rev-parse main)),$changed,'planning moved no client branch');
is(git(qw(-C ../service rev-parse main)),$broken,'planning moved no service branch');
sub set_adapter {
    my ($op,$input) = @_;
    my ($status,$out,$err) = WorkflowCheck::command(encode_json($input),"$root/effect-providers/repository-repair-set",$op);
    die $err if $status;
    return decode_json($out);
}
my $invalid = decode_json($set->{inputs}{edit});
$invalid->{service}[0]{before} = 'missing';
my %unplanned = %$set;
delete $unplanned{plan};
my $rejected = set_adapter('prepare',{%unplanned,inputs=>{edit=>encode_json($invalid)}});
like($rejected->{detail},qr/exact match/,'invalid second target blocks preparation');
is(git(qw(-C ../client rev-parse main)),$changed,'no partial publication on invalid proposal');
is_deeply(set_adapter('prepare',\%unplanned)->{plan},$plan,'lost preparation replays identically');
# The fixture is isolated. Drop only the still-unreachable prepared service
# objects to exercise reconstruction after Git housekeeping.
git(qw(-C ../service prune --expire=now));
my ($gone) = WorkflowCheck::command('',qw(git -C ../service cat-file -e),$plan->{service}{commit});
ok($gone,'pending service commit was pruned');
my $partial_set = set_adapter('advance',$set);
is_deeply($partial_set->{pending},['service'],'only service remains after interrupted update');
is($partial_set->{landed}{client},$plan->{client}{commit},'client receipt matches plan');
is(git(qw(-C ../service rev-parse main)),$broken,'no service write yet');
my @accept_pair = @accept;
my $pair_work = $pair->{data}{initial_refs}{requested_work};
$accept_pair[4] = (split /:/,$pair_work)[2];
reject(qr/verified result/,@accept_pair);
# An external edit to either branch or a revoked grant blocks further writes.
git(qw(-C ../service branch -f main),$heads{service});
is(one('step')->{event},'effect_unresolved','conflicting pending branch parks the controller');
my $parked = one(qw(action show),$set_id);
is($parked->{state},'recovery_blocked','partial set is blocked');
like($parked->{data}{failure}{reason},qr/inputs changed/,'controller reports conflicting snapshot');
is(git(qw(-C ../service rev-parse main)),$heads{service},'external update preserved');
reject(qr/recorded Git receipts/,qw(effect confirm --id),$set_id,'--target',$set->{target},
    '--candidate',$set->{candidate},qw(--release invented --authority fixture --reason fake));
git(qw(-C ../service branch -f main),$broken);
git(qw(-C ../client branch -f main),$heads{client});
like(set_adapter('observe',$set)->{detail},qr/inputs changed/,'conflicting completed branch');
git(qw(-C ../client branch -f main),$plan->{client}{commit});
{
    local $registry->{repositories}{service}{repair_paths} = ['source'];
    put('.servitor/repositories.json',$registry);
    like(set_adapter('observe',$set)->{detail},qr/grant changed/,'reviewed grant changed during recovery');
}
put('.servitor/repositories.json',$registry);
my @resume = (qw(action retry --id),$set_id,'--expected',$parked->{sequence},'--attempt',$set_id,
    qw(--operation-id 3a54c3c0-8c10-4c12-90d1-e08701f225bb));
my $resume_receipt = one(@resume);
is($resume_receipt->{state},'effect_observing','explicit retry requests a fresh observation');
is(one('step')->{event},'repair_resumed','restored snapshot permits resumption');
is(git(qw(-C ../service rev-parse main)),$broken,'retry observation alone does not publish');
is_deeply(one(@resume),$resume_receipt,'retry receipt replays');
is(one('step')->{event},'repair_member_applied','controller observes first marker and completes the pending update');
is(one('step')->{event},'effect_receipt','full set acknowledged after restart');
my $complete = one(qw(action show),$set_id)->{data}{effect_receipt};
is_deeply($complete->{commits},$plan,'all commits bound to one receipt');
is($complete->{release},one(@capture)->{candidate},'next candidate is the complete release');
is_deeply(set_adapter('advance',$set),$complete,'replay never adds a second commit');
for my $name (qw(client service)) {
    is(git('-C',"../$name",qw(rev-parse main)),$plan->{$name}{commit},"$name moved once");
    is(git('-C',"../$name",qw(rev-parse main^)),$plan->{$name}{parent},"$name retained failed parent");
}
is(git(qw(-C ../service show main:source)),'primary and new secondary','edits use original offsets');
advance('idle');
my ($repaired) = grep { ($_->{requested_work}//'') eq $pair_work } @{one(qw(project deliveries))->{workflows}};
my $revisited = $repaired->{checks}[-1];
is($repaired->{status},'verified','all affected checks pass');
is($revisited->{basis},$set_id,'verification references the effect directly');
is($revisited->{candidate},$complete->{release},'verification is for the exact repaired set');
ok(!$revisited->{reused},'no stale passes on two changed repositories');
is(one(@accept_pair)->{work_revision},1,'explicit acceptance succeeds only after reverification');
for my $name (qw(client service)) {
    git('-C',"../$name",qw(branch -f main),$heads{$name});
}
put('verify.json',$workflow);

# Add an unrelated Feature. Reconciliation against revision 2 must still
# use revision 1's Git identity, with repository drift evaluated per finding.
push @{$graph->{entities}},{id=>'header',operator=>'Add a heading.',kind=>'feature',depends_on=>[],technical=>[]};
$ready->{refs}{contracts} = $json->encode($graph);
brief('heading',$ready);
advance('successor_started');
put("$dir/result",{outcome=>'propose',refs=>{draft=>'Payouts.'}});
my $second = advance('decision_requested')->{decision};
my $next = one(qw(workflow decision show --id),$second);
put('approval',{expected=>$next->{visit},subject=>$next->{request}{subject},operation_id=>'sign-more',choice=>'approve'});
one(qw(workflow decision respond --id),$second,qw(--file approval));
advance('subscription_started');
is_deeply(one(@capture),$pins,'advancing the specification preserves historical lookup');
my $current = one(qw(project reconcile));
my ($prior) = grep { ($_->{work}//'') eq $work->{ref} } @{$current->{deliveries}};
my ($partial) = grep { ($_->{work}//'') eq $negative->{ref} } @{$current->{deliveries}};
my ($carried) = grep { ($_->{work}//'') eq $again } @{$current->{deliveries}};
is_deeply($carried->{reused},$final->{reused},'reconciliation retains the original evidence links');
is($carried->{applicability},'unchanged','combined check remains applicable to the unchanged Feature');
is($partial->{reason},'unverified','new revision cannot upgrade the failed delivery');
is_deeply([map { $_->{applicability} } @{$partial->{coverage}}],
    [qw(unchanged recheck recheck)],'independent service finding survives reconciliation');
is_deeply([map { $_->{outcome} } @{$partial->{coverage}}],[qw(pass fail fail)],'reconciliation retains the outcomes');
is($prior->{applicability},'unchanged','same repositories and unaffected Feature can inform the new delivery');
git(qw(-C ../client branch -f main),$changed);
my ($drift) = grep { ($_->{work}//'') eq $work->{ref} } @{one(qw(project reconcile))->{deliveries}};
is($drift->{reason},'repositories','reconciliation distinguishes repository drift');
is_deeply([map { $_->{applicability} } @{$drift->{coverage}}],
    [qw(unchanged recheck recheck)],'per-observation repository scope survives reconciliation');
is($drift->{historical_status},'verified','original result survives later branch changes');
is_deeply(one(qw(telos evidence list --work-id),$work->{id}),$evidence,'accepted evidence stays immutable');
isnt(one(qw(project repositories --spec),$current->{spec})->{snapshot}{specification}{commit},
    $pins->{snapshot}{specification}{commit},'new specification commit resolves separately');
done_testing;
