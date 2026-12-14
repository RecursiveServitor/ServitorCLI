#!/usr/bin/env perl
use strict;
use warnings;
use FindBin;
use File::Temp qw(tempdir);
use Test::More;
use JSON::PP;
use POSIX qw(_exit);

my $cli = "$FindBin::Bin/../bin/servitor";
my $dir = tempdir(CLEANUP=>1);
END { chdir '/' }
local $ENV{XDG_STATE_HOME} = "$dir/state";
delete @ENV{qw(SERVITOR_CONTROL_PROJECT SERVITOR_PROVIDER_PROJECT SERVITOR_PROVIDER_WORKSPACE)};
sub git { system('git',@_) == 0 or die "git @_" }
sub rows {
    open my $fh,'-|',$cli,@_ or die $!;
    my @out = map { decode_json($_) } <$fh>;
    close $fh or die "servitor @_";
    return @out;
}
sub one { my ($r) = rows(@_); return $r }
sub auth { one('authorization',@_) }
sub write_file {
    my ($path,$data) = @_;
    open my $fh,'>:raw',$path or die $!;
    print {$fh} $data;
    close $fh or die $!;
    return $path;
}
sub request { ('create','--file',write_file("$dir/input",encode_json($_[0]))) }
sub reject { return error_for('authorization',@_) }
sub error_for {
    my $pid = fork // die $!;
    if (!$pid) {
        open STDERR,'>',"$dir/error" or die $!;
        open STDOUT,'>','/dev/null' or die $!;
        exec $cli,@_ or _exit(127);
    }
    waitpid($pid,0);
    my $status = $?;
    open my $err,'<',"$dir/error" or die $!;
    local $/;
    return $status ? <$err> : '';
}
sub change {
    my ($action,$id,$revision,$key) = @_;
    return ($action,'--id',$id,'--expected',$revision,'--operation-id',$key);
}
git('init','-q',"$dir/main");
chdir "$dir/main" or die $!;
git(qw(-c user.name=Trial -c user.email=trial@example.org commit -qm base --allow-empty));
git('worktree','add','-q','--detach',"$dir/tree");
git('clone','-q','.',"$dir/clone");
is_deeply([rows(qw(authorization list))],[],'empty ledger');
ok(!-e "$dir/state/servitor/runs.sqlite3",'inspection did not initialize scheduler');
my $brief = {operation_id=>'brief',objective=>"Operator's \x{e6}\n".('x' x 140000)};
my $a = auth(request($brief));
is($a->{source}{objective},$brief->{objective},'long UTF-8 objective preserved');
is($a->{revision},1,'creation revision');
ok(!$a->{spending_enabled},'no authority to spend');
is($a->{provider_root},"$dir/main",'provider root pinned');
open my $monitor,'-|',$cli,'monitor' or die $!;
like(scalar <$monitor>,qr/No recorded runs/,'monitor works before any launch');
ok(close($monitor),'monitor exited cleanly');
like(error_for('stop','--run-id',$a->{authorization_id}),qr/No recorded runs/,'stop before first launch');
like(error_for('run','show',$a->{authorization_id}),qr/Unknown run/,'no synthetic scheduled launch');
like(reject(request({%$brief,max_parallel=>1})),qr/Unknown creation field/,'capacity belongs elsewhere');
like(reject(request({operation_id=>'blank'})),qr/objective/,'source required');
like(reject(request({operation_id=>'empty',objective=>'  '})),qr/objective/,'blank brief rejected');
my $file = write_file("$dir/spec",'First');
my $spec = one(qw(telos spec publish --title Original --body-file),$file);
my $ref = "telos:spec:$spec->{id}:1";
my $first = {operation_id=>'trial-1',spec=>$ref};
my $second = {operation_id=>'trial-2',spec=>$ref};
my $b = auth(request($first));
my $c = auth(request($second));
my $id = $b->{authorization_id};
isnt($id,$c->{authorization_id},'same Spec supports independent Runs');
like(reject(request({%$first,objective=>'changed'})),qr/operation_conflict/,'changed replay rejected');
like(reject(request({operation_id=>'future',spec=>"telos:spec:$spec->{id}:2"})),qr/unavailable/,'unknown revision rejected');
write_file($file,'Revised');
one(qw(telos spec publish --id),$spec->{id},qw(--expected 1 --body-file),$file);
my @pause = change('pause',$id,1,'hold');
my $held = auth(@pause);
is($held->{state},'paused','paused');
is($held->{source}{spec},$ref,'Spec revision pinned');
is(auth('show','--id',$c->{authorization_id})->{state},'active','other Run unaffected');
like(reject(change('close',$id,1,'stale')),qr/revision_conflict/,'stale write refused');
like(reject(change('pause',$id,2,'repeat')),qr/revision_conflict/,'invalid transition refused');
like(reject(change('resume',$id,2,'hold')),qr/operation_conflict/,'key bound to exact action');
is(auth(change('resume',$id,2,'again'))->{revision},3,'resume once');
is(auth(change('close',$id,3,'end'))->{state},'closed','retire');
like(reject(change('resume',$id,4,'late')),qr/revision_conflict/,'cannot reopen');
is_deeply(auth(@pause),$held,'old operation returns original receipt');
is_deeply(auth(request($first)),$b,'creation replay survives later operations');
my @history = rows(qw(authorization history --id),$id);
is_deeply([map { $_->{state} } @history],[qw(active paused active closed)],'no duplicate events');
chdir "$dir/tree" or die $!;
is_deeply(auth(request($first)),$b,'linked checkout preserves initial root on replay');
is(auth('show','--id',$id)->{state},'closed','same Git project');
is(scalar rows(qw(authorization list)),3,'one current receipt per Run');
chdir "$dir/clone" or die $!;
is_deeply([rows(qw(authorization list))],[],'unrelated clone isolated');
like(reject('show','--id',$id),qr/Unknown authorization/,'UUID alone gives no cross-project access');
like(reject(request($first)),qr/unavailable/,'Spec scoped to original project');
isnt(auth(request({operation_id=>'trial-1',objective=>'another project'}))->{authorization_id},$id,
    'operation names scoped by project');

