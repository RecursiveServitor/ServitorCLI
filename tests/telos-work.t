#!/usr/bin/env perl
use strict;
use warnings;
use File::Temp qw(tempdir);
use FindBin;
use lib "$FindBin::Bin/../lib";
use JSON::PP;
use Test::More;
use ServitorRunner ();
use TelosWork ();
use WorkflowCheck ();
use TelosAuthority ();

my $cli = "$FindBin::Bin/../bin/servitor";
my $dir = tempdir(CLEANUP=>1);
END { chdir '/' }
delete @ENV{grep { /^SERVITOR_/ } keys %ENV};
local $ENV{XDG_STATE_HOME} = "$dir/state";
local $ENV{PATH} = "$dir:$ENV{PATH}";
my $json = JSON::PP->new->canonical;
sub put {
    my ($file,$body,$executable) = @_;
    open my $fh,'>:raw',$file or die $!;
    print {$fh} ref $body ? encode_json($body) : $body;
    close $fh or die $!;
    chmod 0700,$file or die $! if $executable;
}
sub rows {
    my ($status,$out,$err) = WorkflowCheck::command('',$cli,@_);
    die "@_: $err" if $status;
    return map { decode_json($_) } split /\n/,$out;
}
sub one { (rows(@_))[0] }
sub until_event {
    my ($event,$matches) = @_;
    for (1..80) {
        my $step = one('step');
        my $got = $step->{event}//$step->{status}//'';
        return $step if $got eq $event && (!$matches || $matches->($step));
        die encode_json($step) if $got =~ /blocked|failed|recovery|idle/;
    }
    die "Never reached $event\n";
}

my $request = {kind=>'correction',quote=>'Export every matching row.',basis=>'The prototype omits the last row.',
    instructions=>"Restore the last row \x{2014} including zero balances.",criteria=>'Compare all row IDs.',
    entities=>['export','report']};
my $contracts = {version=>1,retired=>[],entities=>[
    {id=>'export',operator=>$request->{quote},kind=>'feature',depends_on=>['ledger'],technical=>[]},
    {id=>'report',operator=>'Show the same rows.',kind=>'feature',depends_on=>['ledger'],technical=>[]},
    {id=>'ledger',operator=>'Preserve all balances.',kind=>'system',depends_on=>['import'],technical=>['store']},
    {id=>'import',operator=>'Import rows.',kind=>'system',depends_on=>['ledger'],technical=>[]},
    {id=>'theme',operator=>'Use dark mode.',kind=>'feature',depends_on=>[],technical=>[]}
]};
my $authority = {version=>1,decisions=>[],technical=>[{id=>'store',value=>'SQLite',basis=>'Portable project'}]};
my $ready = {outcome=>'ready',refs=>{authority=>$json->encode($authority),contracts=>$json->encode($contracts),
    intent=>'Complete exports',basis=>'Operator feedback',deliverables=>'A statement'}};
my $work = {outcome=>'work',refs=>{request=>$json->encode($request),candidate=>'forged',approval=>'forged'}};
my $source = {spec=>'telos:spec:one:1',approval=>'decision',spec_body=>$request->{quote},contracts=>$json->encode($contracts)};
for my $bad ({kind=>'amend'}, {quote=>'Add CSV.'}, {basis=>' '}, {entities=>['other']}, {entities=>['export','export']},
        {instructions=>2},{authority=>'different'}) {
    eval { TelosWork::derive($source,{%$request,%$bad}) };
    ok($@,'reject invalid or out-of-scope proposal');
}
my $investigation = TelosWork::derive($source,{%$request,kind=>'investigation',entities=>[]});
is_deeply($investigation->{pins},[],'Project investigation needs no artificial System');

