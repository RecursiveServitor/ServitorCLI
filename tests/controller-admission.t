#!/usr/bin/env perl
use strict;
use warnings;
use Cwd qw(abs_path);
use File::Path qw(make_path);
use File::Temp qw(tempdir);
use FindBin;
use JSON::PP;
use Test::More;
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
sub action { return one(qw(action list --instance),$_[0]) }
sub until_state {
    my ($id,$state) = @_;
    for (1..80) {
        my $a = action($id);
        return $a if $a && $a->{state} eq $state;
        one('step');
        sleep .03;
    }
    die "Never reached $state for $id: " . encode_json(action($id));
}

put('at',<<'AT',1);
#!/bin/sh
sh || :
echo 'job 1 at now' >&2
AT
for my $provider (qw(alpha beta)) {
    put(".servitor/providers/$provider",<<'SH',1);
#!/bin/sh
set -eu
cat >/dev/null
"$SERVITOR_CLI" executor context > "$FIXTURE/context"
echo "$SERVITOR_RUN_ID $(basename "$SERVITOR_WORKER")" >> "$FIXTURE/calls"
echo '{"credits":1}' > "$SERVITOR_USAGE_FILE"
if [ -f "$FIXTURE/fail" ] && [ "$(basename "$SERVITOR_WORKER")" = alpha ]; then exit 2; fi
echo '{"outcome":"ok","refs":{}}' > "$SERVITOR_RESULT_FILE"
SH
    put(".servitor/workflows/$provider.json",encode_json({
        version=>1,id=>"test-$provider",
        definition=>{initial=>'working',states=>[qw(working done)],terminal=>['done'],transitions=>[
            {name=>'finish',from=>'working',to=>'done',requires=>[]}]},
        policy=>{states=>{working=>{provider=>$provider,outcomes=>{ok=>'finish'}}}},
    }));
}
sub start {
    my ($id,$provider,$binding) = @_;
    put('.servitor/workflows.json',encode_json({version=>1,
        entry_points=>{brief=>$provider},workflows=>{alpha=>'.servitor/workflows/alpha.json',beta=>'.servitor/workflows/beta.json'}}));
    put('brief',encode_json({id=>$id,title=>$id,brief=>$id,(defined $binding ? (authorization_id=>$binding) : ())}));
    one(qw(project brief --file brief));
}
sub configure {
    my ($alpha,$beta)=@_;
    put('.servitor/resources.json',encode_json({version=>1,wait_on_refusal=>JSON::PP::true,
        providers=>{alpha=>'one',beta=>'two'},resources=>{one=>{max_attempts=>$alpha},two=>{max_attempts=>$beta}}}));
}
sub calls {
    open my $fh,'<','calls' or return [];
    my @lines=<$fh>;
    chomp @lines;
    return \@lines;
}
configure(0,1);
start('first','alpha');
my $launching=until_state('first','running');
my $launch=$launching->{data}{launch_id};
my $denial=one(qw(resource usage --run),$launch)->{refusals}[0];
one(qw(queue suspend --id),$launching->{data}{queue_id},'--entry',$denial->{entry},'--token',$launch);
my $wait=until_state('first','admission_wait');
is($wait->{data}{admission}{entry},$denial->{entry},'recover lost suspension receipt');
my $id=$wait->{data}{launch_id};
my $item=$wait->{data}{queue_id};
my $entry=$wait->{data}{admission}{entry};
is(one(qw(queue first --id),$item)->{state},'waiting','queue claim released');
ok(!one(qw(queue first --id),$item,'--claim-token',$id),'outgoing token retired');
ok(!one(qw(queue claim --id),$item),'suspended visit unavailable as fresh work');
like($wait->{blocker},qr/one max_attempts/,'status explains wait');
my $node=one(qw(telos graph --node workflow:first));
is($node->{wait}{kind},'admission_wait','canvas shows resource wait');
ok(!$node->{retry},'no failure retry');
is(one('step')->{status},'waiting','stable wait yields');
is(scalar @{one(qw(resource usage))->{refusals}},1,'no repeated refusal');
ok(system($cli,'resource','resume',$entry)!=0,'manual resume cannot bypass controller');
is_deeply(calls(),[],'no spend');
start('second','beta');
my $other=until_state('second','applied');
is_deeply(calls(),["$other->{data}{launch_id} beta"],'independent work runs');
is(one('drain')->{status},'drained','parked launch does not hold drain');
configure(1,1);
one('step');
is(action('first')->{state},'admission_wait','drained controller stays paused');
one('resume');
my $done=until_state('first','applied');
is($done->{data}{run_id},$id,'same launch resumes');
isnt($done->{data}{claim_token},$id,'fresh token after suspension');
is(one(qw(queue first --id),$item)->{state},'completed','queue settled with replacement token');
is_deeply(calls(),["$other->{data}{launch_id} beta","$id alpha"],'resumed exactly once');

