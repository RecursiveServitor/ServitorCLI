#!/usr/bin/env perl
use strict;
use warnings;
use Cwd qw(abs_path);
use File::Path qw(make_path);
use File::Temp qw(tempdir);
use FindBin;
use JSON::PP;
use Test::More;
use Fcntl qw(LOCK_EX LOCK_NB);
use Time::HiRes qw(sleep);

my $cli = abs_path("$FindBin::Bin/../bin/servitor");
my $dir = tempdir(CLEANUP=>1);
END { chdir '/' }
local $ENV{XDG_STATE_HOME} = "$dir/state";
local $ENV{PATH} = "$dir:$ENV{PATH}";
local $ENV{FIXTURE} = $dir;
chdir $dir or die $!;
make_path('.servitor/providers','.servitor/workflows');

sub put {
    my ($path,$body,$executable) = @_;
    open my $fh,'>:raw',$path or die $!;
    print {$fh} $body or die $!;
    close $fh or die $!;
    chmod 0700,$path or die $! if $executable;
}
sub one {
    open my $pipe,'-|',$cli,@_ or die $!;
    my @out = map { decode_json($_) } <$pipe>;
    close $pipe or die "@_ failed\n";
    return $_[0] eq 'drain' ? $out[-1] : $out[0];
}

delete @ENV{grep { /^SERVITOR_/ } keys %ENV};
put('at',"#!/bin/sh\nexec sh\n",1);
for my $provider (qw(alpha beta)) {
    put(".servitor/providers/$provider",<<'SH',1);
#!/bin/sh
set -eu
cat >/dev/null
echo "$SERVITOR_RUN_ID $(basename "$SERVITOR_WORKER") $SERVITOR_AUTHORIZATION_ID" >> calls
if test -f hold; then touch entered; while test -f hold; do /bin/sleep .02; done; fi
if ! test -f missing; then echo '{"credits":3,"tokens":1}' > "$SERVITOR_USAGE_FILE"; fi
if test -f fail && test "$(basename "$SERVITOR_WORKER")" = alpha; then exit 13; fi
SH
}
sub configure {
    my ($pool,@units) = @_;
    put('.servitor/resources.json',encode_json({version=>1,
        providers=>{alpha=>$pool,beta=>$pool},resources=>{$pool=>{}},
        reports=>{alpha=>\@units,beta=>\@units}}));
}
sub create {
    my ($name,$amount)=@_;
    put('grant',encode_json({mode=>'measured',objective=>'Trial',operation_id=>$name,
        allocations=>[{resource=>'shared',unit=>'credits',amount=>$amount}]}));
    return one(qw(authorization create --file grant))->{authorization_id};
}
sub edit {
    my ($id,$rev,$action,@args)=@_;
    one('authorization',$action,'--id',$id,'--expected',$rev,'--operation-id',"$id-$rev",@args);
}
sub increase {
    my ($id,$rev,$delta)=@_;
    edit($id,$rev,'increase',qw(--resource shared --unit credits --amount),$delta);
}
sub counter { one(qw(authorization balance --id),$_[0])->{resources}{shared}{units}{credits} }
sub schedule {
    my ($id,@args)=@_;
    return one(qw(schedule --json --generation 1 --countdown 0 --provider alpha --prompt demo --authorization-id),$id,@args)->{run_id};
}
sub check_wait {
    my ($launch,$reason)=@_;
    my $run=one(qw(run show),$launch);
    is($run->{state},'admission_wait',"park on $reason");
    like($run->{detail},qr/\Q$reason\E/,"expose $reason");
    return $run->{admission_entry};
}
sub resume { is(system($cli,'resource','resume',$_[0]),0,'recheck parked attempt') }
sub calls {
    open my $fh,'<','calls' or return [];
    my @lines=<$fh>;
    chomp @lines;
    return \@lines;
}
my $a=create('a',2);
my $b=create('b',4);
my $meta=one(qw(authorization show --id),$a);
is($meta->{mode},'measured','measured mode pinned');
ok($meta->{spending_enabled},'active measured Run');
ok(system($cli,qw(schedule --provider alpha --generation 1 --prompt demo --shadow-authorization-id),$a)!=0,
    'measured ID cannot be downgraded');