chdir $dir or die $!;
local $ENV{FIXTURE} = $dir;
my $run_at = "#!/bin/sh\nsh || :\necho 'job 1 at now' >&2\n";
put('at',$run_at,1);
put('atq',"#!/bin/sh\nprintf '1 now\\n'\n",1);
put('fixture',<<'SCRIPT',1);
#!/usr/bin/env perl
use strict;
use warnings;
use JSON::PP;
sub call {
    open my $cmd,'-|',$ENV{SERVITOR_CLI},@_ or die $!;
    local $/;
    my $out = <$cmd>;
    close $cmd or die "@_ failed";
    return $out;
}
my $ctx = decode_json(call(qw(executor context)));
my $visit = $ctx->{visit};
my $initial = $ctx->{initial_refs};
my $result;
if ($visit eq 'design') {
    if ($initial->{requested_work} && unlink "$ENV{FIXTURE}/stall-setup") {
        sleep 15;
        die "Setup deadline did not interrupt the attempt";
    }
    my $reason = 'Produce the requested statement.';
    if ($initial->{reconciliation}) {
        my $impact = JSON::PP->new->decode($initial->{reconciliation});
        die unless $impact->{spec} eq $initial->{spec};
        if ($impact->{base}) {
            my @features = map { $_->{id} } grep { $_->{kind} eq 'feature' } @{$impact->{affected}};
            $reason = 'Keep the theme. Recheck rounding for ' . join(', ',@features);
        }
    }
    my $catalog = $ctx->{workflow_catalog};
    my $selected = $catalog->{workflows}{implementation};
    if (!$selected || ($initial->{requested_work} && $selected->{artifact}{id} eq 'document-delivery')) {
        die unless $catalog->{verification}{attempt_timeout_seconds} == 2;
        my $artifact = ($selected || $catalog->{examples}{'document-delivery'})->{artifact};
        if ($selected) {
            $artifact->{id} = 'corrected-statement';
            $artifact->{policy}{states}{review}{prompt} .= ' Compare the final row IDs.';
        }
        $result = {outcome=>'change',refs=>{proposal=>encode_json({selection=>'implementation',
            expected=>($selected ? $selected->{revision} : undef),artifact=>$artifact})}};
    } else {
        $result = {outcome=>'ready',refs=>{plan=>encode_json({selections=>['implementation'],rationale=>$reason})}};
    }
} elsif ($visit eq 'assess') {
    my $prior = decode_json($initial->{evidence});
    die unless $prior->{requested_work} eq $initial->{requested_work}
        && $prior->{checks}[-1]{status} eq 'unresolved';
    $result = {outcome=>'ready',refs=>{plan=>encode_json({selections=>['supplement'],
        rationale=>'Verify the retained statement with the separately configured review policy.'})}};
} elsif ($visit eq 'write') {
    my $candidate;
    if ($initial->{previous}) {
        my $prior = decode_json($initial->{evidence});
        $candidate = $prior->{checks}[-1]{candidate};
    } else {
        open STDIN,'<',"$ENV{FIXTURE}/sample" or die $!;
        $candidate = decode_json(call(qw(executor put)))->{ref};
    }
    $result = {outcome=>'submitted',refs=>{candidate=>$candidate}};
} elsif ($visit eq 'review') {
    my $candidate = $ctx->{refs}{candidate};
    my $body = call('executor','get',$candidate);
    die unless $body eq 'Rows 1, 2 and 3.';
    my $request = $initial->{work_request} ? JSON::PP->new->decode($initial->{work_request}) : undef;
    my $stall = -f "$ENV{FIXTURE}/stall";
    if ($stall || (-f "$ENV{FIXTURE}/exhaust" && $request && !$initial->{previous}
        && grep { $_ eq 'export' } @{$request->{entities}})) {
        unlink "$ENV{FIXTURE}/stall" or die $! if $stall;
        open my $usage,'>',$ENV{SERVITOR_USAGE_FILE} or die $!;
        print {$usage} '{"tokens":17}';
        close $usage or die $!;
        sleep 10;
    } elsif (-f "$ENV{FIXTURE}/control") {
        die if exists $ctx->{delivery_check}{attempt_timeout_seconds};
        sleep 3;
        unlink "$ENV{FIXTURE}/control" or die $!;
    }
    my @entities = $request ? @{$request->{entities}} : qw(export report import ledger theme);
    my $report = {version=>1,spec=>$initial->{spec},candidate=>$candidate,
        ($initial->{requested_work} ? (requested_work=>$initial->{requested_work},work_digest=>$ctx->{delivery_check}{work_digest}) : ()),
        observations=>[map { +{obligations=>$ctx->{delivery_check}{obligations},entities=>[$_],
            outcome=>'pass',detail=>"$_ checked against $body"} } @entities]};
    # Replay an old passing verification for the same candidate once.
    if ($initial->{spec} =~ /:2\z/ && -f "$ENV{FIXTURE}/stale") {
        open my $old,'<',"$ENV{FIXTURE}/stale" or die $!;
        $report = decode_json(<$old>);
        unlink "$ENV{FIXTURE}/stale" or die $!;
    }
    $result = {outcome=>'verified',refs=>{verification=>encode_json($report)}};
} else {
    open my $file,'<',"$ENV{FIXTURE}/result" or die $!;
    $result = decode_json(<$file>);
}
open my $out,'>',$ENV{SERVITOR_RESULT_FILE} or die $!;
print {$out} encode_json($result);
SCRIPT
put('sample','Rows 1, 2 and 3.');
one(qw(init --provider mock --executable fixture --subscription));
my $path = '.servitor/workflows.json';
sub registry {
    open my $fh,'<',$path or die $!;
    return decode_json(do { local $/; <$fh> });
}
sub budget {
    my ($seconds) = @_;
    my $registry = registry();
    if (defined $seconds) { $registry->{verification} = {attempt_timeout_seconds=>$seconds} }
    else { delete $registry->{verification} }
    put($path,$registry);
}
budget(2);
my $setup_path = registry()->{workflows}{setup};
my $designer_artifact = ServitorRunner::read_record($setup_path);
my $recovery = $designer_artifact->{policy}{states}{design}{recovery};
@$recovery{qw(attempt_timeout_seconds timeout_retries)} = (2,1);
put($setup_path,$designer_artifact);
sub brief {
    my ($id,$brief,$result) = @_;
    put('brief',{id=>$id,title=>'Invoices',brief=>$brief});
    put('result',$result);
    one(qw(project brief --file brief));
    return one(qw(workflow instance show --id),$id)->{authorization_id};
}
sub diagnostic {
    my ($instance,$why) = @_;
    until_event('transition_receipt');
    my $last = (rows(qw(workflow transition history --id),$instance))[-1];
    like($last->{refs}{diagnostic},$why,'correct unsafe routing in Telos');
}
my $run = brief('start','Produce a complete statement.',$work);
diagnostic('start',qr/approved Project revision/);
put('result',$ready);
until_event('successor_started');
put('result',{outcome=>'propose',refs=>{draft=>'Statement of invoices.'}});
my $decision = until_event('decision_requested')->{decision};
my $review = one(qw(workflow decision show --id),$decision);
put('approval',{expected=>$review->{visit},subject=>$review->{request}{subject},operation_id=>'sign',choice=>'approve'});
one(qw(workflow decision respond --id),$decision,qw(--file approval));
until_event('idle');
my $before = one(qw(project deliveries));
is($before->{status},'verified','initial delivery verified');
my ($review_stage) = grep { $_->{stage} eq 'review' } @{one(qw(workflow check implementation))->{stages}};
is($review_stage->{attempt_timeout_seconds},2,'new Setup installation inherits the Project budget');
my @history = rows(qw(telos event list));
my $db = "$ENV{XDG_STATE_HOME}/servitor/telos.sqlite3";
system('sqlite3',$db,'DROP TABLE work_requests; PRAGMA user_version=9;') == 0 or die;
is(scalar rows(qw(telos work list)),0,'schema 9 upgrade does not fabricate earlier requests');
my $next = brief('repair','The prototype drops the last row.',{outcome=>'work',refs=>{
    request=>$json->encode({%$request,quote=>'Add PDF output.'})}});
