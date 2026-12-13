#!/usr/bin/env perl
use strict;
use warnings;
use FindBin;
use lib "$FindBin::Bin/../lib", "$FindBin::Bin";
use EffectReplay ();
use File::Temp qw(tempdir);
use JSON::PP;
use Test::More;
my $cli="$FindBin::Bin/../bin/servitor";
my $tmp=tempdir(CLEANUP=>1);
chdir $tmp or die $!;
local $ENV{XDG_STATE_HOME}="$tmp/state";
sub put { open my $f,'>',$_[0] or die $!; print {$f} $_[1]; close $f or die $! }
sub call {
    open my $f,'-|',$cli,@_ or die $!;
    my @out = map {decode_json($_)} <$f>;
    close $f or die "@_ failed";
    return $out[0];
}
put('adapter',<<'ADAPTER');
#!/usr/bin/env perl
use strict; use warnings; use JSON::PP;
my $q=decode_json(do {local $/; <STDIN>});
my $state='absent';
if (-e 'lose_ack') {
    open my $log,'>>','calls' or die $!;
    print {$log} "$ARGV[0] $q->{operation_id}\n";
}
sub apply_write {
    open my $f,'>','destination' or die $!;
    print {$f} $q->{candidate};
    close $f or die $!;
    open my $log,'>>','writes' or die $!;
    print {$log} "$q->{operation_id}\n";
    close $log or die $!;
    if (-e 'replay') {
        open my $key,'>','accepted' or die $!;
        print {$key} $q->{operation_id};
        close $key or die $!;
    }
}
if ($q->{candidate} eq 'other') { $state='present' }
# Only replay enables an available write endpoint during a read outage.
elsif ($ARGV[0] eq 'apply' && -e 'replay' && -e 'destination') {
    open my $prior,'<','accepted' or die $!;
    my $same=<$prior> eq $q->{operation_id};
    apply_write() unless -e 'keyed' && $same;
    $state='present';
}
elsif (-e 'stale') { $state='absent' }
elsif(-e 'unobservable') { $state='unknown' }
elsif(-e 'destination') {
    open my $f,'<','destination' or die $!;
    $state=<$f> eq $q->{candidate} ? 'present' : 'conflict';
} elsif($ARGV[0] eq 'apply') {
    apply_write();
    if (-e 'lose_ack') {
        open my $flag,'>','unobservable' or die $!;
        exit 1;
    }
    $state='present';
}
print encode_json({state=>$state,target=>$q->{target},candidate=>$q->{candidate},release=>'published/1'});
ADAPTER
chmod 0700,'adapter';
put('policy',encode_json({definition=>'release',states=>{publish=>{effect=>{adapter=>'./adapter',target=>'release/1'},outcomes=>{published=>'finish'}}}}));
put('def',encode_json({initial=>'publish',states=>[qw(publish done)],terminal=>['done'],transitions=>[
    {from=>'publish',name=>'finish',to=>'done',requires=>[qw(candidate release)]}]}));