put('shadow',encode_json({objective=>'Trial',operation_id=>'s'}));
my $shadow=one(qw(authorization create --file shadow))->{authorization_id};
ok(system($cli,qw(schedule --provider alpha --generation 1 --prompt demo --authorization-id),$shadow)!=0,
    'shadow ID conveys no authority');
my $launch=schedule($a);
my $entry=check_wait($launch,'unmapped');
configure('other','credits');
resume($entry);
$entry=check_wait($launch,'unallocated');
configure('shared','tokens');
resume($entry);
$entry=check_wait($launch,'unsupported credits');
configure('shared','credits');
ok(!edit($a,1,'pause')->{spending_enabled},'paused before re-entry');
resume($entry);
$entry=check_wait($launch,'run_paused');
is_deeply(calls(),[],'no provider entry yet');
edit($a,2,'resume');
resume($entry);
is_deeply(calls(),["$launch alpha $a"],'one bound entry');
is(one(qw(run show),$launch)->{authorization_id},$a,'run shows enforced binding');
is(one(qw(authorization launches --id),$a)->{authorization_id},$a,'trace shows enforced binding');
my $usage=one(qw(resource usage --run),$launch)->{entries}[0];
is_deeply([@$usage{qw(authorization_id authorization_revision units)}],[$a,3,['credits']],'reservation pins authority and allocated units');
is(counter($a)->{overrun},1,'measured overshoot visible');
my $next=schedule($a);
$entry=check_wait($next,'exhausted credits');
my $other=schedule($b);
is(counter($b)->{remaining},1,'independent allocation remains usable');
increase($a,3,4);
resume($entry);
is(counter($a)->{remaining},0,'increase admits one more call');
is(scalar @{calls()},3,'one provider per admitted launch');
put('missing','');
my $partial=schedule($b);
unlink 'missing';
is(one(qw(run show),$partial)->{state},'finished','missing usage keeps successful result');
my $blocked=schedule($b);
$entry=check_wait($blocked,'run_unknown credits');
my $attempt=one(qw(run sessions),$partial)->{attempt_id};
put('actual','{"credits":0}');
one(qw(resource reconcile),$attempt,qw(--file actual));
edit($b,1,'close');
resume($entry);
check_wait($blocked,'run_closed');
is(scalar @{calls()},4,'closure prevents re-entry after reconciliation');

my $c=create('fallback',3);
put('fail','');
local $ENV{SERVITOR_ALPHA_FALLBACK}='beta';
my $failed=schedule($c);
$entry=check_wait($failed,'exhausted credits');
increase($c,1,3);
resume($entry);
is_deeply([@{calls()}[-2,-1]],["$failed alpha $c","$failed beta $c"],'fallback charged without repeating primary');
unlink 'fail';
my $child;
{
    local $ENV{SERVITOR_RUN_ID}=$failed;
    $child=one(qw(schedule --json --provider alpha --generation 1 --prompt child))->{run_id};
}
check_wait($child,'exhausted credits');
is(one(qw(run show),$child)->{authorization_id},$c,'child inherits measured mode');
my $source=one(qw(run sessions),$failed)->{attempt_id};
my $continued=one(qw(schedule --json --generation 1 --resume-attempt),$source,'--prompt','again')->{run_id};
check_wait($continued,'exhausted credits');

my $late=create('late',10);
put('hold','');
my $pid=fork // die $!;
if (!$pid) { schedule($late); exit 0 }
for (1..200) { last if -f 'entered'; sleep .02 }
ok(-f 'entered','in-flight call entered');
edit($late,1,'close');
configure('other','credits');
unlink 'hold';
waitpid($pid,0);
is($?,0,'close does not terminate admitted work');
is(counter($late)->{reported},3,'late settlement uses original resource after close and remap');

# Hold a prospective reservation after the balance read, before SQLite
# receives the decision. A competing lifecycle writer must serialize.
configure('shared','credits');
my $serial=create('serial',10);
my ($sqlite) = grep { -x $_ } map { "$_/sqlite3" } split /:/,$ENV{PATH};
local $ENV{REAL_SQLITE}=$sqlite;
put('sqlite3',<<'SH',1);
#!/bin/sh
case "$*" in
  *"INSERT INTO measured_entries"*)
    touch deciding
    for i in $(seq 1 500); do
      test -f release && break
      /bin/sleep .02
    done ;;