isnt($next,$run,'the follow-up has its own Run');
diagnostic('repair',qr/Quote the existing commitment/);
is(scalar rows(qw(telos work list)),0,'invalid claim opened no Work');
put('result',$work);
my $record = until_event('successor_started')->{detail};
my $prepared = one(qw(workflow instance show --id),$record)->{refs};
is($prepared->{approval},$decision,'source approval comes from the pinned publication');
like($prepared->{candidate},qr/^sha256:/,'controller derived the request identity');
until_event('effect_apply_intent');
my $action = (grep { $_->{instance} eq $record } rows(qw(action list)))[0];
my $effect = one(qw(action show),$action->{id})->{data}{effect};
sub adapter {
    my ($op,$intent) = @_;
    my ($status,$out,$err) = WorkflowCheck::command(encode_json($intent),$intent->{adapter},$op);
    die $err if $status;
    return decode_json($out);
}
my $workflow_db = "$ENV{XDG_STATE_HOME}/servitor/workflow.sqlite3";
my $rename_decision = sub {
    my ($from,$to) = @_;
    system('sqlite3',$workflow_db,"UPDATE operator_decisions SET id='$to' WHERE id='$from'") == 0 or die;
};
$rename_decision->($decision,'missing');
eval { adapter('apply',$effect) };
like($@,qr/No reviewed Project publication/,'a dangling approval cannot authorize new Work');
$rename_decision->('missing',$decision);
my $receipt = adapter('apply',$effect);
$rename_decision->($decision,'missing');
is_deeply(adapter('apply',$effect),$receipt,'lost acknowledgement recovers existing Work without a new grant');
$rename_decision->('missing',$decision);
is_deeply(adapter('apply',$effect),$receipt,'replay after losing acknowledgement creates no duplicate');
my $other = $json->decode($effect->{inputs}{request});
$other->{criteria} = 'Different criteria';
my $conflict = {%$effect,inputs=>{request=>$json->encode($other)},
    candidate=>'sha256:' . TelosObligations::digest($other)};
