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
    return wantarray ? @out : $out[0];
}
sub action { return scalar one(qw(action list --instance),$_[0]) }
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
my %mapping = (alpha=>'one',alias=>'one',beta=>'two',gamma=>'three',aux=>'four',investigator=>'five');
for my $provider (keys %mapping) {
    put(".servitor/providers/$provider",<<'PROVIDER',1);
#!/usr/bin/env perl
use strict;
use warnings;
use JSON::PP;
use Digest::SHA qw(sha256_hex);
my $root = $ENV{FIXTURE};
my ($provider) = $ENV{SERVITOR_WORKER} =~ m{([^/]+)$};
my $input = do { local $/; <STDIN> };
open my $ctx,'-|',$ENV{SERVITOR_CLI},qw(executor context) or die $!;
my $request = decode_json(<$ctx>);
my ($visit) = map { decode_json($_) } grep { /^\{.*"workflow_catalog":/ } split /\n/,$input;
close $ctx or die $!;
open my $out,'>>',"$root/calls" or die $!;
print {$out} encode_json({id=>$ENV{SERVITOR_RUN_ID},provider=>$provider,input=>sha256_hex($input),
    prompt_run=>$visit->{workflow_catalog}{run},context_run=>$request->{workflow_catalog}{run},
    route=>decode_json($ENV{SERVITOR_EXECUTOR_ROUTE}),context=>$request->{executor_route},
    recovery=>$ENV{SERVITOR_RECOVERY},resume=>$ENV{SERVITOR_RESUME_HANDLE}}),"\n";
close $out or die $!;
system($ENV{SERVITOR_RECORDER},'session_handle',$ENV{SERVITOR_ATTEMPT_ID},"session-$provider")==0 or die;
open my $usage,'>',$ENV{SERVITOR_USAGE_FILE} or die $!;
print {$usage} '{"credits":1}';
close $usage or die $!;
if (-e "$root/refuse-$provider" || -e "$root/ambiguous-$provider") {
    open my $q,'>',$ENV{SERVITOR_QUOTA_FILE} or die $!;
    print {$q} encode_json({version=>1,outcome=>'quota_exhausted',
        (-e "$root/refuse-$provider" ? (not_started=>JSON::PP::true) : ())});
    close $q or die $!;
    exit 75;
}
open my $result,'>',$ENV{SERVITOR_RESULT_FILE} or die $!;
print {$result} $ENV{SERVITOR_RECOVERY}
    ? '{"outcome":"unknown","refs":{"report":"No evidence"}}'
    : '{"outcome":"ok","refs":{}}';
PROVIDER
}
sub calls {
    open my $fh,'<','calls' or return ();
    return map { decode_json($_) } <$fh>;
}
sub providers { return [map { $_->{provider} } calls()] }
sub observe {
    my ($provider,$state,%extra)=@_;
    put('sample',encode_json({version=>1,state=>$state,observed_at=>time,%extra}));
    my $pid=fork() // die $!;
    unless ($pid) {
        open STDIN,'<','sample' or die $!;
        open STDOUT,'>','observation' or die $!;
        exec $cli,qw(resource observe),$provider or die $!;
    }
    waitpid($pid,0);
    die "observe $provider" if $?;
}
sub resources {
    my ($limit)=@_;
    put('.servitor/resources.json',encode_json({version=>1,providers=>\%mapping,
        reports=>{map { $_=>['credits'] } keys %mapping},
        resources=>{one=>{},two=>{},three=>{max_attempts=>$limit},four=>{},five=>{}}}));
}
sub grants {
    put('.servitor/run-defaults.json',encode_json({version=>1,
        grants=>{map { $_=>{access=>'subscription'} } @_}}));
}
my @routes = map { +{provider=>$_,model=>"model-$_",effort=>'low'} } qw(alpha alias beta gamma);
sub profiles {
    put('.servitor/executors.json',encode_json({version=>1,executors=>{
        developer=>{providers=>[@_]},other=>{providers=>[{provider=>'aux'}]},
        reviewer=>{providers=>[{provider=>'alias'},{provider=>'investigator'}]}}}));
}
put('.servitor/workflows.json',encode_json({version=>1,entry_points=>{brief=>'trial'},
    recovery=>{executor_profile=>'reviewer'},workflows=>{trial=>'trial.json'}}));
sub start {
    my ($id,$profile,$read_only,$catalog)=@_;
    put('trial.json',encode_json({version=>1,id=>'example',
        definition=>{initial=>'working',states=>[qw(working done)],terminal=>['done'],transitions=>[
            {name=>'finish',from=>'working',to=>'done',requires=>[]}]},
        policy=>{states=>{working=>{executor_profile=>$profile,outcomes=>{ok=>'finish'},
            ($catalog ? (workflow_catalog=>JSON::PP::true) : ()),
            ($read_only ? (recovery=>{read_only=>JSON::PP::true}) : ())}}}}));
    put('brief',encode_json({id=>$id,title=>$id,brief=>$id}));
    one(qw(project brief --file brief));
    return one(qw(workflow instance show --id),$id)->{authorization_id};
}
resources(10);
grants(qw(one two three four five));
profiles(@routes);
start('preflight','developer');
until_state('preflight','prepared');
observe('alpha','exhausted');
until_state('preflight','applied');
is_deeply(providers(),['beta'],'live quota excludes both aliases after preparation');
observe('alpha','available');
put('refuse-alpha','');
put('refuse-beta','');
my $auth=start('multi','developer');
ok($auth,'project subscription grants bound');
until_state('multi','prepared');
resources(0);
my $launching=until_state('multi','running');
my $launch=$launching->{data}{launch_id};
sub usage { one(qw(resource usage --run),$launch) }
my $denial=usage()->{refusals}[0];
is_deeply(providers(),[qw(beta alpha beta)],'multi-step fallback stops before a newly refused alternative');
is_deeply([map { [$_->{provider},$_->{code}] } @{$denial->{reasons}}],
    [[alpha=>'quota_exhausted'],[alias=>'quota_exhausted'],[beta=>'quota_exhausted'],[gamma=>'max_attempts']],
    'mixed refusal retains every route and cause');
one(qw(queue suspend --id),$launching->{data}{queue_id},'--entry',$denial->{entry},'--token',$launch);
my $wait=until_state('multi','admission_wait');
is($wait->{data}{admission}{entry},$denial->{entry},'controller recovers lost suspension acknowledgement');
is(one(qw(queue first --id),$wait->{data}{queue_id})->{state},'waiting','claim released');
sub journal { return [one(qw(executor events),@_)] }
sub active { return [one(qw(executor availability))] }
is_deeply(journal(),[],'one exhausted subscription and a busy route do not create an outage');
observe('gamma','exhausted');
my $opened=journal()->[0];
is($opened->{event},'exhausted','one outage starts when the last route exhausts');
is($opened->{executor},'developer','pinned executor identity');
is($opened->{project},$dir,'provider project identity');
is_deeply($opened->{affected},[{launch_id=>$launch,instance=>'multi',authorization_id=>$auth}],'affected work and Run');
is_deeply($opened->{resources},[qw(one three two)],'shared quota appears once');
ok($opened->{recheck_at}>time,'earliest expiry guides recheck');
is_deeply(active(),[$opened],'active projection survives a new reader');
one(qw(executor recheck));
is_deeply(journal('--after',$opened->{sequence}),[],'recheck does not redeliver');
resources(10);
profiles({provider=>'aux'});
one('step');
is(action('multi')->{state},'admission_wait','all quotas exhausted across restart');
is(one('step')->{status},'waiting','unchanged wait yields');
is(scalar @{usage()->{entries}},2,'no charge for the blocked route or skipped alias');
start('independent','other');
until_state('independent','applied');
is_deeply(providers(),[qw(beta alpha beta aux)],'unrelated work advances while parked');
one(qw(authorization pause --id),$auth,qw(--expected 1 --operation-id hold));
observe('gamma','available');
one('step');
is_deeply(active(),[],'Run pause alone cannot sustain an outage');
my $next=journal('--after',$opened->{sequence});
is_deeply([map { $_->{event} } @$next],['recovered'],'second consumer resumes at its own cursor');
is_deeply(journal(),[$opened,@$next],'first consumer can replay after recovery');
is(action('multi')->{state},'admission_wait','a refreshed quota cannot bypass a Run pause');
one(qw(authorization resume --id),$auth,qw(--expected 2 --operation-id go));
my $done=until_state('multi','applied');
one('step');
is($done->{data}{launch_id},$launch,'same launch resumes');
is_deeply(providers(),[qw(beta alpha beta aux gamma)],'pinned fallback resumes exactly once');
my @calls=grep { $_->{id} eq $launch } calls();
my @expected=map { +{profile=>'developer',%$_} } @routes[0,2,3];
is_deeply([map { $_->{route} } @calls],\@expected,'adapter sees each actual route');
is_deeply([map { $_->{context} } @calls],\@expected,'context matches the adapter');
is_deeply([map { $_->{input} } @calls],[($calls[0]{input}) x 3],'same resolved input across fallback and suspension');
ok(!(grep { $_->{resume} } @calls),'no session handle crosses providers');
is_deeply([map { [$_->{provider},$_->{metrics}{credits},$_->{authorization_revision}] } @{usage()->{entries}}],
    [[alpha=>1,1],[beta=>1,1],[gamma=>1,3]],'each attempt settles once at the admitted revision');
is_deeply(one(qw(run show),$launch)->{executor_route},$expected[-1],'run shows final settings');
for my $rows ([one(qw(run sessions),$launch)],[one(qw(authorization launches --id),$auth)],
        one(qw(executor trace multi))->{executor_routes}) {
    is_deeply([map { $_->{executor_route} } @$rows],\@expected,'history preserves each route');
}

unlink 'refuse-alpha','refuse-beta';
profiles(@routes);
observe('beta','available');
grants(qw(one three four five));
start('restricted','developer');
until_state('restricted','applied');
is(providers()->[-1],'gamma','a fresh alternative still requires Run authority');
grants(qw(one two three four five));
observe('alpha','available');
put('ambiguous-alpha','');
start('readonly','developer',1,1);
my $readonly=until_state('readonly','applied');
is_deeply([@{providers()}[-2,-1]],[qw(alpha beta)],'read-only quota failure can switch safely');
my @reads=grep { $_->{id} eq $readonly->{data}{launch_id} } calls();
is_deeply([map { [$_->{prompt_run}{revision},$_->{prompt_run}{resources}{one}{attempts}] } @reads],
    [[1,0],[1,1]],'fallback sees the prior charge even without an authorization revision change');
is_deeply([map { $_->{context_run} } @reads],[map { $_->{prompt_run} } @reads],
    'each fallback context matches the balance in its prompt');
observe('alpha','available');
unlink '.servitor/run-defaults.json' or die $!;
observe('investigator','exhausted');
start('uncertain','developer');
my $investigation=until_state('uncertain','admission_wait');
is($investigation->{data}{admission}{resume_state},'recovery_running','profile investigation parks without a measured Run or project wait setting');
is(providers()->[-1],'alpha','no writable fallback before investigation');
observe('investigator','available');
until_state('uncertain','recovery_blocked');
is_deeply([@{providers()}[-2,-1]],[qw(alpha investigator)],'writable uncertain failure invokes investigation before replay');
ok((calls())[-1]{recovery},'recovery profile also skips exhausted aliases');
# An unbound visit must not silently escape metering after preparation.
profiles(@routes[2,3]);
start('remapped','developer');
until_state('remapped','prepared');
my $calls=scalar @{providers()};
delete $mapping{beta};
resources(10);
chmod 0600,'.servitor/providers/gamma' or die $!;
my $held=until_state('remapped','admission_wait');
is(scalar @{providers()},$calls,'missing mapping and removed executable both prevent entry');
like($held->{blocker},qr/beta unmapped.*gamma three unavailable/,'wait explains both configuration changes');
chmod 0700,'.servitor/providers/gamma' or die $!;
until_state('remapped','applied');
is(providers()->[-1],'gamma','restoring an adapter permits resumption without new work');
$mapping{beta}='two';
resources(10);
observe('beta','exhausted');
observe('gamma','exhausted');
for my $name (qw(left right)) {
    start($name,'developer');
    until_state($name,'admission_wait');
}
one('step');
one(qw(executor recheck));
my $later=journal('--after',$next->[0]{sequence});
is_deeply([map { $_->{event} } grep { $_->{executor} eq 'reviewer' } @$later],
    [qw(exhausted recovered)],'recovery executor has an independent outage');
is_deeply([map { $_->{event} } grep { $_->{executor} eq 'developer' } @$later],
    [qw(exhausted updated)],'two visits and repeated polls share one new outage');
is_deeply([sort map { $_->{instance} } @{active()->[0]{affected}}],[qw(left right)],'active notice includes both visits');
observe('gamma','exhausted',valid_until=>time);
is_deeply(active(),[],'expired evidence clears the active notice without claiming replenishment');
my $expired=journal()->[-1];
is($expired->{event},'cleared','expiry is distinct from confirmed recovery');
is($expired->{cause},'evidence_expired','consumer can distinguish why it cleared');
ok(!exists $expired->{recheck_at},'clear has no future check');
ok(system($cli,qw(executor events --after invalid)) != 0,'invalid cursors are rejected');
until_state('left','applied');
until_state('right','applied');
done_testing;