call(qw(workflow definition publish --id release --expected 0 --file def));
sub start { call(qw(workflow instance start --id),$_[0],qw(--definition release --revision 1 --ref candidate=abc)) }
sub step { call(qw(step --policy policy)) }
{
    local $ENV{XDG_STATE_HOME}="$tmp/invalid";
    put('invalid-def',encode_json({initial=>'publish',states=>[qw(publish done)],terminal=>['done'],transitions=>[
        {from=>'publish',name=>'finish',to=>'done',requires=>[qw(candidate release unavailable)]}]}));
    call(qw(workflow definition publish --id release --expected 0 --file invalid-def));
    start('invalid');
    my $first = step();
    is($first->{state},'preparation_blocked','unfulfillable transition blocks before reservation');
    like($first->{detail},qr/Effect outcome cannot advance/,'blocker identifies the effect mapping');
    step() for 1..3;
    ok(!-e 'destination','unfulfillable transition cannot publish externally');
    # Recreate an older controller's reserved action with no pinned requirements.
    # The adapter's observe operation reports absent, so apply would write.
    my $id = $first->{action};
    call(qw(workflow transition reserve --id invalid --expected 0 --name finish --operation-id),$id);
    my ($digest) = split / /, qx(sha256sum adapter);
    my $data = encode_json({instance=>'invalid',sequence=>0,launch_id=>$id,cwd=>$tmp,reserved=>1,
        outcomes=>{published=>'finish'},effect=>{operation_id=>$id,adapter=>"$tmp/adapter",digest=>$digest,
        candidate=>'abc',target=>'release/1',precondition=>'absent_or_same'}});
    $data =~ s/'/''/g;
    system('sqlite3',"$tmp/invalid/servitor/servitor.sqlite3",
        "UPDATE actions SET state='effect_applying',blocker=NULL,retry_at=NULL,data='$data' WHERE instance='invalid'")==0 or die;
    like(step()->{detail},qr/Effect outcome cannot advance/,'pending legacy action checks before apply');
    ok(!-e 'destination','legacy action leaves destination untouched');
}
start('first');
step(); step();
ok(!-e 'destination','intent recorded before external write');
like(call(qw(action list --instance first))->{data}{effect}{digest},qr/^[0-9a-f]{64}$/,'intent pins the release adapter');
step(); # durable apply intent
my $action=call(qw(action list --instance first));
is($action->{state},'effect_applying','safe to restart before apply');
my ($sqlite)=grep {-x $_} map {"$_/sqlite3"} split /:/,$ENV{PATH};
mkdir 'cut'; symlink "$FindBin::Bin/servitor-test-sqlite","$tmp/cut/sqlite3" or die $!;
{
    local $ENV{PATH}="$tmp/cut:$ENV{PATH}";
    local @ENV{qw(SERVITOR_TEST_SQLITE SERVITOR_TEST_CUT SERVITOR_TEST_CUT_MARKER)}=($sqlite,'effect_receipt',"$tmp/killed");
    system($cli,qw(step --policy policy));
    ok(-e 'killed' && -e 'destination','controller killed after destination success before receipt');
}
is(call(qw(action list --instance first))->{state},'effect_observing','interrupted write leaves observation as the only next step');
is(step()->{event},'effect_receipt','fresh controller recovers observed destination');
step(); step(); step();
is(call(qw(workflow instance show --id first))->{state},'done','receipt advances workflow after restart');
open my $writes,'<','writes' or die $!;
is(scalar(grep {/./} <$writes>),1,'external effect applied once');
start('second'); put('destination','other'); step(); step();
like(step()->{detail},qr/conflict/,'conflicting remote revision is preserved');
open my $dest,'<','destination' or die $!;
is(scalar <$dest>,'other','conflicting remote unchanged');
my $conflict=call(qw(action list --instance second));
my @abandon=(qw(effect abandon --id),$conflict->{id},qw(--target release/1 --candidate abc --authority operator --reason preserve-existing-release));
call(@abandon);
is(step()->{event},'effect_abandoned','retirement releases reservation without publishing');
is(call(@abandon)->{reason},'preserve-existing-release','operator disposition replays');
is(call(qw(workflow instance show --id second))->{state},'publish','abandonment makes no claim of publication');
put('unobservable','');
start('third'); step(); step();
my $unknown=step();
like($unknown->{detail},qr/unknown/,'unobservable destination blocks');
my @confirm=(qw(effect confirm --id),$unknown->{action},qw(--target release/1 --candidate abc --release published/1 --authority operator --reason independently-observed));
is(call(@confirm)->{authority},'operator','manual resolution attributes the supporting decision');
is(call(@confirm)->{release},'published/1','lost manual resolution receipt replays');
sub schedule_check {
    my ($offset)=@_;
    system('sqlite3',"$ENV{XDG_STATE_HOME}/servitor/servitor.sqlite3",
        "UPDATE actions SET retry_at=unixepoch()+($offset) WHERE instance='lost'")==0 or die;
}
for my $permanent (0,1) {
    local $ENV{XDG_STATE_HOME}="$tmp/outage-$permanent";
    unlink qw(destination unobservable writes calls stale);
    put('lose_ack','');
    call(qw(workflow definition publish --id release --expected 0 --file def));
    start('lost');
    step() for 1..3;
    my $lost=step();
    is($lost->{event},'effect_observation_pending','lost acknowledgement schedules observation');
    my $id=$lost->{action};
    my $intent=call(qw(action list --instance lost))->{data}{effect};
    schedule_check(3600);
    call(qw(workflow instance start --id independent --definition release --revision 1 --ref candidate=other));
    step() for 1..8;
    is(call(qw(workflow instance show --id independent))->{state},'done','unrelated work finishes during outage');
    schedule_check(-1);
    is(step()->{event},'effect_observation_pending','unknown observation rescheduled');
    put('stale','');
    schedule_check(-1);
    is(step()->{event},'effect_observation_pending','stale absence never authorizes another apply');
    unlink 'stale';
    schedule_check(-1);
    if ($permanent) {
        is(step()->{event},'effect_unresolved','exhausted observation budget parks');
        my $parked=call(qw(action list --instance lost));
        ok($parked->{data}{reserved} && !defined($parked->{retry_at}),'reservation retained without a timer');
        like($parked->{blocker},qr/verified release/,'names evidence required to reconsider');
        my $size=-s 'calls';
        step() for 1..4;
        is(-s 'calls',$size,'unchanged evidence triggers no more probes');
        my @retry=(qw(action retry --id),$id,qw(--expected 0 --attempt),$id,
            qw(--operation-id 33e7b5cf-0fd6-47be-85d2-f402559cf44a));
        my $retry=call(@retry);
        is($retry->{state},'effect_observing','explicit retry only observes');
        is(step()->{event},'effect_unresolved','one more unknown parks immediately');
        is_deeply(call(@retry),$retry,'replayed retry cannot replenish budget');
        call(qw(effect confirm --id),$id,qw(--target release/1 --candidate abc --release published/1 --authority operator --reason verified));
    } else {
        unlink 'unobservable';
        is(step()->{event},'effect_receipt','restored observation recovers receipt automatically');
    }
    EffectReplay::check($intent,$permanent);
    step() for 1..4;
    is(call(qw(workflow instance show --id lost))->{state},'done','original visit advanced');
    open my $log,'<','calls' or die $!;
    is_deeply([grep { /^apply / } <$log>],["apply $id\n"],'exactly one apply across controller restarts');
    open my $written,'<','writes' or die $!;
    is_deeply([<$written>],["$id\n"],'exactly one external write with the original identity');
}
chdir '/'; done_testing();