is(adapter('observe',$conflict)->{state},'conflict','same operation cannot stand for different criteria');
my $pending = one(qw(project deliveries));
is($pending->{status},'incomplete','past delivery cannot satisfy newly opened Work');
is_deeply($pending->{pending_work},[$receipt->{release}],'reports the request before workflow selection');
my @accept = (qw(telos work accept --id),$effect->{operation_id},qw(--expected 1 --verified-delivery --rationale-file sample));
my @delegate = qw(--authority policy:review);
my ($premature) = WorkflowCheck::command('',$cli,@accept,@delegate);
ok($premature,'earlier verification without the Work binding cannot authorize acceptance');
my $setup = until_event('successor_started')->{detail};
put('stall-setup','once');
my $setup_action = until_event('timeout_retry')->{action};
my $retrying = one(qw(action show),$setup_action);
is($retrying->{instance},$setup,'corrective Setup retries the same visit');
is($retrying->{data}{initial_refs}{requested_work},$receipt->{release},'Setup preserves the original Work');
is($retrying->{data}{initial_refs}{approval},$decision,'Setup preserves approval');
until_event('selection_activated');
my $resumed = one(qw(action show),$setup_action)->{data};
is($resumed->{authorization_id},$next,'replacement kept the original Run');
is_deeply($resumed->{workflow_catalog},$retrying->{data}{workflow_catalog},'pinned catalog reaches the replacement');
is($resumed->{result}{outcome},'change','fresh designer submitted the revision');
is(one(qw(run sessions),$resumed->{run_id})->{session_mode},'fresh','Setup restarts fresh');
my $revised = one(qw(workflow catalog))->{workflows}{implementation}{artifact};
is($revised->{id},'corrected-statement','Setup revised the delivery workflow');
ok(!exists $revised->{policy}{states}{review}{delivery_check}{attempt_timeout_seconds},
    'Project policy stays out of the stored artifact');
budget(undef); # The already selected delivery must retain the ceiling.
put('stall','once');
until_event('idle');
my @items = rows(qw(telos work list));
is(scalar @items,1,'one correction for the original Project revision');
my $item = $items[0];
is($item->{ref},$receipt->{release},'observed the original receipt');
is($item->{instructions},$request->{instructions},'Unicode instructions survive the effect');
is_deeply($item->{work_request}{pins},[map { +{id=>$_,revision=>1,relation=>/export|report/ ? 'direct':'dependency'} }
    qw(export import ledger report)],'two direct Features and shared transitive Systems pinned once, even with a cycle');
is_deeply(one(qw(telos resolve --ref),$item->{ref})->{work_request},$item->{work_request},'resolve includes the exact basis');
my $report = one(qw(project deliveries));
ok(!exists $report->{pending_work},'dispatch clears the pending reference');
is($report->{status},'verified','corrected delivery verified');
my ($member) = grep { $_->{requested_work} } @{$report->{workflows}};
is($member->{checks}[-1]{requested_work},$item->{ref},'independent check refers to the same Work');
is_deeply([map { $_->{status} } @{$member->{checks}}],[qw(incomplete verified)],
    'one timed-out check followed by automatic verification');
like($member->{checks}[0]{gap},qr/2s attempt limit/,'the selected budget survives a registry change');
my ($stopped,$repeat) = map { one(qw(action show),$_->{action})->{data} } @{$member->{checks}};
is($stopped->{refs}{candidate},$member->{deliverable}{ref},'stopped check saw the delivered candidate');
is($repeat->{refs}{candidate},$stopped->{refs}{candidate},'repeat checks the same bytes');
is_deeply($repeat->{initial_refs},$stopped->{initial_refs},'same publication, approval, Work and contract revisions');
is($repeat->{initial_refs}{approval},$decision,'original approval retained');
is($repeat->{initial_refs}{requested_work},$item->{ref},'no second Work request');
is_deeply($json->decode($repeat->{initial_refs}{work_request})->{pins},$item->{work_request}{pins},
    'direct and dependency revisions reach the fresh check');