configure(2,1);
put('fail','');
local $ENV{SERVITOR_ALPHA_FALLBACK}='beta';
start('third','alpha');
my $fallback=until_state('third','admission_wait');
my $third=$fallback->{data}{launch_id};
like($fallback->{blocker},qr/two max_attempts/,'wait tracks the actual fallback route');
is(one(qw(run sessions),$third)->{exit_status},2,'primary failure retained');
configure(2,2);
my $result=until_state('third','applied');
is($result->{data}{actual_provider},'beta','fallback completed');
is_deeply(calls(),["$other->{data}{launch_id} beta","$id alpha","$third alpha","$third beta"],'primary never repeated');

start('stale','beta');
my $stale=until_state('stale','admission_wait');
my $queue=$stale->{data}{queue_id};
my $candidate=$stale->{data}{admission}{entry};
my $token='interrupted-reclaim';
is(system('sqlite3',"$dir/state/servitor/servitor.sqlite3",
    "UPDATE actions SET state='admission_reclaim',data=json_set(data,'\$.claim_token','$token') WHERE id='$stale->{id}'"),0,
    'simulate persisted claim intent');
one(qw(queue reclaim --id),$queue,'--entry',$candidate,'--token',$token);
is(one('step')->{event},'admission_claim_released','interrupted reclaim releases token before checking capacity');
is(one(qw(queue first --id),$queue)->{state},'waiting','queue safely parked again');
one(qw(workflow transition apply --id stale --expected 0 --operation-id external --name finish));
configure(3,3);
until_state('stale','superseded');
is(one(qw(run show),$stale->{data}{launch_id})->{state},'stopped','stale scheduler checkpoint retired');
is(one(qw(queue first --id),$queue)->{state},'failed','stale queue entry retired');
is(scalar @{calls()},4,'superseded visit never enters provider');

# A measured Run always opts into waiting, even without wait_on_refusal.
unlink 'fail';
put('.servitor/resources.json',encode_json({version=>1,providers=>{alpha=>'shared'},
    resources=>{shared=>{}},reports=>{alpha=>['credits']}}));
put('trial',encode_json({mode=>'measured',operation_id=>'trial',objective=>'Trial',
    allocations=>[{resource=>'shared',unit=>'credits',amount=>1}]}));
my $run=one(qw(authorization create --file trial))->{authorization_id};
start('funded','alpha',$run);
is(one(qw(workflow instance show --id funded))->{authorization_id},$run,'brief binds a measured workflow');
until_state('funded','applied');
open my $ctx,'<','context' or die $!;
is(decode_json(scalar <$ctx>)->{authorization_id},$run,'provider sees measured context');
close $ctx;
start('unfunded','alpha',$run);
my $spent=until_state('unfunded','admission_wait');
like($spent->{blocker},qr/exhausted credits/,'another workflow shares the balance');
is(one('step')->{status},'waiting','readiness respects spent allocation');
my %nodes = map { $_->{key}=>$_ } @{one(qw(telos graph))->{nodes}};
is($nodes{'workflow:unfunded'}{authorization_id},$run,'canvas binds the waiting visit');
is($nodes{'brief:funded'}{authorization_id},$run,'canvas binds the original brief');
ok(!$nodes{'workflow:first'}{authorization_id},'unrelated workflow remains unbound');
sub latest_launch {
    open my $pipe,'-|',$cli,qw(authorization launches --id),$run or die $!;
    my @launches = map { decode_json($_) } <$pipe>;
    close $pipe or die $!;
    return $launches[-1];
}
my $held = latest_launch();
is($held->{wait}{entry},$spent->{data}{admission}{entry},'same live checkpoint');
ok($held->{wait}{controller} && !$held->{attempt_id},'controller wait is not a paid attempt');
is_deeply($held->{wait}{reasons},[{code=>'exhausted',unit=>'credits'}],'typed refusal in the launch trace');
one(qw(authorization pause --id),$run,qw(--expected 1 --operation-id hold));
one(qw(authorization increase --id),$run,qw(--expected 2 --operation-id add --resource shared --unit credits --amount 1));
like(one('step')->{detail},qr/run_paused/,'a top-up cannot wake a paused Run');
is(one('step')->{status},'waiting','no repeated wake on pause');
one(qw(authorization resume --id),$run,qw(--expected 3 --operation-id go));
my $paid=until_state('unfunded','applied');
is($paid->{data}{launch_id},$spent->{data}{launch_id},'replenishment continues the same visit');
is(scalar @{calls()},6,'exactly two paid calls');
ok(!exists latest_launch()->{wait},'resolved refusal no longer shown as current');
is(one(qw(authorization balance --id),$run)->{resources}{shared}{units}{credits}{remaining},0,
    'both workflow attempts settled once');
done_testing;
