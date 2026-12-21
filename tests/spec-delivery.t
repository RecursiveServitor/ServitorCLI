#!/usr/bin/env perl
use strict;
use warnings;
use File::Temp qw(tempdir);
use File::Path qw(make_path);
use File::Copy qw(copy);
use FindBin;
use lib "$FindBin::Bin/../lib";
use JSON::PP;
use Test::More;
use IPC::Open2;
use Time::HiRes qw(sleep);

my $root = "$FindBin::Bin/..";
my $cli = "$root/bin/servitor";
my $dir = tempdir(CLEANUP=>1);
END { chdir '/' }
delete @ENV{grep { /^SERVITOR_/ } keys %ENV};
local $ENV{XDG_STATE_HOME} = "$dir/state";
local $ENV{PATH} = "$dir:$ENV{PATH}";

sub put {
    my ($path,$data,$executable) = @_;
    open my $fh,'>:raw',$path or die $!;
    print {$fh} ref($data) ? encode_json($data) : $data;
    close $fh or die $!;
    chmod 0700,$path or die $! if $executable;
}
sub raw_lines {
    open my $fh,'-|',$cli,@_ or die $!;
    my @out = <$fh>;
    close $fh or die "@_ failed\n";
    return @out;
}
sub rows { map { decode_json($_) } raw_lines(@_) }
sub one { (rows(@_))[0] }
sub until_event {
    my ($wanted) = @_;
    for (1..180) {
        my $step = one('step');
        my $event = $step->{event}//$step->{status};
        return $step if $event eq $wanted;
        die encode_json($step) if $event =~ /failed|blocked|^idle$|recovery|rejected/;
        sleep .02 if $step->{status};
    }
    die "Never reached $wanted\n";
}
put("$dir/at","#!/bin/sh\nsh || :\necho 'job 1 at now' >&2\n",1);