my $session = one(qw(run sessions),$repeat->{run_id});
ok(!$session->{source_attempt_id} && $session->{attempt_id} ne $stopped->{attempt_id},'fresh verifier session');
my @charges = grep { $_->{attempt_id} eq $stopped->{attempt_id} } rows(qw(authorization launches --id),$next);
is(scalar @charges,1,'stopped visit charged to the corrective Run once');
is_deeply([@{$charges[0]}{qw(exit_status usage_state metrics)}],[124,'reported',{tokens=>17}],
    'stopped verifier retains its reported usage');
is(one(qw(run progress),$repeat->{run_id})->{attempt}{usage_state},'missing','unreported usage remains unknown');
for my $id ($setup,$member->{instance}) {
    my $instance = one(qw(workflow instance show --id),$id);
    is($instance->{authorization_id},$next,'no spending from the original Run');
    is($instance->{refs}{requested_work},$item->{ref},'Work follows the handoff');
    is_deeply($json->decode($instance->{refs}{work_request}),$item->{work_request},'criteria and context available at dispatch');
}
my $trace = one(qw(trace --work),$item->{ref});
my $origin = {map { $_=>$item->{work_request}{$_} } qw(kind approval quote basis)};
is_deeply($trace->{work}{origin},$origin,'trace explains the existing obligation behind the request');
is_deeply(one(qw(trace --instance),$member->{instance})->{work}{origin},$origin,
    'trace by delivery instance retains the same origin');
ok(!exists $trace->{work}{acceptance},'delivery has no implicit acceptance');
is_deeply([sort map { $_->{id} } @{$trace->{visits}}],[sort ($setup,$member->{instance})],
    'trace includes planning and independent delivery without a task workspace');
is_deeply([rows(qw(telos event list))],\@history,'no republication');
is(scalar rows(qw(workflow decision list)),1,'no repeat approval');
is($item->{state},'open','delivery alone does not accept Work');
my ($unsigned) = WorkflowCheck::command('',$cli,@accept);
ok($unsigned,'acceptance based on delivery requires explicit authority');
my $accepted = one(@accept,@delegate);
is($accepted->{authority},'policy:review','delegated decision stays attributable');
my $closed = one(qw(trace --work),$item->{ref});
is_deeply($closed->{work}{acceptance},{map { $_=>$accepted->{$_} } qw(decided_at authority evidence_ids)},
    'trace identifies the decision and the exact evidence it used');
is_deeply($closed->{work}{origin},$origin,'acceptance preserves the original authority');
my ($proof) = rows(qw(telos evidence list --work-id),$item->{id});
is_deeply($accepted->{evidence_ids},[$proof->{id}],'acceptance points to the exact verification');
is($proof->{ref},$member->{checks}[-1]{action},'actual verifier action is the evidence reference');
is_deeply($proof->{contract_scope}{pins},$item->{work_request}{pins},'evidence carries the pinned Work scope');
is($json->decode($proof->{note})->{candidate},$member->{deliverable}{ref},'candidate persisted with decision');
my ($repeated) = WorkflowCheck::command('',$cli,@accept,@delegate);
ok($repeated,'closed Work cannot receive a second decision');
is(scalar rows(qw(telos evidence list --work-id),$item->{id}),1,'no duplicate evidence');

# Keep a review on the old ledger open across publication. First deliver
# an unrelated correction to distinguish useful evidence from stale checks.
my $theme = {%$request,quote=>'Use dark mode.',entities=>['theme'],instructions=>'Fix dark mode.',
    criteria=>'Use the approved theme.',basis=>'Feedback on the theme.'};
put('control','once');
brief('appearance','Fix dark mode.',{outcome=>'work',refs=>{request=>$json->encode($theme)}});
until_event('idle');
ok(!-e 'control','next selection without a ceiling can exceed the old limit');
my ($control) = grep { $_->{requested_work} && $_->{requested_work} ne $item->{ref} }
    @{one(qw(project deliveries))->{workflows}};