# Race real CLI processes against one new operation and one expected revision.
my @create = request({operation_id=>'race',objective=>'race'});
sub race {
    my @pids;
    for my $i (0,1) {
        my $pid = fork // die $!;
        if (!$pid) {
            open STDOUT,'>',"$dir/result$i" or die $!;
            open STDERR,'>',"$dir/log$i" or die $!;
            exec $cli,'authorization',@{$_[$i]} or _exit(127);
        }
        push @pids,$pid;
    }
    my @success;
    for my $i (0,1) {
        waitpid($pids[$i],0);
        next if $?;
        open my $fh,'<',"$dir/result$i" or die $!;
        push @success,decode_json(scalar <$fh>);
    }
    return @success;
}
my @same = race(\@create,\@create);
is(scalar @same,2,'both creates return');
is_deeply($same[0],$same[1],'one durable identity');
my $race_id = $same[0]{authorization_id};
my @won = race([change('pause',$race_id,1,'p')],[change('close',$race_id,1,'c')]);
is(scalar @won,1,'only one writer advances revision');
is(scalar rows(qw(authorization history --id),$race_id),2,'single mutation');

my $grant={resource=>'personal',unit=>'credits',amount=>10};
my $trial={operation_id=>'fund',objective=>'Trial',allocations=>[$grant,
    {resource=>'personal',unit=>'tokens',amount=>100},{resource=>'other',unit=>'credits',amount=>50}]};
my $funded=auth(request($trial));
my $run=$funded->{authorization_id};
is_deeply(auth(request($trial)),$funded,'initial grants replay');
like(reject(request({%$trial,allocations=>[{%$grant,amount=>11}]})),qr/operation_conflict/,'creation pins the amount');
for my $invalid ([],[$grant,$grant],map { [{%$grant,%$_}] }
    ({amount=>0},{amount=>-1},{amount=>'2'},{unit=>'bad unit'},{resource=>'A'},{max_parallel=>1})) {
    ok(reject(request({%$trial,operation_id=>'bad',allocations=>$invalid})),'invalid allocation rejected');
}
sub increase {
    my ($id,$rev,$op,$amount)=@_;
    return (change('increase',$id,$rev,$op),qw(--resource personal --unit credits --amount),$amount);
}
my @edits=race([increase($run,1,'edit-a',2)],[increase($run,1,'edit-b',2)]);
is(scalar @edits,1,'one grant wins a revision');
auth(change('pause',$run,2,'pause-fund'));
my @topup=increase($run,3,'topup',3);
my @dup=race(\@topup,\@topup);
is(scalar @dup,2,'both retries acknowledged');
is_deeply($dup[0],$dup[1],'one topup receipt');
is($dup[0]{state},'paused','increasing a paused Run preserves pause');
like(reject(increase($run,3,'topup',4)),qr/operation_conflict/,'changed delta conflicts');
auth(change('close',$run,4,'retire-fund'));
like(reject(increase($run,5,'forbidden',1)),qr/revision_conflict/,'closed Run cannot be funded');
is_deeply(auth(@topup),$dup[0],'replay after closure returns original grant');
my $balance=auth('balance','--id',$run);
is($balance->{resources}{personal}{units}{credits}{remaining},15,'one grant per operation across restarts');
is($balance->{resources}{personal}{units}{tokens}{remaining},100,'another counter unchanged');
is($balance->{resources}{other}{units}{credits}{remaining},50,'same unit on a different resource unchanged');
ok(!$balance->{spending_enabled},'shadow mode');