sub setup {
    my ($kind) = @_;
    my $mode = $ENV{BOUNDED_VERIFICATION_TEST};
    my $bounded = defined $mode;
    my $retry_limit = !$bounded || $mode eq 'omitted' ? undef :
        $mode eq 'ordinary' ? ($ENV{BOUNDED_CUSTOM_ROUTE} ? 1 : 0) : $mode eq 'stop' ? 4 : 0+$mode;
    make_path("$dir/$kind/.servitor/roles","$dir/$kind/.servitor/providers");
    chdir "$dir/$kind" or die $!;
    if ($kind eq 'software') {
        system(qw(git init -q)) == 0 or die;
        system(qw(git config user.name test)) == 0 or die;
        system(qw(git config user.email test@example.org)) == 0 or die;
        system(qw(git commit -qm base --allow-empty)) == 0 or die;
    }
    for my $role (qw(telos-interpreter-v2 spec-writer-v1 workflow-designer-v1)) {
        (my $name = $role) =~ s/-v[0-9]+$//;
        copy("$root/workflows/$role.md",".servitor/roles/$name.md") or die $!;
    }
    put('.servitor/workflows.json',{version=>1,entry_points=>{brief=>'telos'},
        ($bounded ? (verification=>{attempt_timeout_seconds=>$mode eq 'stop' ? 20 : 2,
            (defined $retry_limit ? (timeout_retries=>$retry_limit) : ())}) : ()),
        workflows=>{telos=>'builtin:telos',spec=>'builtin:spec',designer=>'builtin:setup',
            ($kind eq 'feedback' ? (improvement=>'builtin:improvement') : ())},
        installation=>{map { $_=>{executor_profiles=>['default']} } qw(implementation supplement improvement)}});
    put('.servitor/executors.json',{version=>1,executors=>{default=>{providers=>[{provider=>'scripted'}]}}});
    put('.servitor/resources.json',{version=>1,providers=>{scripted=>'plan'},resources=>{plan=>{}},
        ($bounded ? (reports=>{scripted=>['credits']}) : ())});
    put('.servitor/run-defaults.json',{version=>1,grants=>{plan=>$bounded
        ? {access=>'metered',limits=>{credits=>100}} : {access=>'subscription'}}});
    put('.servitor/providers/scripted',<<'SCRIPT',1);
#!/usr/bin/env perl
use strict;
use warnings;
use JSON::PP;
use File::Temp;
my $cli = $ENV{SERVITOR_CLI};
sub read_cmd {
    open my $fh,'-|',@_ or die $!;
    local $/;
    my $value = <$fh>;
    close $fh or die "failed @_";
    return $value;
}
sub result {
    my ($outcome,%refs) = @_;
    open my $fh,'>',$ENV{SERVITOR_RESULT_FILE} or die $!;
    print {$fh} encode_json({outcome=>$outcome,refs=>\%refs});
    close $fh or die $!;
    exit;
}
my $r = decode_json(read_cmd($cli,qw(executor context)));
if (defined $ENV{BOUNDED_VERIFICATION_TEST}) {
    open my $usage,'>',$ENV{SERVITOR_USAGE_FILE} or die $!;
    print {$usage} '{"credits":1}';
    close $usage or die $!;
}
my $visit = $r->{visit};
my $brief = $ENV{BRIEF};
my $kind = $ENV{KIND};
if ($r->{definition} =~ /^telos-/) {
    result('ready',contracts=>encode_json({version=>1,entities=>[],retired=>[]}),authority=>encode_json({version=>1,decisions=>[],technical=>[]}),intent=>$brief,basis=>'Operator request',deliverables=>$brief);
}
result('propose',draft=>$brief) if $visit eq 'draft';
if ($visit eq 'design') {
    die "Delivery verification must not time Setup" if $r->{read_only_deadline} || $r->{delivery_check};
    my $catalog = $r->{workflow_catalog};
    if (my $policy = $catalog->{workflows}{improvement}) {
        if ($policy->{artifact}{id} eq 'improvement') {
            $policy->{artifact}{id} = 'editorial-improvement';
            $policy->{artifact}{policy}{states}{assess}{prompt} .= ' Inspect editorial quality.';
            result('change',proposal=>JSON::PP->new->encode({selection=>'improvement',
                expected=>$policy->{revision},artifact=>$policy->{artifact}}));
        }
    }
    if (!$catalog->{workflows}{implementation}) {
        my $artifact = $catalog->{examples}{"$kind-delivery"}{artifact};
        $artifact->{id} = 'custom';
        if ($kind eq 'software') {
            $artifact->{policy}{states}{review}{delivery_check}{attempt_timeout_seconds} =
                !defined $ENV{BOUNDED_VERIFICATION_TEST} ? 2 :
                $ENV{BOUNDED_VERIFICATION_TEST} eq 'stop' ? 30 : 3;
            if ($ENV{BOUNDED_CUSTOM_ROUTE}) {
                my ($repeat) = grep { $_->{from} eq 'review' && $_->{name} eq 'repeat' }
                    @{$artifact->{definition}{transitions}};
                $repeat->{to} = 'implement';
            }
        }
        if ($brief eq 'Preview the guide before delivery.') {
            my $def = $artifact->{definition};
            push @{$def->{states}},'feedback';
            my ($submit) = grep { $_->{from} eq 'write' } @{$def->{transitions}};
            $submit->{to} = 'feedback';
            push @{$submit->{requires}},'sample';
            push @{$def->{transitions}},
                {from=>'feedback',name=>'edit',to=>'write',requires=>['comments']},
                {from=>'feedback',name=>'check',to=>'review',requires=>['candidate']};
            $artifact->{policy}{states}{feedback} = {decision=>{
                prompt=>'How does this prototype read?',subject_ref=>'candidate',preview_ref=>'sample',
                choices=>[{id=>'change',label=>'Revise',edge=>'edit',text=>'required',text_ref=>'comments'},
                          {id=>'continue',label=>'Check this version',edge=>'check',bind_subject=>'candidate'}]}};
        }
        result('change',proposal=>JSON::PP->new->encode({selection=>'implementation',
            expected=>undef,artifact=>$artifact}));
    }
    result('ready',plan=>'{"selections":["implementation","supplement"],"rationale":"Two outputs"}') if $brief eq 'Missing';
    result('ready',plan=>'{"selections":["implementation"],"rationale":"Covers the brief"}');
}
die unless $r->{initial_refs}{spec_body} eq $brief;
if ($visit =~ /^(assess|investigate|decide)$/) {
    die unless $ENV{SERVITOR_READ_ONLY};
    my $prior = decode_json($r->{initial_refs}{evidence});
    die unless $prior->{instance} eq $r->{initial_refs}{previous}
        && $prior->{checks}[-1]{status} eq 'unresolved';
    result('rest',rationale=>'Await a decision') if $brief eq 'Rest';
    die if grep { $_ eq 'supplement' } @{$r->{workflow_catalog}{selectable}};
    die if exists $r->{workflow_catalog}{writable}{supplement};
    result('investigate',question=>'Is the output available?') if $visit eq 'assess';
    if ($visit eq 'investigate') {
        my $entry = $r->{workflow_catalog}{workflows}{implementation};
        $entry->{artifact}{policy}{states}{write}{prompt} .= ' Confirm storage before submitting.';
        result('change',rationale=>'All three submissions pointed to missing content.',
            proposal=>JSON::PP->new->encode({selection=>'implementation',
                expected=>$entry->{revision},artifact=>$entry->{artifact}}));
    }
    result('ready',plan=>'{"selections":["implementation"],"rationale":"Confirm storage and recheck."}');
}
my $missing = ($brief eq 'Missing' || $brief eq 'Rest') && !$r->{initial_refs}{previous}
    && $r->{definition} !~ /^sibling-/;
if ($visit eq 'write') {
    result('submitted',candidate=>'sha256:'.('0' x 64)) if $missing;
    my $input = File::Temp->new;
    my $sample = "# Field guide\n\nLook north.\n";
    $sample .= "Use a compass.\n" if ($r->{refs}{comments}//'') eq 'Mention a compass.';
    print {$input} $sample;
    seek $input,0,0 or die $!;
    open STDIN,'<&',$input or die $!;
    my $stored = decode_json(read_cmd($cli,qw(executor put)));
    result('submitted',candidate=>$stored->{ref},sample=>$sample);
}
if ($visit eq 'implement') {
    my $repair = @{$r->{history}} && $r->{history}[-1]{refs}{gap};
    open my $f,'>','greet' or die $!;
    print {$f} "#!/bin/sh\n", $repair ? "echo hello\n" : "echo incorrect\n";
    print {$f} "# New submission after incomplete review\n"
        if $ENV{BOUNDED_CUSTOM_ROUTE} && grep { $_->{source} eq 'review' } @{$r->{history}};
    close $f;
    chmod 0755,'greet' or die $!;
    system(qw(git add greet)) == 0 or die;
    system(qw(git commit -qm candidate)) == 0 or die;
    chomp(my $oid = read_cmd(qw(git rev-parse HEAD)));
    my $output = read_cmd('./greet');
    my $report = encode_json({candidate=>$oid,command=>'./greet',status=>0,stdout=>$output});
    result('submitted',candidate=>$oid,test_run=>'/tmp/obsolete-report')
        if !$repair && $brief eq 'Publish the repaired executable to preview.';
    result('submitted',candidate=>$oid,test_run=>$report) unless $repair;
    my $scratch = File::Temp::tempdir(CLEANUP=>1);
    open my $log,'>:raw',"$scratch/report" or die $!;
    print {$log} $report;
    close $log or die $!;
    open STDIN,'<:raw',"$scratch/report" or die $!;
    my $stored = decode_json(read_cmd($cli,qw(executor put)));
    open STDIN,'<','/dev/null' or die $!;
    unlink "$scratch/report" or die $!;
    rmdir $scratch or die $!;
    die if -e $scratch;
    result('submitted',candidate=>$oid,test_run=>$stored->{ref});
}
die unless $ENV{SERVITOR_READ_ONLY};
my $candidate = $r->{refs}{candidate};
my $proof;
if ($kind eq 'document') {
    result('verified') if $r->{sequence} == 1 && $brief ne 'Missing';
    $proof = $missing ? 'missing' : read_cmd($cli,'executor','get',$candidate);
} else {
    die unless read_cmd(qw(git rev-parse HEAD)) eq "$candidate\n";
    $proof = read_cmd('./greet');
    my ($submission) = reverse grep { $_->{source} eq 'implement' } @{$r->{history}};
    my $pin = $r->{delivery_check}{test_run};
    die unless $pin->{action} eq $submission->{operation_id} && $pin->{candidate} eq $candidate;
    my $bytes = read_cmd($cli,qw(executor get),$pin->{ref});
    die unless length($bytes) == $pin->{bytes};
    my $run = decode_json($bytes);
    die "Run does not match the candidate" unless $run->{candidate} eq $candidate
        && $run->{command} eq './greet' && $run->{status} == 0 && $run->{stdout} eq $proof;
}
my $pass = $kind eq 'software' ? $proof eq "hello\n" : $proof =~ /Look north/;
my $report = {version=>1,candidate=>$candidate,spec=>$r->{initial_refs}{spec},
    observations=>[{obligations=>$r->{delivery_check}{obligations},
        outcome=>$pass ? 'pass' : 'fail',detail=>"Observed $proof"}]};
if ($visit eq 'review' && ($ENV{BOUNDED_VERIFICATION_TEST}//'') eq 'stop') {
    open my $marker,'>','review-started' or die $!;
    print {$marker} $ENV{SERVITOR_RUN_ID};
    close $marker or die $!;
    sleep 60;
    die "operator stop missed";
}
if ($visit eq 'review' && ($ENV{BOUNDED_VERIFICATION_TEST}//'') eq 'ordinary') {
    exit 124 unless grep { $_->{source} eq 'review' } @{$r->{history}};
    result('verified',verification=>encode_json($report));
}
if ($visit eq 'review' && $ENV{BOUNDED_CUSTOM_ROUTE} && $ENV{BOUNDED_VERIFICATION_TEST} eq 'omitted'
        && grep { $_->{source} eq 'review' } @{$r->{history}}) {
    result('verified',verification=>encode_json($report));
}
if ($visit eq 'review' && $r->{delivery_check}{attempt_timeout_seconds}
        && (defined $ENV{BOUNDED_VERIFICATION_TEST} ||
            !grep { $_->{source} eq 'review' } @{$r->{history}})) {
    die unless $r->{delivery_check}{attempt_timeout_seconds} == 2;
    # A result written before the provider exits is not a completed review.
    open my $partial,'>',$ENV{SERVITOR_RESULT_FILE} or die $!;
    print {$partial} encode_json({outcome=>'verified',refs=>{verification=>encode_json($report)}});
    close $partial or die $!;
    sleep 12;
    die "timed check was not interrupted";
}
result('verified',verification=>JSON::PP->new->encode($report));
SCRIPT
    until_event('idle') if $kind eq 'feedback'; # initialize the scoped Improvement subscription
    is(one('step')->{status},'idle','examples are dormant');
}
sub quota {
    my ($state) = @_;
    my $pid = open2(my $out,my $observer,$cli,qw(resource observe scripted));
    print {$observer} encode_json({version=>1,state=>$state,observed_at=>time});
    close $observer or die $!;
    my $receipt = decode_json(<$out>);
    waitpid($pid,0);
    die "quota observation failed" if $?;
    is($receipt->{state},$state,"quota observed as $state");
}
sub approve {
    my ($op,$body) = @_;
    $ENV{BRIEF}=$body;
    put('brief',{id=>$op,title=>'Deliver',brief=>$body});
    my $run = one(qw(project brief --file brief))->{authorization_id};
    ok($run,'objective has a measured Run');
    my $step = until_event('decision_requested');
    my $question = one(qw(workflow decision show --id),$step->{decision});
    is($question->{request}{preview},$body,'exact text inspected');
    put('approval',{expected=>$question->{visit},subject=>$question->{request}{subject},
        operation_id=>"approve-$op",choice=>'approve'});
    one(qw(workflow decision respond --id),$question->{id},qw(--file approval));
    my $start = until_event('subscription_started');
    my $spec = (rows(qw(telos event list)))[-1]{subject};
    until_event('selection_activated');
    until_event('transition_receipt');
    my $choice = (rows(qw(workflow transition history --id),$start->{instance}))[-1];
    my $id = decode_json($choice->{refs}{successors})->[0]{instance};
    is(one(qw(workflow instance show --id),$id)->{authorization_id},$run,'same Run');
    return ($spec,$id,$run);
}

if (defined $ENV{BOUNDED_VERIFICATION_TEST}) {
    my $limit = $ENV{BOUNDED_VERIFICATION_TEST};
    local $ENV{KIND}='software';
    if ($limit eq 'stop') {
        put("$dir/at",<<'AT',1);
#!/bin/sh
set -eu
file=$(mktemp "$PWD/job.XXXXXX")
cat > "$file"
(sh "$file"; rm -f "$file") </dev/null >>"$PWD/jobs.log" 2>&1 &
echo 'job 1 at now' >&2
AT
        put("$dir/atq","#!/bin/sh\nexit 0\n",1);
        put("$dir/atrm","#!/bin/sh\nexit 0\n",1);
    }
    setup('software');
    my ($spec,$child,$run) = approve('bounded','Make ./greet print hello.');
    # Selection is complete. Change both settings before any verification.
    open my $reader,'<','.servitor/workflows.json' or die $!;
    my $registry = decode_json(do { local $/; <$reader> });
    close $reader;
    $registry->{verification} = {attempt_timeout_seconds=>60,timeout_retries=>($limit eq '0' ? 8 : 0)};
    put('.servitor/workflows.json',$registry);
    if ($limit eq 'stop') {
        for (1..180) {
            last if -s 'review-started';
            my $step = one('step');
            die encode_json($step) if ($step->{event}//'') =~ /failed|blocked|recovery/;
            sleep .02 if $step->{status};
        }
        open my $marker,'<','review-started' or die "No live review: $!";
        my $launch = do { local $/; <$marker> };
        close $marker;
        is(system($cli,'stop','--run-id',$launch),0,'operator stops a live timed delivery review');
        my $failed = until_event('attempt_failed');
        my $action = one(qw(action show),$failed->{action});
        is($action->{state},'failed','operator stop remains an ordinary failed action');
        is(one(qw(run show),$launch)->{state},'stopped','scheduler records operator stop');
        ok(!exists $action->{data}{failure}{timed_out_after_seconds},'no confirmed timeout on stop');
        my $session = one(qw(run sessions),$launch);
        ok(!exists $session->{timed_out_after_seconds},'no supervisor timeout receipt');
        one('step') for 1..3;
        my @reviews = grep { $_->{data}{visit} eq 'review' } rows(qw(action list --instance),$child);
        is(scalar @reviews,1,'no automatic repeat after stop');
        note encode_json({launch=>$launch,session=>$session,failure=>$action->{data}{failure}});
        done_testing;
        exit;
    }
    until_event('idle');
    my $item = one(qw(project deliveries --spec),$spec)->{workflows}[0];
    my @checks = @{$item->{checks}};
    my @reviews = grep { $_->{visit} eq 'review' } @checks;
    my @history = rows(qw(workflow transition history --id),$child);
    if ($ENV{BOUNDED_CUSTOM_ROUTE} && ($limit eq 'ordinary' || $limit eq 'omitted')) {
        is_deeply([map { $_->{status} } @reviews],[qw(incomplete verified)],'custom ordinary or omitted path completes');
        my ($first) = grep { $_->{source} eq 'review' } @history;
        is($first->{destination},'implement','original custom incomplete routing preserved');
        isnt($reviews[0]{candidate},$reviews[1]{candidate},'custom route submits a new candidate');
        isnt($reviews[0]{test_run}{ref},$reviews[1]{test_run}{ref},'custom route submits a new report');
        my $action = one(qw(action show),$reviews[0]{action})->{data};
        my $session = one(qw(run sessions),$action->{launch_id});
        is($session->{exit_status},124,'actual scheduler exit 124');
        is($session->{timed_out_after_seconds},$limit eq 'omitted' ? 2 : undef,'authoritative timeout distinction');
        is(one(qw(workflow instance show --id),$child)->{outcome},'succeeded','normal custom workflow completes');
        note encode_json({session=>$session,checks=>\@reviews,history=>\@history});
        done_testing;
        exit;
    }
    if ($limit eq 'ordinary') {
        is_deeply([map { $_->{status} } @reviews],[qw(incomplete verified)],
            'ordinary failure follows existing workflow handling despite zero timeout allowance');
        my $first = one(qw(action show),$reviews[0]{action})->{data};
        my $session = one(qw(run sessions),$first->{launch_id});
        is($session->{exit_status},124,'provider returned the same exit status as supervisor');
        ok(!exists $session->{timed_out_after_seconds},'ordinary provider exit has no supervisor evidence');
        ok(!grep({ exists $_->{timeout} } @reviews),'no timeout receipt for ordinary failure');
        is(one(qw(workflow instance show --id),$child)->{outcome},'succeeded','ordinary replay can succeed');
        note encode_json({session=>$session,checks=>\@reviews});
        done_testing;
        exit;
    }
    my $repeats = $limit eq 'omitted' || $limit > 2 ? 2 : 0+$limit;
    is(scalar @reviews,1+$repeats,'initial review plus bounded timeout repeats');
    is_deeply([map { $_->{status} } @reviews],[('incomplete') x $repeats,'unresolved'],'exhaustion unresolved');
    is(one(qw(workflow instance show --id),$child)->{outcome},'blocked','delivery blocked on exhaustion');
    is_deeply([map { $_->{status} } @checks[0,1]],[qw(repair verified)],'prior findings retained');
    if ($ENV{BOUNDED_CUSTOM_ROUTE}) {
        my @edges = grep { $_->{source} eq 'review' } @history;
        is_deeply([map { $_->{destination} } @edges],[('review') x $repeats,'unresolved'],
            'confirmed timeout repeats remain on the checking stage');
        is(scalar(grep { $_->{source} eq 'implement' } @history),2,'custom implementation never reruns after timeout');
        ok(!grep({ $_->{name} eq 'repeat' } @edges),'ordinary incomplete transition is bypassed only for timeout recovery');
        note encode_json({review_transitions=>\@edges});
    }
    my %attempts;
    for my $i (0..$#reviews) {
        my $receipt = $reviews[$i];
        my $action = one(qw(action show),$receipt->{action})->{data};
        my $session = one(qw(run sessions),$action->{launch_id});
        is($session->{timed_out_after_seconds},2,'supervisor confirms pinned shorter deadline');
        is($session->{exit_status},124,'actual deadline exit');
        is($session->{session_mode},'fresh','fresh session');
        ok(!$attempts{$session->{attempt_id}}++,'distinct attempt identity');
        is($action->{usage_state},'reported','timeout retains reported usage');
        is($receipt->{timeout}{disposition},$i == $#reviews ? 'exhausted' : 'repeat','timeout disposition');
        is($receipt->{timeout}{repeats_used},$i,'correct repeat count');
        is($receipt->{timeout}{retry_limit},$limit eq 'omitted' ? undef : 0+$limit,'pinned retry policy');
        is($receipt->{timeout}{workflow_followup_limit},2,'pinned workflow limit');
        is($receipt->{candidate},$checks[1]{candidate},'same candidate as prior check');
        is_deeply($receipt->{test_run},$checks[1]{test_run},'same retained test report');
        ok(!$receipt->{verification},'premature result cannot become verified');
        note encode_json({timeout=>$receipt->{timeout},session=>$session,
            candidate=>$receipt->{candidate},test_run=>$receipt->{test_run},usage_state=>$action->{usage_state}});
    }
    my $balance = one(qw(authorization balance --id),$run)->{resources}{plan};
    is($balance->{units}{credits}{reported},$balance->{attempts},'usage accumulated for every attempt');
    is($balance->{pending},0,'reservations released');
    note encode_json({balance=>$balance,disposition=>'blocked',prior=>[@checks[0,1]]});
    done_testing;
    exit;
}

# A workflow can deliberately ask for feedback after approval. Keep the
# decision open through controller restarts and verify only the chosen draft.
{
    local $ENV{KIND}='document';
    setup('feedback');
    my ($spec,$child,$run) = approve('prototype','Preview the guide before delivery.');
    my $previous;
    for my $choice (qw(change continue)) {
        my $event = until_event('decision_requested');
        is($event->{instance},$child,'the execution workflow requests feedback');
        my $q = one(qw(workflow decision show --id),$event->{decision});
        my $subject = $q->{request}{subject};
        like($subject,qr/^sha256:/,'feedback binds the stored draft');
        if ($previous) {
            isnt($subject,$previous,'revision has a fresh identity');
            like($q->{request}{preview},qr/Use a compass/,'revision incorporates feedback');
        } else {
            unlike($q->{request}{preview},qr/compass/,'first draft shown before revision');
        }
        my $before = one(qw(resource usage))->{entries};
        is(one('step')->{status},'idle','feedback waits without triggering recovery') for 1..2;
        is_deeply(one(qw(resource usage))->{entries},$before,'waiting spends no quota');
        is(scalar grep({ $_->{selection} eq 'improvement' } rows(qw(project subscriptions))),0,
            'Improvement leaves the requested review alone');
        is(one(qw(project deliveries --spec),$spec)->{status},'incomplete','feedback is not delivery evidence');
        put('response',{expected=>$q->{visit},subject=>$subject,operation_id=>"feedback-$choice",choice=>$choice,
            ($previous ? () : (text=>'Mention a compass.'))});
        one(qw(workflow decision respond --id),$q->{id},qw(--file response));
        $previous = $subject;
    }
    until_event('idle');
    my $report = one(qw(project deliveries --spec),$spec);
    is($report->{status},'verified','independent verification follows feedback');
    is($report->{workflows}[0]{deliverable}{ref},$previous,'only the selected revision delivered');
    is($report->{workflows}[0]{authorization_id},$run,'feedback retains the Run');
    is(scalar rows(qw(workflow decision list --open)),0,'feedback concluded');
}

for my $kind (qw(document software)) {
    local $ENV{KIND}=$kind;
    setup($kind);
    my ($spec,$child,$run) = approve('first',$kind eq 'document' ? 'Write a guide.' : 'Make ./greet print hello.');
    my @status = (qw(project deliveries --spec),$spec);
    is(one(@status)->{status},'incomplete','selection alone is not delivery');
    is(one(@status)->{workflows}[0]{instance},$child,'report follows the exact handoff');
    my ($id) = $spec =~ /^telos:spec:(.+):1$/;
    put('newer','Different requirements.');
    one(qw(telos spec publish --id),$id,qw(--expected 1 --body-file newer));
    until_event('idle');
    my $trace = one(qw(executor trace),$child);
    my $history = $trace->{history};
    is_deeply([map { $_->{name} } @$history],$kind eq 'document'
        ? [qw(submit repeat accept)] : [qw(submit revise submit accept repeat accept)],'appropriate follow-up') or diag explain $history;
    is($trace->{instance}{outcome},'succeeded','verified delivery completed');
    my $delivery = decode_json($history->[-1]{refs}{delivery});
    is($delivery->{spec},$spec,'verified against approved Spec');
    is($delivery->{status},'verified','terminal result has evidence');
    is(scalar rows(qw(workflow decision list --open)),0,'no additional operator decision');
    my $report = one(@status);
    is($report->{status},'verified','all selected outputs verified');
    my $item = $report->{workflows}[0];
    is($item->{authorization_id},$run,'report retains Run');
    is($item->{deliverable}{ref},$delivery->{candidate},'concrete output recorded');
    is_deeply([map { $_->{status} } @{$item->{checks}}],$kind eq 'document'
        ? [qw(incomplete verified)] : [qw(repair verified incomplete verified)],'full check history retained');
    is_deeply([map { $_->{spec} } @{$item->{checks}}],[($spec) x scalar @{$item->{checks}}],'each gap and check names the original revision');
    my @decisions = rows(qw(decision list --subject),$delivery->{candidate});
    ok(grep({ ($_->{spec_id}//'') eq $id && $_->{spec_revision} == 1 && $_->{observed_spec_revision} == 2 } @decisions),
        'evidence distinguishes approved and observed revisions');
    is(scalar rows(qw(project deliveries --spec),"telos:spec:$id:2"),0,'unapproved revision is not a delivery');
    if ($kind eq 'document') {
        ok(!-d '.git','no Git project required');
        open my $file,'-|',$cli,'executor','get',$item->{deliverable}{ref} or die $!;
        is(do { local $/; <$file> },"# Field guide\n\nLook north.\n",'finished document retrievable');
        close $file or die;
        my $export = one(qw(project deliverable --instance),$child,qw(--export guide.md));
        is($export->{ref},$delivery->{candidate},'export uses the verified artifact');
        open my $saved,'<:raw','guide.md' or die $!;
        is(do { local $/; <$saved> },"# Field guide\n\nLook north.\n",'exact document bytes');
        close $saved or die $!;
        like($item->{checks}[0]{gap},qr/Missing verification/,'settled omission triggered checking again');
        open my $reader,'<','.servitor/workflows.json' or die $!;
        my $registry = decode_json(do { local $/; <$reader> });
        close $reader;
        my $sibling = one(qw(workflow catalog))->{examples}{'document-delivery'}{artifact};
        $sibling->{id}='sibling';
        put('sibling.json',$sibling);
        $registry->{workflows}{supplement}='sibling.json';
        $registry->{workflows}{improvement}='builtin:improvement';
        put('.servitor/workflows.json',$registry);
        ok(one(qw(workflow check improvement))->{ok},'scoped workflow validates');
        my ($missing,$who,$affected) = approve('second','Missing');
        isnt($affected,$run,'two objectives coexist');
        quota('exhausted');
        until_event('waiting');
        is(one(qw(action list --instance),$who)->{state},'admission_wait','execution waits for quota');
        my $usage = one(qw(resource usage))->{entries};
        is(one('step')->{status},'waiting','quota wait stays parked') for 1..2;
        is_deeply(one(qw(resource usage))->{entries},$usage,'no paid investigation while waiting');
        is(scalar grep({ $_->{selection} eq 'improvement' } rows(qw(project subscriptions))),0,'no scoped offer for a wait');
        quota('available');
        until_event('quiescence_offered');
        is(one(qw(workflow instance show --id),$who)->{outcome},'blocked','bounded follow-ups end with an open gap');
        my $absent = one(qw(project deliveries --spec),$missing);
        is($absent->{status},'incomplete','idle is not success');
        is(scalar @{$absent->{workflows}[0]{checks}},3,'two repair opportunities');
        like($absent->{workflows}[0]{gap},qr/missing/,'missing artifact reported');
        is(one(@status)->{status},'verified','earlier result stays attributable');
        my $observer = until_event('subscription_started')->{instance};
        my $visit = one(qw(workflow instance show --id),$observer);
        like($visit->{definition},qr/^editorial-improvement-/,'Setup replaced Improvement');
        is($visit->{authorization_id},$affected,'only the affected Run funds Improvement');
        is($visit->{refs}{previous},$who,'one stalled execution');
        is_deeply(decode_json($visit->{refs}{evidence}),$absent->{workflows}[0],'exact evidence');
        until_event('idle');
        my $fixed = one(qw(project deliveries --spec),$missing);
        is($fixed->{status},'verified','replacement discharges original obligation') or diag explain $fixed;
        is(scalar @{$fixed->{workflows}},2,'two obligations');
        is($absent->{workflows}[1]{status},'verified','sibling finished before investigation');
        is_deeply($fixed->{workflows}[1],$absent->{workflows}[1],'completed sibling never repeated');
        my $current = $fixed->{workflows}[0];
        is($current->{source},$observer,'direct continuation without Setup');
        is($current->{authorization_id},$affected,'same Run for resumed work');
        isnt($current->{revision},$current->{previous}{revision},'changed selection');
        is_deeply($current->{previous},$absent->{workflows}[0],'earlier checks and gap preserved');
        is_deeply(one(@status),$report,'other objective unchanged');
        my $trace = one(qw(executor trace),$observer);
        is_deeply([map { $_->{name} } @{$trace->{history}}],[qw(inspect propose installed choose record)],
            'investigation, change and rationale recorded');
        is(one('step')->{status},'idle','stable snapshot stays idle');
        my ($hash) = $delivery->{candidate} =~ /^sha256:(.*)/;
        # The feedback project stored identical bytes. Corrupt only this copy.
        require ExecutorArtifact;
        my $path = ExecutorArtifact::directory() . "/$hash";
        ok(-f $path,'artifact belongs to the current project');
        put($path,'changed');
        is(one(@status)->{status},'incomplete','corrupt output is no longer available');
        is(one(@status)->{workflows}[0]{checks}[-1]{status},'verified','original evidence survives corruption');
        is(one('step')->{status},'idle','verified effects are not replayed for a missing artifact');
        my ($rest) = approve('third','Rest');
        my $resting = until_event('subscription_started')->{instance};
        until_event('idle');
        is(one(qw(workflow instance show --id),$resting)->{state},'resting','intentional rest');
        is(one(qw(project deliveries --spec),$rest)->{status},'incomplete','rest leaves the gap open');
        is(one('step')->{status},'idle','rest never loops');

        my @raw = raw_lines(qw(project deliveries));
        my %by_spec = map { decode_json($_)->{spec} => $_ } @raw;
        my $original = decode_json($by_spec{$spec});
        is($original->{status},'incomplete','compared original row is incomplete');
        like($original->{gap},qr/lack a verified deliverable/,'compared original row has a report gap');
        my $original_workflow = $original->{workflows}[0];
        like($original_workflow->{gap},qr/no longer available/,'compared original row has an execution gap');
        is_deeply([map { $_->{status} } @{$original_workflow->{checks}}],
            [qw(incomplete verified)],'compared original row retains the verification history');
        is($original_workflow->{authorization_id},$run,'compared original row retains its Run');
        is_deeply([$missing,$rest],["telos:spec:$id:3","telos:spec:$id:4"],
            'later approvals continue the intervening direct revision');
        my @filtered = raw_lines(qw(project deliveries --spec-id),$id);
        is_deeply(\@filtered,\@raw,'UUID filtering retains the complete history in order');
        is_deeply([raw_lines(qw(project deliveries --spec),$spec)],[$by_spec{$spec}],
            'exact revision preserves the raw incomplete row with verification history');

        my $continued = decode_json($by_spec{$missing})->{workflows}[0];
        is_deeply($continued->{previous},$absent->{workflows}[0],
            'compared continuation row retains the previous execution, checks and gap');
        is($continued->{authorization_id},$affected,'compared continuation retains its Run');
        is($continued->{previous}{authorization_id},$affected,'compared previous execution retains the same Run');
        is_deeply([raw_lines(qw(project deliveries --spec),$missing)],[$by_spec{$missing}],
            'exact revision preserves the raw continuation row with previous evidence');
    } else {
        isnt($history->[0]{refs}{candidate},$delivery->{candidate},'defect repaired on fresh commit');
        is($item->{checks}[1]{candidate},$item->{checks}[2]{candidate},'test and review cover the same revision');
        my ($first,$fixed,$timeout,$final) = map { $_->{test_run} } @{$item->{checks}};
        is($first->{action},$history->[0]{operation_id},'inline evidence cites original submission');
        is($fixed->{action},$history->[2]{operation_id},'file evidence cites repaired submission');
        isnt($first->{ref},$fixed->{ref},'repair has fresh evidence');
        is_deeply($timeout,$fixed,'deadline preserves the submission');
        is_deeply($final,$fixed,'review retry preserves the submission');
        is_deeply(one(qw(executor get),$final->{ref}),
            {candidate=>$delivery->{candidate},command=>'./greet',status=>0,stdout=>"hello\n"},
            'can reopen the report after scratch removal in a new process');
        is_deeply(one(qw(project deliverable --instance),$child)->{test_run},$final,
            'operator receipt identifies the same retained report');
        is($delivery->{observations}[0]{detail},"Observed hello\n",'independent observation retained');
        my $late = $item->{checks}[2];
        like($late->{gap},qr/Read-only check reached its 2s attempt limit/,'workflow receives an explicit deadline gap');
        is($late->{candidate},$item->{checks}[3]{candidate},'fresh check covers the same commit');
        ok(!$late->{verification},'partial verification discarded');
        my @reviews = map { one(qw(action show),$_->{action})->{data}{run_id} } @{$item->{checks}}[2,3];
        my $progress = one(qw(run progress),$reviews[0]);
        is($progress->{attempt}{exit_status},124,'deadline status recorded');
        is($progress->{attempt}{usage_state},'missing','interrupted usage stays unknown');
        like($progress->{attempt}{latest}{text},qr/2s attempt limit/,'deadline visible in inspector');
        my $next = one(qw(run sessions),$reviews[1]);
        is($next->{source_attempt_id},undef,'repeat has no interrupted continuation');
        isnt($next->{attempt_id},$progress->{attempt}{attempt_id},'new invocation for the same candidate');
        my $balance = one(qw(authorization balance --id),$run);
        is($balance->{resources}{plan}{pending},0,'check interruption released the reservation');
        my $oid = $delivery->{candidate};
        like(qx(git show $oid:greet),qr/^echo hello$/m,'corrected implementation in delivered commit');
        is(qx(./greet),"hello\n",'executable works');

        # Only the project can add a publication target. Use the existing
        # verified fast-forward operation and never grant it to the designer.
        my $artifact = one(qw(workflow catalog))->{examples}{'software-delivery'}{artifact};
        my $def = $artifact->{definition};
        push @{$def->{states}},'publish';
        for my $edge (@{$def->{transitions}}) {
            $edge->{to}='publish' if $edge->{to} eq 'delivered';
        }
        push @{$def->{transitions}},{from=>'publish',to=>'delivered',name=>'land',
            requires=>[qw(candidate integrated_commit verification)]};
        $artifact->{policy}{states}{publish} = {publish_ref=>'refs/heads/preview',
            verification_ref=>'verification',outcomes=>{integrated=>'land'}};
        put('trusted.json',$artifact);
        system(qw(git branch preview)) == 0 or die;
        open my $reader,'<','.servitor/workflows.json' or die $!;
        my $registry = decode_json(do { local $/; <$reader> });
        close $reader;
        $registry->{workflows}{implementation}='trusted.json';
        put('.servitor/workflows.json',$registry);
        ok(one(qw(workflow check implementation))->{ok},'authority comes from project configuration');
        my ($release,$released) = approve('second','Publish the repaired executable to preview.');
        until_event('idle');
        my $published = one(qw(project deliveries --spec),$release);
        is($published->{status},'verified','verified branch delivery');
        is_deeply([map { $_->{status} } @{$published->{workflows}[0]{checks}}],
            [qw(repair verified verified)],'untimed project checks continue normally');
        my $refused = $published->{workflows}[0]{checks}[0];
        like($refused->{gap},qr/servitor executor put/,'scratch path leads to actionable repair');
        ok(!$refused->{verification} && !one(qw(action show),$refused->{action})->{data}{attempt_id},
            'no verifier invocation for unusable report');
        my $output = $published->{workflows}[0]{deliverable};
        is($output->{target},'refs/heads/preview','delivery report identifies the authorized target');
        is(qx(git rev-parse preview),"$output->{ref}\n",'checked revision actually published');
    }
}
done_testing;