is_deeply([map { $_->{status} } @{$control->{checks}}],['verified'],'untimed verification completes in one visit');
my $hold_at = <<'AT';
#!/bin/bash
# Like at, preserve the submitting process's exported Servitor variables.
{
    for name in "${!SERVITOR_@}"; do printf 'export %s=%q\n' "$name" "${!name}"; done
    cat
} > "$FIXTURE/held"
echo 'job 1 at now' >&2
AT
sub hold_review {
    my ($run) = @_;
    until_event('transition_receipt',sub {
        my $action = one(qw(action show),$_[0]{action})->{data};
        return ($action->{authorization_id}//'') eq $run && $action->{visit} eq 'write';
    });
    unlink 'held' or die $! if -e 'held';
    put('at',$hold_at,1);
    until_event('waiting');
    put('at',$run_at,1);
    ok(-s 'held','queued a fresh verifier invocation');
}
hold_review(brief('second-repair','The last row is sometimes lost.',$work));
$contracts->{entities}[2]{operator} = 'Round each invoice before summing.';
$ready->{refs}{contracts} = $json->encode($contracts);
brief('rounding','Change ledger rounding.',$ready);
until_event('successor_started');
put('result',{outcome=>'propose',refs=>{draft=>'Statement of invoices.'}});
my $approval = until_event('decision_requested')->{decision};
my $change = one(qw(workflow decision show --id),$approval);
put('approval',{expected=>$change->{visit},subject=>$change->{request}{subject},operation_id=>'sign-ledger',choice=>'approve'});
one(qw(workflow decision respond --id),$approval,qw(--file approval));
my $designer = until_event('subscription_started')->{instance};
my $refs = one(qw(workflow instance show --id),$designer)->{refs};
my $snapshot = $json->decode($refs->{reconciliation});
is($snapshot->{spec},$refs->{spec},'Setup receives the exact approved target');
is_deeply($snapshot,one(qw(project reconcile)),'workflow receives the same evidence visible at intake');
is_deeply([map { $_->{id} } @{$snapshot->{affected}}],[qw(export import ledger report)],
    'both Features affected through a shared System, cycle terminates and theme unaffected');
my ($changed) = grep { $_->{reason} eq 'changed' } @{$snapshot->{affected}};
is_deeply($changed->{changes},[{kind=>'operator',change=>'changed'}],
    'Setup can distinguish a change to the ledger promise from a technical edit');
my ($initial_delivery) = grep { !$_->{work} } @{$snapshot->{deliveries}};
my %findings = map { $_->{entities}[0]=>$_ } @{$initial_delivery->{coverage}};
is($findings{theme}{applicability},'unchanged','retain an unrelated finding in the same initial delivery');
is_deeply($findings{export}{changed_pins},['ledger'],'initial export evidence follows the ledger dependency');
is($initial_delivery->{applicability},'recheck','an unchanged sibling cannot carry a mixed result');
my ($late) = grep { $_->{historical_status} eq 'incomplete' } @{$snapshot->{deliveries}};
is($late->{applicability},'recheck','in-flight work visibly affected');
is(one(qw(project deliveries --spec),$refs->{spec})->{status},'incomplete','no older evidence counts as new delivery');
put('stale',$member->{checks}[-1]{verification});
system('bash','held') == 0 or die 'held review failed';
until_event('idle');
my $current = one(qw(project deliveries --spec),$refs->{spec});
is_deeply([map { $_->{status} } @{$current->{workflows}[0]{checks}}],[qw(incomplete verified)],
    'even for identical output the old verification fails and a fresh review succeeds');
my @steps = rows(qw(workflow transition history --id),$designer);
is($steps[-1]{refs}{rationale},'Keep the theme. Recheck rounding for export, report',
    'configured designer records its own reassessment');
my $fresh = one(qw(project reconcile));
my %by_work = map { $_->{work}=>$_ } grep { defined $_->{work} } @{$fresh->{deliveries}};
is($by_work{$late->{work}}{historical_status},'verified','late receipt remains a valid historical success');
is($by_work{$late->{work}}{applicability},'recheck','late success cannot satisfy the new contract');
is($by_work{$item->{ref}}{action},$member->{checks}[-1]{action},'original evidence still inspectable');
my ($unaffected) = grep { $_->{entities}[0] eq 'theme' } @{$fresh->{work}};
is($by_work{$unaffected->{work}}{applicability},'unchanged','unrelated verified delivery retained');
is_deeply($json->decode(one(qw(workflow instance show --id),$designer)->{refs}{reconciliation}),
    $snapshot,'late receipt cannot rewrite the original planning inputs');
is_deeply(one(qw(project reconcile --revision 1))->{work},[],'earlier target excludes later revisions');

subtest 'Exhausted verification remains scoped and recoverable' => sub {
    budget(2);
    my $affected = brief('exhaust-verification','Restore the last row in the revised statement.',$work);
    hold_review($affected);
    rename 'held','invoice-review' or die $!;
    my @report = (qw(project deliveries --spec),$refs->{spec});
    my ($held) = grep { $_->{authorization_id} eq $affected } @{one(@report)->{workflows}};
    is($held->{state},'review','first corrective verifier is held before it runs');
    is_deeply($held->{checks},[],'no check result while the verifier waits');

    my $registry = registry();
    delete $registry->{verification};
    $registry->{workflows}{supplement} = '.servitor/examples/document-delivery.json';
    put($path,$registry);
    put('exhaust','every eligible visit');
    my $independent = brief('independent-theme','Correct the dark mode appearance.',{outcome=>'work',
        refs=>{request=>$json->encode($theme)}});
    hold_review($independent);
    my ($sibling) = grep { $_->{authorization_id} eq $independent } @{one(@report)->{workflows}};
    is($sibling->{state},'review','independent Work reaches review before the first verifier runs');
    isnt($sibling->{requested_work},$held->{requested_work},'independent delivery has its own Work');

    is(system('bash','invoice-review'),124 << 8,'held verifier exits at its pinned deadline');
    until_event('quiescence_offered');
    my $incomplete = one(@report);
    is($incomplete->{status},'incomplete','the report remains incomplete while verification is outstanding');
    my ($stalled) = grep { $_->{instance} eq $held->{instance} } @{$incomplete->{workflows}};
    is($stalled->{state},'unresolved','selected workflow reaches its non-success terminal state');
    is_deeply([map { $_->{status} } @{$stalled->{checks}}],[qw(incomplete incomplete unresolved)],
        'two follow-ups allowed and no fourth verifier');
    my $candidate = $stalled->{checks}[0]{candidate};
    for my $check (@{$stalled->{checks}}) {
        like($check->{gap},qr/2s attempt limit/,'each attempt reached the pinned Project limit');
        is_deeply([@$check{qw(approval candidate requested_work verification)}],
            [$approval,$candidate,$held->{requested_work},undef],'the timed-out check retains its scope and no passing evidence');
    }
    my ($artifact_status,$bytes) = WorkflowCheck::command('',$cli,'executor','get',$candidate);
    is_deeply([$artifact_status,$bytes],[0,'Rows 1, 2 and 3.'],'stalled candidate remains retrievable');
    my @attempts = grep { ($_->{exit_status}//0) == 124 } rows(qw(authorization launches --id),$affected);
    is_deeply([map { [$_->{usage_state},$_->{metrics}{tokens}] } @attempts],
        [map { ['reported',17] } 1..3],'all three interrupted attempts report usage');
    is(one(qw(authorization balance --id),$affected)->{resources}{subscription}{pending},0,
        'all reservations released before Improvement starts');

    my $observer = until_event('subscription_started')->{instance};
    my $visit = one(qw(workflow instance show --id),$observer);
    is($visit->{authorization_id},$affected,'Improvement retains the corrective Run');
    is_deeply([@{$visit->{refs}}{qw(spec approval requested_work previous)}],
        [$refs->{spec},$approval,$held->{requested_work},$held->{instance}],
        'Improvement receives the original publication and Work binding');
    is_deeply($json->decode($visit->{refs}{evidence}),$stalled,'Improvement sees all gaps and the retained candidate');
    until_event('waiting');
    my $recovered = one(@report);
    my ($replacement) = grep { $_->{authorization_id} eq $affected } @{$recovered->{workflows}};
    is($replacement->{selection},'supplement','configured Improvement chooses a different workflow');
    is_deeply([$replacement->{status},$replacement->{deliverable}{ref},$replacement->{requested_work}],
        ['verified',$candidate,$held->{requested_work}],'fresh verification recovers the original correction');
    is_deeply($replacement->{previous},$stalled,'all prior gaps stay in delivery history');
    is_deeply((grep { $_->{authorization_id} eq $independent } @{$recovered->{workflows}})[0],
        $sibling,'Improvement leaves the active independent delivery intact');
    is(system('bash','held'),0,'independent verifier completes after Improvement');
    until_event('idle');
    is(one(@report)->{status},'verified','both independent deliveries verify');
    is(one(qw(authorization balance --id),$affected)->{resources}{subscription}{pending},0,
        'recovery leaves no pending reservation');
    is(one('step')->{status},'idle','another idle pass never repeats recovery');
    unlink 'exhaust' or die $!;
};

subtest 'Superseded corrective Work cannot be recovered' => sub {
    for my $phase (qw(before-offer offered queued)) {
        budget(2);
        put('exhaust','every eligible visit');
        my $run = brief("stale-$phase",'Restore the last row in the revised statement.',$work);
        until_event('transition_receipt',sub {
            my $action = one(qw(action show),$_[0]{action})->{data};
            return ($action->{authorization_id}//'') eq $run && ($action->{result}{outcome}//'') eq 'unresolved';
        });
        my @report = (qw(project deliveries --spec),$refs->{spec});
        my ($stalled) = grep { $_->{authorization_id} eq $run } @{one(@report)->{workflows}};
        is($stalled->{state},'unresolved',"$phase has an exhausted correction");
        until_event('quiescence_offered') if $phase ne 'before-offer';
        if ($phase eq 'queued') {
            until_event('subscription_started');
            unlink 'held' or die $! if -e 'held';
            put('at',$hold_at,1);
            until_event('waiting');
            put('at',$run_at,1);
            ok(-s 'held','the assessor has a queued launch');
        }

        my ($id) = $stalled->{requested_work} =~ /\Atelos:work:([^:]+):1\z/ or die 'Missing Work';
        my @launches = rows(qw(authorization launches --id),$run);
        is(one(qw(telos work supersede --id),$id,qw(--expected 1))->{state},'superseded',"$phase Work superseded");
        is(system('bash','held'),1 << 8,'queued assessor is denied provider entry') if $phase eq 'queued';
        until_event('subscription_ignored') if $phase eq 'offered';
        my @events;
        for (1..80) {
            my $step = one('step');
            push @events,$step->{event} if $step->{event};
            last if ($step->{status}//'') eq 'idle';
            die encode_json($step) if $_ == 80 || ($step->{event}//'') eq 'blocked';
        }
        ok(!grep({ $_ eq 'quiescence_offered' || $_ eq 'subscription_started' } @events),
            "$phase does not start another recovery");
        my @after = rows(qw(authorization launches --id),$run);
        is_deeply([sort map { $_->{launch_id} } @after],[sort map { $_->{launch_id} } @launches],
            "$phase creates no further launches");
        is_deeply([grep { $_->{attempt_id} } @after],[grep { $_->{attempt_id} } @launches],
            "$phase uses no further provider attempts");
        my ($historical) = grep { $_->{authorization_id} eq $run } @{one(@report)->{workflows}};
        is_deeply($historical,$stalled,"$phase preserves the historical gaps");
        unlink 'exhaust' or die $!;
    }
};

subtest 'Withdrawing a queued ordinary correction prevents writing and verification' => sub {
    budget(2);
    my $run = brief('withdraw-writer','Restore the last row in the revised statement.',$work);
    until_event('selection_activated');
    unlink 'held' or die $! if -e 'held';
    put('at',$hold_at,1);
    until_event('waiting');
    put('at',$run_at,1);
    ok(-s 'held','writer queued');
    my @report = (qw(project deliveries --spec),$refs->{spec});
    my ($delivery) = grep { $_->{authorization_id} eq $run } @{one(@report)->{workflows}};
    my ($id) = $delivery->{requested_work} =~ /\Atelos:work:([^:]+):1\z/ or die 'Missing Work';
    my @attempts = grep { $_->{attempt_id} } rows(qw(authorization launches --id),$run);
    is(one(qw(telos work supersede --id),$id,qw(--expected 1))->{state},'superseded','withdraw correction');
    is(system('bash','held'),1 << 8,'queued writer denied provider entry');
    until_event('idle');
    is_deeply([grep { $_->{attempt_id} } rows(qw(authorization launches --id),$run)],
        \@attempts,'no new provider attempts');
    my ($history) = grep { $_->{authorization_id} eq $run } @{one(@report)->{workflows}};
    isnt($history->{status},'verified','withdrawn correction cannot become verified');
};

my $work_count = scalar rows(qw(telos work list));
brief('feature','The prototype should also export PDF.',$ready);
until_event('successor_started');
put('result',{outcome=>'propose',refs=>{draft=>'Statement of invoices with PDF export.'}});
my $amend = until_event('decision_requested');
like(one(qw(workflow decision show --id),$amend->{decision})->{request}{preview},qr/PDF/,'new capability goes to review');
is(scalar rows(qw(telos work list)),$work_count,'no Work opened from an unapproved proposal');
done_testing;