esac
exec "$REAL_SQLITE" "$@"
SH
my $entrant=fork // die $!;
if (!$entrant) { schedule($serial); exit 0 }
for (1..200) { last if -f 'deciding'; sleep .02 }
ok(-f 'deciding','meter reached final reservation');
my $writer=fork // die $!;
if (!$writer) { edit($serial,1,'pause'); put('paused',''); exit 0 }
sleep .3;
ok(!-f 'paused','pause cannot overtake the meter between check and reservation');
put('release','');
for ($entrant,$writer) { waitpid($_,0); is($?,0,'serialized operation succeeded') }
unlink 'sqlite3';
is(counter($serial)->{reported},3,'reservation settled after concurrent pause');
check_wait(schedule($serial),'run_paused');

# Interrupt the meter after it has started SQLite for settlement. The
# database writer must still exclude a competing decision until commit.
my $crash=create('orphan',3);
put('sqlite3',<<'SH',1);
#!/bin/sh
case "$*" in
  *"UPDATE resource_usage SET state='reported'"*)
    meter=$PPID
    grep -aq '/resource' "/proc/$meter/cmdline" || exit 1
    kill -KILL "$meter" || exit 1
    for i in $(seq 1 500); do
      test ! -d "/proc/$meter" && break
      /bin/sleep .02
    done
    touch settling
    for i in $(seq 1 500); do
      test -f settle && break
      /bin/sleep .02
    done
    "$REAL_SQLITE" "$@" && touch committed
    exit $? ;;
esac
exec "$REAL_SQLITE" "$@"
SH
my $client=fork // die $!;
if (!$client) { schedule($crash); exit 0 }
for (1..300) { last if -f 'settling'; sleep .02 }
ok(-f 'settling','settlement writer survived the interrupted meter');
{
    open my $lock,'>>',"$dir/state/servitor/usage.lock" or die $!;
    ok(!flock($lock,LOCK_EX|LOCK_NB),'uncommitted settlement still excludes new decisions');
}
put('settle','');
waitpid($client,0);
for (1..300) { last if -f 'committed'; sleep .02 }
ok(-f 'committed','orphaned settlement committed');
unlink 'sqlite3';
check_wait(schedule($crash),'exhausted credits');

# The first exhausted counter closes the route even if others remain.
put('multi',encode_json({mode=>'measured',objective=>'Trial',operation_id=>'multi',
    allocations=>[{resource=>'shared',unit=>'credits',amount=>20},{resource=>'shared',unit=>'tokens',amount=>1}]}));
my $multi=one(qw(authorization create --file multi))->{authorization_id};
configure('shared','credits','tokens');
schedule($multi);
check_wait(schedule($multi),'exhausted tokens');
is(counter($multi)->{remaining},17,'other unit still positive');
# A failed report write leaves the reservation pending even when the
# scheduler is alive and ready to invoke a fallback.
my $gap=create('gap',6);
configure('shared','credits');
put('fail','');
put('sqlite3',<<'SH',1);
#!/bin/sh
case "$*" in
  *"UPDATE resource_usage SET state='reported'"*) exit 1 ;;
esac
exec "$REAL_SQLITE" "$@"
SH
my $gap_launch=schedule($gap);
unlink 'sqlite3','fail';
my $pending=check_wait($gap_launch,'run_interrupted');
if ($pending) {
    my $lost=one(qw(run sessions),$gap_launch)->{attempt_id};
    put('actual','{"credits":3}');
    one(qw(resource reconcile),$lost,qw(--file actual));
    resume($pending);
    is(counter($gap)->{reported},6,'reconciled primary and fallback both settle');
    is_deeply([@{calls()}[-2,-1]],["$gap_launch alpha $gap","$gap_launch beta $gap"],
        'reconciliation continues at fallback');
}

