#!/usr/bin/env perl
use strict;
use warnings;
use FindBin;
use File::Temp qw(tempdir);
use Cwd qw(abs_path);
use JSON::PP;
use Test::More;

my $cli = abs_path("$FindBin::Bin/../bin/servitor");
my $dir = tempdir(CLEANUP=>1);
END { chdir '/' }
chdir $dir or die $!;
local $ENV{PATH} = "$dir:$ENV{PATH}";
local $ENV{XDG_STATE_HOME} = "$dir/state";
delete @ENV{grep { /^SERVITOR_/ } keys %ENV};
my $db = "$dir/state/servitor/runs.sqlite3";
sub put {
    open my $fh,'>',$_[0] or die $!;
    print {$fh} $_[1];
    close $fh or die $!;
}
sub script { put(@_); chmod 0700,$_[0] or die $! }
sub read_file { open my $fh,'<',$_[0] or die $!; local $/; scalar <$fh> }
sub sql {
    open my $pipe,'-|','sqlite3','-batch','-cmd','.timeout 10000',$db,$_[0] or die $!;
    local $/;
    my $value = <$pipe> // '';
    close $pipe or die $_[0];
    $value =~ s/\n\z//;
    return $value;
}
sub newest { sql("SELECT $_[0] FROM runs ORDER BY rowid DESC LIMIT 1") }
sub checkpoint { sql("SELECT entry FROM admission_checkpoints WHERE run='".newest('id')."'") }
sub resume { system($cli,qw(resource resume),$_[0]) == 0 }
sub configure {
    put('.servitor/resources.json',encode_json({version=>1,
        resources=>{pool=>{max_attempts=>$_[0]}},providers=>{alpha=>'pool',beta=>'pool'}}));
}
sub launch {
    system($cli,qw(schedule --wait-resource --provider alpha --generation 1 --countdown 0 --prompt example),@_) == 0
}
mkdir '.servitor';
mkdir '.servitor/providers';
script('at',"#!/bin/sh\nexec /bin/sh\n");
script('guard',<<'SH');
#!/bin/sh
echo checked >> checks
if [ -f interrupt ]; then
  rm interrupt
  kill -KILL "$PPID"
fi
test ! -f decline
SH
for my $provider (qw(alpha beta)) {
    script(".servitor/providers/$provider",<<'SH');
#!/bin/sh
set -eu
echo "$(basename "$SERVITOR_WORKER")" >> calls
cat > delivered
echo '{"credits":1}' > "$SERVITOR_USAGE_FILE"
if test -f transient; then exit 75; fi
if test -f session; then
  "$SERVITOR_RECORDER" session_handle "$SERVITOR_ATTEMPT_ID" 'saved handle'
  echo "$SERVITOR_RESUME_HANDLE" > handle
fi
case "$SERVITOR_WORKER" in
  */alpha) if test -f fail-primary; then echo 'primary evidence'; exit 42; fi ;;
esac
exit 0
SH
}
configure(0);
put('input','original');
ok(launch('--file','input','--guard',"$dir/guard"),'denied first entry parks successfully');
is(newest('state'),'admission_wait','no launch failure');
ok(!-e 'calls','no provider');
my $first = checkpoint();
is($first,sql('SELECT entry FROM resource_refusals'),'checkpoint and refusal agree');
put('input','changed');
mkdir 'other';
chdir 'other' or die $!;
ok(!resume($first),'different project cannot claim entry');
chdir $dir or die $!;
ok(resume($first),'still blocked');
my $again = checkpoint();
isnt($again,$first,'recheck creates a new decision');
ok(!resume($first),'stale decision cannot resume later wait');
configure(1);
my @children;
for (1..2) {
    my $pid = fork // die $!;
    if (!$pid) { exit(resume($again) ? 0 : 1) }
    push @children,$pid;
}
my $wins = 0;
for (@children) { waitpid($_,0); ++$wins unless $? }
is($wins,1,'one claimant');
is(newest('state'),'finished','same launch completed');
is(read_file('calls'),"alpha\n",'one entry');
is(read_file('checks'),"checked\n" x 3,'guard rechecked on every decision');
like(read_file('delivered'),qr/original/,'original resolved input delivered');
is(checkpoint(),'','admitted checkpoint consumed');
ok(!resume($again),'completed launch cannot be replayed');

configure(2);
put('fail-primary','');
{
    local $ENV{SERVITOR_ALPHA_FALLBACK} = 'beta';
    ok(launch(),'fallback denied after failed attempt');
}
is(newest('state'),'admission_wait','fallback waits');
my $fallback = checkpoint();
configure(3);
ok(resume($fallback),'fallback resumed');
is(read_file('calls'),"alpha\nalpha\nbeta\n",'primary not repeated');
like(read_file('delivered'),qr/primary evidence/,'prior error delivered');
unlink 'fail-primary';