# A pre-allocation ledger stays readable. Concurrent first edits upgrade once.
{
    local $ENV{XDG_STATE_HOME}="$dir/upgrade";
    my $old=auth(request({operation_id=>'old',objective=>'Historical'}));
    my $key=$old->{authorization_id};
    my $db="$dir/upgrade/servitor/runs.sqlite3";
    system('sqlite3',$db,'ALTER TABLE authorization_events DROP COLUMN allocations')==0 or die;
    is_deeply(auth('show','--id',$key),$old,'legacy receipt still readable');
    is_deeply(auth('balance','--id',$key)->{resources},{},'no retrospective grants');
    my @first=race([increase($key,1,'first',8)],[increase($key,1,'first',8)]);
    is(scalar @first,2,'first writers can replay through upgrade');
    is(auth('balance','--id',$key)->{resources}{personal}{units}{credits}{allocated},8,'upgrade preserves one increase');
    is_deeply(auth(request({operation_id=>'old',objective=>'Historical'})),$old,'old request replays after migration');
}

# Both database initialization orders must work, including with an old launch.
local $ENV{PATH} = "$dir:$ENV{PATH}";
delete @ENV{qw(SERVITOR_GENERATION SERVITOR_COUNTDOWN SERVITOR_WORKER SERVITOR_DEMO_FALLBACK)};
mkdir '.servitor' or die $!;
mkdir '.servitor/providers' or die $!;
write_file("$dir/at","#!/bin/sh\nexec /bin/sh\n");
write_file('.servitor/providers/demo',q{#!/bin/sh
echo "$SERVITOR_RUN_ID" > launch
});
chmod 0700,"$dir/at",'.servitor/providers/demo';
for my $order (qw(authorization-first scheduler-first)) {
    local $ENV{XDG_STATE_HOME} = $order eq 'scheduler-first' ? "$dir/legacy" : "$dir/state";
    system($cli,qw(schedule --generation 1 --countdown 0 --provider demo --prompt sample)) == 0
        or die "schedule failed";
    open my $fh,'<','launch' or die $!;
    chomp(my $launch = <$fh>);
    my $before = one('run','show',$launch);
    is($before->{state},'finished',"$order launch");
    my $event = auth(request({objective=>'New',operation_id=>$order}));
    my $key = $event->{authorization_id};
    system($cli,qw(schedule --generation 1 --countdown 0 --provider demo --prompt shadow --shadow-authorization-id),$key)==0 or die;
    is(scalar @{auth('balance','--id',$key)->{unmetered_attempts}},1,'only attributed unmapped attempts visible');
    is(auth(change('pause',$key,1,'hold-legacy'))->{state},'paused','pause');
    is(auth(change('close',$key,2,'close-legacy'))->{state},'closed','close from paused');
    is_deeply(one('run','show',$launch),$before,'scheduler history untouched');
    like(error_for('run','show',$key),qr/Unknown run/,'operator ID is not a launch');
    like(reject('show','--id',$launch),qr/Unknown authorization/,'launch ID is not an authorization');
}
my $default_file='.servitor/run-defaults.json';
write_file('.servitor/resources.json',encode_json({version=>1,providers=>{demo=>'plan'},resources=>{plan=>{}}}));
my $request={objective=>'Scoped',mode=>'measured',operation_id=>'defaults-test'};
my $subscription={access=>'subscription'};
my $before_invalid=scalar rows(qw(authorization list));
for my $invalid (
    {version=>2,grants=>{}},{version=>'1',grants=>{}},{version=>1,grants=>{},other=>{}},
    map { +{version=>1,grants=>$_} } (
        [],{plan=>undef},{plan=>{}},{plan=>{access=>'metered'}},{plan=>{access=>'all'}},
        {plan=>{%$subscription,limit=>{credits=>1}}},{unmapped=>$subscription},
        map { +{plan=>{%$subscription,limits=>{credits=>$_}}} } (0,-1,'1',JSON::PP::true,1.5)
    )
) {
    write_file($default_file,encode_json($invalid));
    ok(reject(request($request)),'invalid defaults cannot issue a Run');
}
write_file($default_file,encode_json({version=>1,grants=>{plan=>$subscription}}));
for my $override (undef,[],{plan=>{access=>'metered',limits=>{}}},{plan=>{access=>'subscription',providers=>['demo']}}) {
    ok(reject(request({%$request,run_overrides=>$override})),'invalid override cannot issue a Run');
}
like(reject(request({%$request,mode=>'shadow',run_overrides=>{}})),qr/measured/,'shadow rejects grants');
like(reject(request({%$request,allocations=>[$grant],run_overrides=>{}})),qr/without allocations/,'explicit funding is exclusive');
is(scalar rows(qw(authorization list)),$before_invalid,'no side effects from rejected grants');
my @submit=request($request);
my @receipts=race(\@submit,\@submit);
is(scalar @receipts,2,'concurrent default resolution returns twice');
is_deeply($receipts[0],$receipts[1],'one immutable grant');
is($receipts[0]{source}{grants}{plan}{access},'subscription','allowed subscription persisted');
like(reject(request({%$request,run_overrides=>{plan=>$subscription}})),qr/operation_conflict/,
    'same effective grant with a different origin changes replay intent');
ok(!exists auth(request({objective=>'Observe',operation_id=>'observe-defaults'}))->{source}{grants},
    'shadow creation ignores defaults');
unlink $default_file or die $!;
done_testing;