# Simulate a lost attribution row while a measured launch is parked.
my $broken=create('broken',2);
edit($broken,1,'pause');
my $parked=schedule($broken);
my $key=check_wait($parked,'run_paused');
my $db="$dir/state/servitor/runs.sqlite3";
my $before=calls();
is(system('sqlite3',$db,"DELETE FROM launch_attribution WHERE run_id='$parked'"),0,'remove launch binding');
ok(system($cli,'resource','resume',$key)!=0,'lost binding cannot downgrade to an unbound launch');
is_deeply(calls(),$before,'no provider entry under incomplete authority');
is_deeply(one(qw(resource usage --run),$parked)->{entries},[],'failed check rolls back reservation');
is(system('sqlite3',$db,"INSERT INTO launch_attribution VALUES('$parked','$broken')"),0,'restore binding');
resume(one(qw(run show),$parked)->{admission_entry});
check_wait($parked,'run_paused');
delete $ENV{SERVITOR_ALPHA_FALLBACK};

# A subscription authorizes entry without promising that any particular
# counter exists. Explicit limits still require supported, settled reports.
my $defaults='.servitor/run-defaults.json';
my $routes={version=>1,providers=>{alpha=>'shared',beta=>'paid'},resources=>{shared=>{},paid=>{}}};
put('.servitor/resources.json',encode_json($routes));
my $subscription={access=>'subscription'};
my $paid={access=>'metered',limits=>{credits=>6}};
sub defaults { put($defaults,encode_json({version=>1,grants=>$_[0]})) }
sub inherited {
    my ($key,@args)=@_;
    put('grant',encode_json({mode=>'measured',objective=>'Trial',operation_id=>$key,@args}));
    return one(qw(authorization create --file grant));
}
defaults({shared=>$subscription});
my $auto=inherited('automatic');
my $sub=$auto->{authorization_id};
is_deeply($auto->{source}{grants},{shared=>{access=>'subscription',origin=>'project',providers=>['alpha']}},
    'snapshot contains the allowed subscription providers');
ok(!exists $auto->{allocations},'no artificial counters');
my $free=schedule($sub);
is(one(qw(run show),$free)->{state},'finished','subscription without declared reports can enter');
is_deeply(one(qw(resource usage --run),$free)->{entries}[0]{units},[],'meter records empty set of required units');
is(counter($sub)->{reported},3,'subscription consumption visible');
is(counter($sub)->{overrun},0,'unlimited counter has no overrun');
ok(!defined counter($sub)->{remaining},'Run makes no quota claim');
put('missing','');
schedule($sub);
unlink 'missing';
is(one(qw(run show),schedule($sub))->{state},'finished','no invented report obligation');
edit($sub,1,'pause');
my $held=check_wait(schedule($sub),'run_paused');
edit($sub,2,'resume');
resume($held);
is(counter($sub)->{reported},9,'pause and resume apply without limits');