script('job-once',"#!/bin/sh\necho done >> jobs\necho job-evidence\n");
{
    local $ENV{SERVITOR_GENERATION}=1;
    local $ENV{SERVITOR_COUNTDOWN}=1;
    local $ENV{SERVITOR_CALLER_PROMPT}="$dir/input";
    open my $pipe,'|-',$cli,qw(schedule --wait-resource --provider alpha --continue) or die $!;
    print {$pipe} "$dir/job-once\0";
    ok(close($pipe),'job followed by denied provider');
}
is(newest('state'),'admission_wait','job waiting for provider');
configure(4);
ok(resume(checkpoint()),'resume after job');
is(read_file('jobs'),"done\n",'job ran once');
like(read_file('delivered'),qr/job-evidence\n\nExit status: 0/,'job output preserved');

put('interrupt','');
ok(!launch('--guard',"$dir/guard"),'scheduler killed before meter decision');
is(newest('state'),'admitting','unsettled decision');
my $lost = checkpoint();
is(sql("SELECT count(*) FROM resource_refusals WHERE entry='$lost'"),0,'no invented refusal');
ok(resume($lost),'recover dead scheduler before decision');
is(newest('state'),'admission_wait','recovered owner observed refusal');
put('decline','');
configure(5);
ok(!resume(checkpoint()),'guard can revoke entry');
is(newest('state'),'failed','guard error remains terminal');
is(checkpoint(),'','revoked checkpoint retired');

configure(0);
ok(launch(),'park before stop');
my $stopped = checkpoint();
my $workdir = sql("SELECT workdir FROM run_resources WHERE run='".newest('id')."'");
is(system($cli,'stop',newest('id')),0,'stop parked run without live runner');
is(newest('state'),'stopped','stopped');
ok(!-d $workdir,'checkpoint directory cleaned');
ok(!resume($stopped),'stopped run cannot re-enter');
unlink 'decline';
# Drop the meter response after its SQL transaction commits. The scheduler
# cannot run another command, including an EXIT trap, before it dies.
script('perl',<<'SH');
#!/bin/sh
if [ "$2" = _begin ] && [ -f disconnect ]; then
  rm disconnect
  /usr/bin/perl "$@" > /dev/null || exit 1
  kill -KILL "$7"
  exit 1
fi
exec /usr/bin/perl "$@"
SH
put('disconnect','');
ok(!launch(),'lost refusal response');
is(newest('state'),'admission_wait','refusal and wait committed together');
my $receipt = checkpoint();
is(sql("SELECT count(*) FROM resource_refusals WHERE entry='$receipt'"),1,'one durable refusal');
my $saved = sql("SELECT workdir FROM run_resources WHERE run='".newest('id')."'");
put("$saved/guard","$dir/guard");
ok(!resume($receipt),'changed control file rejected');
unlink "$saved/guard";
put('.servitor/resources.json','{"version":1,"providers":{},"resources":{}}');
ok(resume($receipt),'missing route parks instead of bypassing metering');
is(newest('state'),'admission_wait','still parked');
like(newest('detail'),qr/alpha unmapped/,'missing route visible');
configure(5);
put('session','');
ok(resume(checkpoint()),'restored mapping');
my $source = sql('SELECT attempt_id FROM provider_attempts ORDER BY rowid DESC LIMIT 1');
ok(launch('--resume-attempt',$source),'session continuation waits');
configure(6);
ok(resume(checkpoint()),'resume session continuation');
is(read_file('handle'),"saved handle\n",'session handle survived wait');
unlink 'session';

script('sleep',"#!/bin/sh\necho \"\$1\" >> delays\n");
put('transient','');
configure(7);
ok(launch(),'retry hits cap');
is(newest('state'),'admission_wait','retry is waiting');
configure(8);
ok(resume(checkpoint()),'retry again reaches threshold');
is(read_file('delays'),"5\n10\n",'backoff preserved across resume');
unlink 'transient';
configure(9);
ok(resume(checkpoint()),'last retry finishes');

mkdir 'gate';
{
    local $ENV{SERVITOR_WORKSPACE_GATE} = "$dir/gate";
    ok(launch(),'park with workspace gate');
}
put('gate/closed.json','{}');
configure(10);
ok(!resume(checkpoint()),'closed workspace prevents re-entry');
is(newest('state'),'failed','handoff closure remains terminal');
is(checkpoint(),'','closed workspace retires checkpoint');
is(sql("SELECT count(*) FROM resource_usage"),9,'closed workspace acquired no slot');

put('disconnect','');
ok(!launch(),'lost admission response');
is(newest('state'),'admitted','reservation and checkpoint consumption committed together');
is(checkpoint(),'','uncertain attempt cannot be re-entered');
ok(!resume(newest('detail')),'no replay after admission');
is(sql("SELECT count(*) FROM resource_usage WHERE state='pending'"),1,'uncertain usage remains for reconciliation');
done_testing;
