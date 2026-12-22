#!/usr/bin/env perl
use strict;
use warnings;
use File::Temp qw(tempdir);
use FindBin;
use JSON::PP;
use Test::More;
use Time::HiRes qw(sleep);

my $cli = "$FindBin::Bin/../bin/servitor";
my $dir = tempdir(CLEANUP=>1);
END { chdir '/' }
delete @ENV{grep { /^SERVITOR_/ } keys %ENV};
local $ENV{XDG_STATE_HOME} = "$dir/state";
local $ENV{PATH} = "$dir:$ENV{PATH}";
local $ENV{FIXTURE} = $dir;
chdir $dir or die $!;
sub put {
    my ($path,$body,$executable) = @_;
    open my $fh,'>:raw',$path or die $!;
    print {$fh} ref($body) ? encode_json($body) : $body;
    close $fh or die $!;
    chmod 0700,$path or die $! if $executable;
}
sub one {
    open my $fh,'-|',$cli,@_ or die $!;
    my @out = map { decode_json($_) } <$fh>;
    close $fh or die "@_ failed\n";
    return $out[0];
}
sub advance {
    my ($event) = @_;
    for (1..80) {
        my $step = one('step');
        return one(qw(action show),$step->{action}) if ($step->{event}//'') eq $event;
        die encode_json($step) if ($step->{event}//'') =~ /failed|blocked|timeout_exhausted|recovery/;
        sleep .02 if $step->{status};
    }
    die "Never reached $event\n";
}
put('at',"#!/bin/sh\nsh || :\necho 'job 1 at now' >&2\n",1);
mkdir '.servitor' or die $!;
mkdir '.servitor/providers' or die $!;
put('.servitor/providers/scripted',<<'SCRIPT',1);
#!/usr/bin/env perl
use strict;
use warnings;
use JSON::PP;
my $root = $ENV{FIXTURE};
my $req = do { open my $fh,'<',$ENV{SERVITOR_EXECUTOR_REQUEST} or die $!; local $/; decode_json(<$fh>) };
die unless $ENV{SERVITOR_READ_ONLY} && $req->{read_only_deadline}{attempt_timeout_seconds} == 1;
my $id = $req->{instance};
my $first = !-e "$root/$id.called";
open my $out,'>>',"$root/$id.called" or die $!;
print {$out} "$req->{launch_id}\n";
close $out or die $!;
sleep 15 if $first && $id eq 'unreported';
open my $usage,'>',$ENV{SERVITOR_USAGE_FILE} or die $!;
print {$usage} '{"credits":1}';
close $usage or die $!;
exit 124 if $id eq 'ordinary';
open my $result,'>',$ENV{SERVITOR_RESULT_FILE} or die $!;
print {$result} encode_json({outcome=>'ready',refs=>{plan=>$first ? 'premature' : 'complete'}});
close $result or die $!;
sleep 15 if $first || $id eq 'exhaust';
SCRIPT
put('.servitor/resources.json',{version=>1,providers=>{scripted=>'trial'},resources=>{trial=>{}},
    reports=>{scripted=>['credits']}});
put('.servitor/executors.json',{version=>1,executors=>{default=>{providers=>[{provider=>'scripted'}]}}});
my $registry = {version=>1,entry_points=>{brief=>'setup'},workflows=>{setup=>'setup.json'},
    read_only=>{attempt_timeout_seconds=>1}};
my $policy = {read_only=>JSON::PP::true,timeout_retries=>1,attempt_timeout_seconds=>10};
my $artifact = {version=>1,id=>'example',
    definition=>{initial=>'design',states=>[qw(design done)],terminal=>['done'],transitions=>[
        {name=>'finish',from=>'design',to=>'done',requires=>['plan']}]},
    policy=>{states=>{design=>{executor_profile=>'default',recovery=>$policy,
        workflow_catalog=>JSON::PP::true,outcomes=>{ready=>'finish'}}}}};
sub start {
    my ($name,$credits,$unit) = @_;
    $unit //= 'credits';
    my $limits = ref($credits) ? $credits : {$unit=>$credits};
    put('.servitor/workflows.json',$registry);
    put('setup.json',$artifact);
    put('.servitor/run-defaults.json',{version=>1,grants=>{trial=>{access=>'metered',limits=>$limits}}});
    put('brief',{id=>$name,title=>$name,brief=>'Plan'});
    return one(qw(project brief --file brief))->{authorization_id};
}
sub balance { one(qw(authorization balance --id),$_[0])->{resources}{trial} }
my $run = start('limited',1);
my $prepared = advance('launch_dispatched');
my $launch = $prepared->{data}{launch_id};
is($prepared->{data}{read_only_deadline}{attempt_timeout_seconds},1,'Project ceiling binds Setup');
is($prepared->{data}{workflow_catalog}{read_only}{attempt_timeout_seconds},1,'Setup sees ceiling');
# Each step starts a fresh controller. Configuration edits after dispatch
# cannot change the pending deadline or restore a spent retry allowance.
put('.servitor/workflows.json',{%$registry,read_only=>{attempt_timeout_seconds=>60}});
my $retry = advance('timeout_retry');
is($retry->{state},'prepared','restart schedules a replacement without another visit');
is($retry->{id},$prepared->{id},'same action');
is($retry->{data}{policy_digest},$prepared->{data}{policy_digest},'same policy');
isnt($retry->{data}{launch_id},$launch,'fresh launch');
is($retry->{data}{previous_attempts}[0]{usage_state},'reported','timed-out attempt kept its usage report');
is($retry->{data}{previous_attempts}[0]{failure}{timed_out_after_seconds},1,'failed attempt preserved');
my $expired = one(qw(run sessions),$launch);
is($expired->{timed_out_after_seconds},1,'scheduler proves deadline');
is($expired->{exit_status},124,'deadline exit');
my $wait = advance('admission_suspended');
like($wait->{blocker},qr/exhausted credits/,'retry respects the spent grant');
is(one('step')->{status},'waiting','no automatic top up');
is(balance($run)->{attempts},1,'only one paid attempt');
one(qw(authorization increase --id),$run,qw(--expected 1 --operation-id add --resource trial --unit credits --amount 1));
my $done = advance('transition_receipt');
is($done->{data}{result}{refs}{plan},'complete','only replacement result applied');
is($done->{data}{authorization_id},$run,'original authorization');
is($done->{data}{launch_id},$retry->{data}{launch_id},'admission preserved launch');
is($done->{data}{read_only_deadline}{attempt_timeout_seconds},1,'retry retained pinned timeout');
is(one(qw(run sessions),$done->{data}{launch_id})->{session_mode},'fresh','new session');
is(balance($run)->{units}{credits}{reported},2,'both invocations accounted once');

my $unknown = start('unreported',3);
my $held = advance('timeout_retry');
my $gap = $held->{data}{previous_attempts}[0];
is($gap->{usage_state},'missing','missing report survives timeout');
my $suspended = advance('admission_suspended');
is(balance($unknown)->{attempts},1,'unknown cost blocks another metered attempt');
is(balance($unknown)->{units}{credits}{unknown},1,'missing report is counted');
ok(!defined balance($unknown)->{units}{credits}{remaining},'remaining credits are unknown');
ok(!$suspended->{retry},'no manual retry around an admission wait');
put('report',{credits=>1});
one(qw(resource reconcile),$gap->{attempt_id},qw(--file report));
my $continued = advance('transition_receipt');
is($continued->{data}{launch_id},$held->{data}{launch_id},'reconciliation admits the waiting retry');
is(balance($unknown)->{units}{credits}{reported},2,'late report and new attempt each charged once');

my $exhaust = start('exhaust',4);
advance('timeout_retry');
my $failed = advance('timeout_exhausted');
is($failed->{state},'failed','exhaustion blocks');
is(balance($exhaust)->{attempts},2,'one retry only');
is(one('step')->{status},'waiting','blocked visit waits for an operator');
is(balance($exhaust)->{attempts},2,'no repeat after exhaustion');
one(qw(action retry --id),$failed->{id},qw(--expected 0 --attempt),$failed->{data}{launch_id},
    qw(--operation-id 37f2d609-16f3-4f13-9c33-84a62b5fef3c));
advance('timeout_exhausted');
is(balance($exhaust)->{attempts},3,'explicit retry does not refill the automatic allowance');

my $ordinary = start('ordinary',2);
my $exit = advance('attempt_failed');
ok(!exists one(qw(run sessions),$exit->{data}{launch_id})->{timed_out_after_seconds},'exit 124 alone has no receipt');
is(balance($ordinary)->{attempts},1,'provider error is not retried');

SKIP: {
    skip 'requires setpriv with Landlock',25
        if system('setpriv','--no-new-privs','--landlock-access','fs:write-file,truncate','true');
    local $ENV{HOME} = $dir;
    mkdir '.gemini' or die $!;
    put('agy',<<'AGY',1);
#!/usr/bin/env perl
use strict;
use warnings;
use JSON::PP;
my $first = !-f "$ENV{HOME}/.gemini/observed";
my $interrupt = $first && -e "$ENV{HOME}/.gemini/before-result";
my $id = $first ? '11111111-2222-4333-8444-555555555555' : 'aaaaaaaa-2222-4333-8444-555555555555';
$| = 1;
print encode_json({event=>'init',conversation_id=>$id}),"\n";
print encode_json({event=>'step_update',step_update=>{usage=>{input_tokens=>999}}}),"\n";
print encode_json({event=>'result',result=>{status=>'SUCCESS',
    usage=>{input_tokens=>($first ? 12 : 7),output_tokens=>($first ? 4 : 2)},
    structured_output=>{result=>{ready=>{refs=>{plan=>($first ? 'premature' : 'complete')},extra_refs=>[]}}}}}),"\n" unless $interrupt;
exit 0 unless $first;
open my $out,'>',"$ENV{HOME}/.gemini/observed" or die $!;
print {$out} $ENV{TMPDIR};
close $out or die $!;
sleep 15;
AGY
    put('.servitor/resources.json',{version=>1,providers=>{agy=>'trial'},resources=>{trial=>{}},
        reports=>{agy=>[qw(input_tokens output_tokens)]}});
    put('.servitor/executors.json',{version=>1,executors=>{default=>{providers=>[{provider=>'agy'}]}}});
    my $agy = start('agyscratch',20,'input_tokens');
    my $timed = advance('timeout_retry')->{data}{previous_attempts}[0];
    my $session = one(qw(run sessions),$timed->{launch_id});
    is($session->{exit_status},124,'agy interrupted by supervisor');
    is($session->{session_handle},'11111111-2222-4333-8444-555555555555','retain interrupted agy session');
    open my $signal,'<','.gemini/observed' or die $!;
    my $scratch = <$signal>;
    like($scratch,qr{/servitor\.\w+/servitor-agy-\w+$},'managed scratch belongs to scheduler');
    ok(!-e $scratch,'scheduler removed interrupted agy prompt and scratch');
    $scratch =~ s{/[^/]+$}{};
    ok(!-e $scratch,'scheduler removed attempt directory');
    is($timed->{usage_state},'reported','final usage survived interruption before EOF');
    is(balance($agy)->{units}{input_tokens}{reported},12,'only final counters settled before retry');
    my $accepted = advance('transition_receipt');
    is($accepted->{data}{result}{refs}{plan},'complete','only successful retry contributes the result');
    my $settled = balance($agy);
    is($settled->{attempts},2,'two measured attempts without manual reconciliation');
    is($settled->{units}{input_tokens}{reported},19,'each attempt counted once');
    is($settled->{units}{output_tokens}{reported},6,'output counted once across both attempts');

    # This time the supervisor interrupts the CLI before the final event.
    # An intermediate usage update is not a receipt for the whole call.
    unlink '.gemini/observed' or die $!;
    put('.gemini/before-result','1');
    my $metered = start('agyearly',{input_tokens=>20,output_tokens=>10});
    my $pending = advance('timeout_retry');
    my $miss = $pending->{data}{previous_attempts}[0];
    is($miss->{usage_state},'missing','pre-result timeout records missing usage');
    is(one(qw(run sessions),$miss->{launch_id})->{exit_status},124,'pre-result deadline enforced');
    my $blocked = advance('admission_suspended');
    my $before = balance($metered);
    is($before->{attempts},1,'retry has not entered provider');
    is($before->{units}{input_tokens}{unknown},1,'step update does not establish input usage');
    is($before->{units}{output_tokens}{unknown},1,'output usage missing too');
    put('input-charge',{input_tokens=>12});
    one(qw(resource reconcile),$miss->{attempt_id},qw(--file input-charge));
    my $change = advance('admission_changed');
    like($change->{blocker},qr/output_tokens/,'remaining counter identified');
    unlike($change->{blocker},qr/input_tokens/,'reconciled counter no longer blocks admission');
    is(one('step')->{status},'waiting','one unresolved limit keeps automatic retry suspended');
    my $partial = balance($metered);
    is($partial->{attempts},1,'partial reconciliation starts no model call');
    is($partial->{units}{input_tokens}{remaining},8,'first counter charged once');
    is($partial->{units}{output_tokens}{unknown},1,'missing counter stays unknown');
    put('output-charge',{output_tokens=>4});
    one(qw(resource reconcile),$miss->{attempt_id},qw(--file output-charge));
    my $resumed = advance('transition_receipt');
    is($resumed->{data}{launch_id},$blocked->{data}{launch_id},'same suspended retry automatically admitted');
    my $after = balance($metered);
    is_deeply([@$after{qw(attempts pending reconciled)}],[2,0,1],'exactly two attempts with one reconciliation');
    is_deeply([map { $after->{units}{$_}{reported} } qw(input_tokens output_tokens)],[19,6],
        'manual and automatic counters each contribute once');
}
done_testing;