my $small={access=>'subscription',limits=>{credits=>2}};
my $limited=inherited('smaller',run_overrides=>{shared=>$small});
my $small_id=$limited->{authorization_id};
is($limited->{source}{grants}{shared}{origin},'run','override records its origin');
my $unsupported=check_wait(schedule($small_id),'unsupported credits');
$routes->{reports}={alpha=>['credits'],beta=>['credits']};
put('.servitor/resources.json',encode_json($routes));
resume($unsupported);
is(counter($small_id)->{overrun},1,'per-Run limit uses measured settlement');
check_wait(schedule($small_id),'exhausted credits');
is(one(qw(run show),schedule($sub))->{state},'finished','other Run unaffected');
# Interrupt a real provider while its scheduler holds a reservation. The
# confirmed stop settles the invocation but cannot manufacture token counts.
for my $limited (0,1) {
    my $id = $limited ? create('stop-finite',8) : inherited('stop-subscription')->{authorization_id};
    unlink 'entered';
    put('hold','');
    my $child = fork // die $!;
    unless ($child) {
        open STDOUT,'>','stop-output' or die $!;
        exec $cli,qw(schedule --json --generation 1 --countdown 0 --provider alpha --prompt stop --authorization-id),$id;
        die $!;
    }
    for (1..500) { last if -f 'entered'; sleep .02 }
    unless (-f 'entered') { unlink 'hold'; die "Provider did not start" }
    my ($launch) = split ' ',calls()->[-1];
    is(system($cli,'stop','--run-id',$launch),0,'explicit stop completes');
    unlink 'hold';
    waitpid($child,0);
    my $entry = one(qw(resource usage --run),$launch)->{entries}[0];
    is($entry->{state},'missing','stopped attempt has missing usage');
    is_deeply($entry->{metrics},{},'no invented metrics');
    my $session = one(qw(run sessions),$launch);
    ok(defined($session->{ended_at}) && !defined($session->{exit_status}),'stop closes the clock without inventing an exit code');
    my $pool = one(qw(authorization balance --id),$id)->{resources}{shared};
    is($pool->{pending},0,'no pending slot after confirmed termination');
    is($pool->{attempts},1,'interrupted invocation remains counted');
    if ($limited) {
        my $parked = check_wait(schedule($id),'run_unknown credits');
        put('confirmed','{"credits":2}');
        one(qw(resource reconcile),$entry->{attempt},qw(--file confirmed));
        resume($parked);
        is(counter($id)->{reported},5,'evidence can resolve the gap before readmission');
    } else {
        is(one(qw(run show),schedule($id))->{state},'finished','subscription can continue without an invented limit');
    }
}
defaults({shared=>$subscription,paid=>$paid});
is_deeply(inherited('automatic'),$auto,'edits cannot widen the original creation receipt');
is_deeply(inherited('smaller',run_overrides=>{shared=>$small}),$limited,'replay keeps the exact narrower grant');
my $new=inherited('expanded');
is($new->{source}{grants}{paid}{origin},'project','future Runs see the paid default');
my $removed=inherited('removed',run_overrides=>{paid=>undef});
ok(!exists $removed->{source}{grants}{paid},'explicit null removes a default');
is_deeply($removed->{source}{grants}{shared},$auto->{source}{grants}{shared},'unrelated grants inherited');
{
    local $ENV{SERVITOR_ALPHA_FALLBACK}='beta';
    put('fail','');
    my $count=@{calls()};
    my $declined=schedule($sub);
    check_wait($declined,'unallocated');
    is(scalar @{calls()},$count+1,'unapproved paid fallback never entered');
    $routes->{providers}{beta}='shared';
    put('.servitor/resources.json',encode_json($routes));
    check_wait(schedule($sub),'provider_not_granted');
    is(scalar @{calls()},$count+2,'live remapping cannot add a provider to subscription access');
    $routes->{providers}{beta}='paid';
    put('.servitor/resources.json',encode_json($routes));
    my $authorized=schedule($new->{authorization_id});
    is((calls()->[-1]),"$authorized beta $new->{authorization_id}",'explicit paid grant funds fallback');
    is(one(qw(authorization balance --id),$new->{authorization_id})->{resources}{paid}{units}{credits}{remaining},3,
        'paid fallback settled under its own counter');
    unlink 'fail';
}
edit($sub,3,'close');
check_wait(schedule($sub),'run_closed');
put($defaults,'malformed');
is_deeply(inherited('automatic'),$auto,'replay does not parse edited files');
my $legacy=create('legacy-explicit',4);
is(counter($legacy)->{allocated},4,'explicit allocations remain independent of defaults');
unlink $defaults;

# Linked checkouts share a project identity but may map the same provider
# name to different executables. Only the original checkout may spend.
system('git','init','-q',"$dir/main")==0 or die;
chdir "$dir/main" or die $!;
system(qw(git -c user.name=Trial -c user.email=trial@example.org commit -qm base --allow-empty))==0 or die;
system('git','worktree','add','-q','--detach',"$dir/tree")==0 or die;
my $rooted=create('rooted',10);
chdir "$dir/tree" or die $!;
make_path('.servitor/providers');
put('.servitor/providers/alpha',"#!/bin/sh\ntouch wrong-checkout\n",1);
configure('shared','credits');
check_wait(schedule($rooted),'wrong_provider_root');
ok(!-f 'wrong-checkout','linked worktree cannot substitute its own executable');
is(counter($rooted)->{remaining},10,'shared ledger still shows original balance');
done_testing;
