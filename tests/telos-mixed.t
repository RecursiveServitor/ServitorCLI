#!/usr/bin/env perl
use strict;
use warnings;
use File::Temp qw(tempdir);
use FindBin;
use lib "$FindBin::Bin/../lib";
use Digest::SHA qw(sha256_hex);
use JSON::PP;
use Test::More;
use WorkflowCheck ();

my $cli = "$FindBin::Bin/../bin/servitor";
my $dir = tempdir(CLEANUP=>1);
END { chdir '/' }
delete @ENV{grep { /^SERVITOR_/ } keys %ENV};
local $ENV{FIXTURE} = $dir;
local $ENV{XDG_STATE_HOME} = "$dir/state";
local $ENV{PATH} = "$dir:$ENV{PATH}";
my $json = JSON::PP->new->canonical;
chdir $dir or die $!;
sub put {
    my ($file,$body,$executable) = @_;
    open my $fh,'>:raw',$file or die $!;
    print {$fh} ref $body ? encode_json($body) : $body;
    close $fh or die $!;
    chmod 0700,$file or die $! if $executable;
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
sub instance { one(qw(workflow instance show --id),$_[0]) }
sub history { [rows(qw(workflow transition history --id),$_[0])] }
sub advance {
    my ($event) = @_;
    for (1..140) {
        my $step = one('step');
        my $got = $step->{event}//$step->{status}//'';
        return $step if $got eq $event;
        die "Expected $event: ".encode_json($step) if $got =~ /blocked|failed|recovery|idle/;
    }
    die "Never reached $event\n";
}
sub brief {
    my ($id,$text,$result) = @_;
    put('brief',{id=>$id,title=>'Invoices',brief=>$text});
    put('interpret',$result);
    return one(qw(project brief --file brief))->{authorization_id};
}
sub respond {
    my ($decision,$choice,$text) = @_;
    put('reply',{operation_id=>"reply-$decision->{id}",expected=>$decision->{visit},
        subject=>$decision->{request}{subject},choice=>$choice,defined($text) ? (text=>$text) : ()});
    one(qw(workflow decision respond --id),$decision->{id},qw(--file reply));
}
sub decision { one(qw(workflow decision list --open)) }

# Hold only the Work review, allowing the other branch to run and publish.
put('at',<<'AT',1);
#!/bin/bash
if perl -MJSON::PP -0777 -e 'my $r=decode_json(<>); exit !($r->{visit} eq "review" && $r->{initial_refs}{requested_work})' "$SERVITOR_EXECUTOR_REQUEST"; then
    {
        for name in "${!SERVITOR_@}"; do printf 'export %s=%q\n' "$name" "${!name}"; done
        cat
    } > "$FIXTURE/held"
else
    sh || :
fi
echo 'job 1 at now' >&2
AT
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
my $base = $ctx->{initial_refs};
my $result;
if ($visit eq 'interpret') {
    open my $fh,'<',"$ENV{FIXTURE}/interpret" or die $!;
    $result = decode_json(<$fh>);
} elsif ($visit eq 'split') {
    die 'Untrusted decomposition' if exists $base->{contracts};
    die 'Missing repair' unless $base->{parallel_request};
    open my $fh,'<',"$ENV{FIXTURE}/partition" or die $!;
    $result = decode_json(<$fh>);
} elsif ($visit eq 'draft') {
    $result = {outcome=>'propose',refs=>{draft=>$base->{intent}}};
} elsif ($visit eq 'design') {
    $result = {outcome=>'ready',refs=>{plan=>encode_json({selections=>['implementation'],rationale=>'Check the specified rows.'})}};
} elsif ($visit eq 'write') {
    my $new = $base->{spec_body} =~ /PDF/;
    die 'New feature reached correction' if $base->{requested_work} && $new;
    open STDIN,'<',"$ENV{FIXTURE}/".($new ? 'new' : 'old') or die $!;
    $result = {outcome=>'submitted',refs=>{candidate=>decode_json(call(qw(executor put)))->{ref}}};
} elsif ($visit eq 'review') {
    my $candidate = $ctx->{refs}{candidate};
    my $body = call('executor','get',$candidate);
    die unless $body eq ($base->{spec_body} =~ /PDF/ ? 'Rows 1-3 and PDF' : 'Rows 1-3');
    my @ids = $base->{requested_work} ? ('export') : map { $_->{id} } @{decode_json($base->{contracts})->{entities}};
    my $report = {version=>1,spec=>$base->{spec},candidate=>$candidate,
        ($base->{requested_work} ? (requested_work=>$base->{requested_work},work_digest=>$ctx->{delivery_check}{work_digest}) : ()),
        observations=>[map { +{obligations=>$ctx->{delivery_check}{obligations},entities=>[$_],
            outcome=>'pass',detail=>"$_ checked against $body"} } @ids]};
    $result = {outcome=>'verified',refs=>{verification=>encode_json($report)}};
} else { die $visit }
open my $out,'>',$ENV{SERVITOR_RESULT_FILE} or die $!;
print {$out} encode_json($result);
SCRIPT
put('old','Rows 1-3');
put('new','Rows 1-3 and PDF');
one(qw(init --provider mock --executable fixture --subscription));
my $path = '.servitor/workflows.json';
my $registry = read_json($path);
$registry->{workflows}{implementation} = '.servitor/examples/document-delivery.json';
put($path,$registry);
ok(one(qw(workflow check telos))->{ok},'starter validates both destinations');

my $quote = 'Export every matching row.';
my $source = {id=>'ledger',kind=>'system',operator=>'Retain all rows.',depends_on=>[],technical=>[]};
my $export = {id=>'export',kind=>'feature',operator=>$quote,depends_on=>['ledger'],technical=>[]};
my $pdf = {id=>'pdf',kind=>'feature',operator=>'Offer PDF export.',depends_on=>['ledger'],technical=>[]};
sub graph { $json->encode({version=>1,entities=>[@_],retired=>[]}) }
my $authority = {version=>1,decisions=>[],technical=>[]};
my $ready = {outcome=>'ready',refs=>{intent=>'Produce invoices.',basis=>'Brief',deliverables=>'All rows',
    authority=>$json->encode($authority),contracts=>graph($source,$export)}};
my $initial = brief('original','Export every matching row.',$ready);
advance('decision_requested');
my $approval = decision();
respond($approval,'approve');
advance('idle');
my $base = one(qw(project deliveries));
is($base->{status},'verified','original approval delivered');
my $request = {kind=>'correction',quote=>$quote,basis=>'Missing rows must be restored regardless of output format.',
    instructions=>'Restore the last row.',criteria=>'Compare all row IDs.',entities=>['export']};
my $wording = 'Fix the missing last row and add PDF export.';
my $mixed = {outcome=>'mixed',refs=>{%{$ready->{refs}},intent=>'Produce invoices including PDF.',
    contracts=>graph($source,$export,$pdf),request=>$json->encode($request),
    authority=>$json->encode({%$authority,decisions=>[{id=>'format',kind=>'requirement',value=>'PDF',basis=>'New request'}]}),
    work_approval=>'forged',work_authority=>'forged',work_contracts=>'forged',run_overrides=>'forged'}};

# Projects can keep the same brief together under a single review.
my $file = '.servitor/workflows/telos.json';
my $starter = read_json($file);
my $custom = decode_json(encode_json($starter));
my $states = $custom->{policy}{states};
for my $outcome (qw(mixed work_question)) {
    delete $states->{interpret}{outcomes}{$outcome};
    delete $states->{interpret}{result_interpreters}{$outcome};
}
delete @$states{qw(split split_question)};
my $def = $custom->{definition};
my %removed = map { $_=>1 } qw(split split_question);
$def->{states} = [grep { !$removed{$_} } @{$def->{states}}];
$def->{transitions} = [grep { !$removed{$_->{from}} && !$removed{$_->{to}} } @{$def->{transitions}}];
$states->{interpret}{prompt} = 'For a combined request, propose the whole change for review.';
put($file,$custom);
ok(one(qw(workflow check telos))->{ok},'review-only handling for mixed briefs is valid');
my $all = $mixed->{refs};
my %proposal = map { $_=>$all->{$_} } qw(intent basis deliverables contracts authority);
brief('together',$wording,{outcome=>'ready',refs=>\%proposal});
advance('decision_requested');
like(decision()->{request}{preview},qr/PDF/,'same brief can go through a single review');
is(scalar rows(qw(telos work list)),0,'whole proposal opens no Work');
respond(decision(),'reconsider','Drop this proposal.');
put('interpret',{outcome=>'ask',refs=>{intent=>'No change.',basis=>'Feedback',question=>'End this proposal?'}});
advance('decision_requested');
respond(decision(),'stop');
advance('idle');

my $open = 'Fix the missing last row and add a printable export.';
my $ask = {intent=>'Restore all rows. Add a printable format.',basis=>'The recipient must choose a format.',
    question=>'Does the printer need PDF or plain text?'};
my $parallel = {outcome=>'work_question',refs=>{%$ask,request=>$json->encode($request),
    contracts=>'forged',authority=>'forged',work_approval=>'forged',run_overrides=>'forged'}};
for my $case (qw(together dependent)) {
    put($file,$starter) if $case eq 'dependent';
    brief("hold-$case",$case eq 'together' ? $open : 'Only repair the row if the new print format needs it.',
        {outcome=>'ask',refs=>{%$ask,request=>$json->encode($request)}});
    advance('decision_requested');
    is(decision()->{instance},"hold-$case","$case question stays in the original interview");
    is(scalar rows(qw(telos work list)),0,'a request field alone never dispatches Work');
    respond(decision(),'stop');
    advance('idle');
}

my $index = 0;
for my $case (qw(stop answer inline partition approve)) {
    ++$index;
    my $id = "both-$index";
    my $separate = $case eq 'partition';
    my $question = $case eq 'answer' || $case eq 'stop';
    if ($separate) {
        $registry->{workflows}{partition} = 'builtin:decompose';
        put($path,$registry);
        my $artifact = decode_json(encode_json($starter));
        my $policy = $artifact->{policy}{states};
        $policy->{interpret}{result_interpreters}{mixed} = 'telos.mixed-authority.v1';
        my ($edge) = grep { $_->{name} eq 'mixed' } @{$artifact->{definition}{transitions}};
        $edge->{requires} = [grep { $_ ne 'contracts' } @{$edge->{requires}}];
        my $target = $policy->{split}{handoff}{targets}[1];
        $target->{selection} = 'partition';
        delete $target->{inputs}{contracts};
        put($file,$artifact);
        put('partition',{outcome=>'ready',refs=>{contracts=>$mixed->{refs}{contracts}}});
        ok(one(qw(workflow check telos))->{ok},'mixed brief can delegate decomposition');
    } else {
        put($file,$starter);
    }
    my $bad = {outcome=>'mixed',refs=>{%{$mixed->{refs}},request=>$json->encode({%$request,entities=>['pdf']})}};
    my $result = $question ? $parallel : $mixed;
    my $run = brief($id,$question ? $open : $wording,
        $case eq 'stop' ? {outcome=>'work_question',refs=>{%{$parallel->{refs}},question=>' '}}
        : $case eq 'inline' ? $bad : $result);
    if ($case eq 'stop') {
        advance('transition_receipt');
        like(history($id)->[-1]{refs}{diagnostic},qr/Missing amendment question/,'missing question is corrected before dispatch');
        is(scalar rows(qw(telos work list)),0,'invalid question starts no repair');
        put('interpret',$parallel);
    }
    if ($case eq 'inline') {
        advance('transition_receipt');
        like(history($id)->[-1]{refs}{diagnostic},qr/Unknown contract/,'proposed-only contract cannot justify repair');
        put('interpret',{outcome=>'mixed',refs=>{%{$mixed->{refs}},contracts=>graph($source)}});
        advance('transition_receipt');
        like(history($id)->[-1]{refs}{diagnostic},qr/Missing contract/,'bad proposal never starts a repair');
        is(scalar rows(qw(telos work list)),$index-1,'neither invalid attempt starts Work');
        put('interpret',$mixed);
    }
    isnt($run,$initial,'new brief has its own Run');
    my $budget = one(qw(authorization balance --id),$run)->{resources}{subscription}{grant};
    advance('transition_receipt');
    my $incoming = history($id)->[-1];
    is($incoming->{name},$result->{outcome},'Telos selects the split') or die explain $incoming;
    my $prep = advance('prepare');
    my $data = one(qw(action show),$prep->{action})->{data};
    my $plan = $data->{handoff};
    for my $dest (@{$plan->{targets}}) {
        my $pin = $data->{successor_policies}{$dest->{selection}};
        $dest->{definition} = $pin->{definition};
        $dest->{policy_digest} = sha256_hex(JSON::PP->new->canonical->utf8->encode($pin));
    }
    my @launch = (qw(workflow successor start-many --id),$id,'--expected',$incoming->{sequence},
        '--operation-id',$prep->{action},'--file','plan');
    if ($case eq 'inline' || $case eq 'stop') {
        my @prior = rows(qw(workflow instance list));
        for my $bad ({missing=>'result.never'}, {run_overrides=>'initial.brief'}) {
            my $copy = decode_json(encode_json($plan));
            $copy->{targets}[1]{inputs} = $bad;
            put('plan',$copy);
            my ($rc) = WorkflowCheck::command('',$cli,@launch);
            ok($rc,'reject unsafe second destination');
            is_deeply([rows(qw(workflow instance list))],\@prior,'neither child started');
        }
        put('plan',$plan);
        my $sent = one(@launch);
        is_deeply(one(@launch),$sent,'replay after losing the controller acknowledgement');
        my $copy = decode_json(encode_json($plan));
        $copy->{targets}[1]{inputs}{brief} = 'initial.title';
        put('plan',$copy);
        my ($rc) = WorkflowCheck::command('',$cli,@launch);
        ok($rc,'replay cannot rebind the amendment');
        if ($question) {
            $copy = decode_json(encode_json($plan));
            delete $copy->{targets}[1]{decision_entry};
            put('plan',$copy);
            my ($rc) = WorkflowCheck::command('',$cli,@launch);
            ok($rc,'replay cannot change the opening decision');
            put($file,$custom); # Recovery must use the prepared policy.
        }
    }
    advance('successors_started');
    my $children = $json->decode(history($id)->[-1]{refs}{successors});
    is_deeply([map { $_->{selection} } @$children],['work',$question ? 'telos' : $separate ? 'partition' : 'spec'],'one child per configured route');
    my ($repair,$proposal) = map { instance($_->{instance}) } @$children;
    for my $child ($repair,$proposal) {
        is($child->{authorization_id},$run,'inherits the same Run');
        is($child->{predecessor}{instance},$id,'original brief remains traceable');
        ok(!exists $child->{refs}{run_overrides},'no executor grant');
    }
    is($repair->{refs}{approval},$approval->{id},'uses the original approval');
    is($repair->{refs}{spec},$base->{spec},'uses the original publication');
    unlike(encode_json($repair->{refs}),qr/PDF|forged/,'proposal and forged fields absent from repair');
    if ($question) {
        is($proposal->{state},'clarify','interview opens directly at the configured decision');
        is($proposal->{sequence},0,'no executor repeats the question');
        is($proposal->{refs}{base_body},instance($id)->{refs}{base_body},'interview retains its original baseline');
        unlike(encode_json($proposal->{refs}),qr/forged/,'no unapproved decision reaches the interview');
    } elsif ($separate) {
        ok(!exists $incoming->{refs}{contracts},'interview cannot supply decomposition for the separate stage');
    } else {
        like($proposal->{refs}{contracts},qr/pdf/,'proposed contract reaches review');
    }
    like($proposal->{refs}{authority},qr/PDF/,'new decision reaches review') unless $question;
    ok(!exists $proposal->{refs}{approval},'proposal has no inherited approval');
    is($proposal->{refs}{parallel_request},$repair->{refs}{request},'the other branch knows which repair is independent');
    my %node = map { $_->{key}=>$_ } @{one(qw(telos graph))->{nodes}};
    my $root = $node{"workflow:$id"};
    is_deeply($root->{successor_keys},[map {"workflow:$_->{instance}"} @$children],'graph retains both branches');
    is($root->{successor_key},"workflow:$proposal->{id}",'only the forwarded brief is followed');
    for my $branch (@{$root->{successor_keys}}) {
        is($node{$branch}{workflow_step},2,'branches have the same depth');
        is($node{$branch}{origin_brief},"brief:$id",'both lead back to one brief');
    }
    put('plan',$plan);
    my $replay = one(@launch);
    is_deeply($json->decode($replay->{refs}{successors}),$children,'no extra successors');
    advance('decision_requested');
    my $review = decision();
    if ($question) {
        is($review->{instance},$proposal->{id},'interview owns the question');
        is($review->{request}{prompt},$ask->{question},'exact unresolved choice');
        is($review->{request}{subject},'sha256:'.sha256_hex($ask->{question}),'question digest bound');
        like($review->{request}{preview},qr/Independent Work.*\Q$request->{instructions}\E/s,'operator sees what continues');
        put($file,$starter);
    } else {
        like($review->{request}{preview},qr/Offer PDF export/,'new contract reaches review');
    }
    advance('waiting') unless -s 'held';
    ok(-s 'held','Work reaches verification while the operator decision is open') or die explain history($id);
    my @work = rows(qw(telos work list));
    is(scalar @work,$index,'one correction for the brief');
    my ($item) = grep { $_->{state} eq 'open' } @work;
    is_deeply($item->{work_request}{pins},[
        {id=>'export',relation=>'direct',revision=>1},{id=>'ledger',relation=>'dependency',revision=>1}],
        'Work pins only approved dependencies');
    is(one(qw(project specification))->{current_revision},1,'proposal cannot advance the head');
    is_deeply(decision(),$review,'decision survives further controller steps');
    if ($case eq 'answer') {
        respond($review,'correct','The printer is a person, not a device.');
        put('interpret',$parallel);
        advance('transition_receipt');
        like(history($proposal->{id})->[-1]{refs}{diagnostic},qr/already dispatched/,'correction cannot repeat Work');
        put('interpret',{outcome=>'ask',refs=>{%$ask,question=>'Which format does the recipient prefer?'}});
        advance('decision_requested');
        my $next = decision();
        isnt($next->{request}{subject},$review->{request}{subject},'new question has its own subject');
        respond($next,'answer','PDF');
        is(history($proposal->{id})->[-1]{refs}{answer},'PDF','answer reaches the interview');
        put('interpret',{outcome=>'ready',refs=>\%proposal});
        advance('decision_requested');
        $review = decision();
        like($review->{request}{preview},qr/Offer PDF export/,'answered question leads to review');
        is(instance($review->{instance})->{refs}{parallel_request},$repair->{refs}{request},'approval retains the original dispatch');
    }
    if ($case eq 'stop') {
        respond($review,'stop');
        is(instance($proposal->{id})->{state},'stopped','ending the interview ends only that branch');
    } elsif ($case ne 'approve') {
        respond($review,'reconsider','Drop the new feature.');
        my $back = advance('successor_started')->{detail};
        is(instance($back)->{refs}{parallel_request},$repair->{refs}{request},'reconsideration knows the repair was dispatched');
        put('interpret',$mixed);
        advance('transition_receipt');
        like(history($back)->[-1]{refs}{diagnostic},qr/already dispatched/,'reconsideration cannot split twice');
        put('interpret',{outcome=>'ask',refs=>{intent=>'No additional change.',basis=>'Feedback',question=>'End this proposal?'}});
        advance('decision_requested');
        respond(decision(),'stop');
        is(one(qw(project specification))->{current_revision},1,'rejected feature unpublished');
    } else {
        respond($review,'approve');
        advance('subscription_started');
        is(one(qw(project specification))->{current_revision},2,'new approval publishes while correction is running');
    }
    system('bash','held') == 0 or die 'held review failed';
    unlink 'held' or die $!;
    advance('idle');
    my $report = one(qw(project deliveries --spec),$base->{spec});
    my ($delivery) = grep { ($_->{requested_work}//'') eq $item->{ref} } @{$report->{workflows}};
    is($delivery->{status},'verified','independent repair survived review');
    is($delivery->{authorization_id},$run,'correction charged to the brief');
    is($delivery->{checks}[-1]{spec},$base->{spec},'late evidence belongs to original revision');
    is($delivery->{checks}[-1]{requested_work},$item->{ref},'evidence scoped to that Work');
    one(qw(telos work accept --id),$item->{id},qw(--expected 1 --verified-delivery --authority fixture --rationale-file old));
    is_deeply(one(qw(authorization balance --id),$run)->{resources}{subscription}{grant},$budget,'no expanded grant');
    is_deeply(one(@launch),$replay,'late replay preserves both finished instances');
    is(scalar rows(qw(telos work list)),$index,'no duplicate Work');
}
my @reports = rows(qw(project deliveries));
is(scalar @reports,2,'only one amendment published');
is($reports[1]{status},'verified','new capability independently verified');
isnt($reports[1]{workflows}[0]{deliverable}{ref},$base->{workflows}[0]{deliverable}{ref},'new output has its own evidence');
done_testing();
