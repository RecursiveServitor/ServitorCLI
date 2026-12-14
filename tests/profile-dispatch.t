#!/usr/bin/env perl
use strict;
use warnings;
use Cwd qw(abs_path);
use File::Path qw(make_path);
use File::Temp qw(tempdir);
use FindBin;
use lib "$FindBin::Bin/../lib";
use WorkflowCheck ();
use JSON::PP;
use Test::More;
use Time::HiRes qw(sleep);

my $cli = abs_path("$FindBin::Bin/../bin/servitor");
my $dir = tempdir(CLEANUP=>1);
END { chdir '/' }
chdir $dir or die $!;
delete @ENV{grep { /^SERVITOR_/ } keys %ENV};
local $ENV{XDG_STATE_HOME}="$dir/state";
local $ENV{FIXTURE}=$dir;
local $ENV{PATH}="$dir:$ENV{PATH}";
local $ENV{ALPHA_CREDENTIAL}='fixture-secret';
local $ENV{SERVITOR_ALPHA_FALLBACK}='unexpected';
make_path('.servitor/providers');

sub put {
    my ($path,$body,$executable) = @_;
    open my $fh,'>:raw',$path or die $!;
    print {$fh} ref($body) ? encode_json($body) : $body;
    close $fh or die $!;
    chmod 0700,$path or die $! if $executable;
}
sub read_rows {
    my ($path) = @_;
    open my $fh,'<:raw',$path or die "$path: $!";
    return map { decode_json($_) } <$fh>;
}
sub rows {
    open my $fh,'-|',$cli,@_ or die $!;
    my @out = map { decode_json($_) } <$fh>;
    close $fh or die "@_ failed\n";
    return @out;
}
sub one { return (rows(@_))[0] }
sub reach {
    my ($id,$wanted) = @_;
    my $a;
    for (1..45) {
        $a = one(qw(action list --instance),$id);
        return $a->{data} if $a && $a->{state} eq $wanted;
        one('step');
        sleep .03;
    }
    die "Never reached $wanted for $id: ".encode_json($a);
}
put('at',<<'AT',1);
#!/bin/sh
sh || :
echo 'job 1 at now' >&2
AT
put('.servitor/providers/unexpected',"#!/bin/sh\ntouch '$dir/unexpected'\nexit 1\n",1);
put('.servitor/providers/alpha',<<'PROVIDER',1);
#!/usr/bin/env perl
use strict;
use warnings;
use JSON::PP;
my $root = $ENV{FIXTURE};
my $input = do { local $/; <STDIN> };
unless ($ENV{SERVITOR_EXECUTOR_REQUEST}) {
    open my $out,'>',"$root/manual" or die $!;
    print {$out} encode_json({handle=>$ENV{SERVITOR_RESUME_HANDLE},route=>$ENV{SERVITOR_EXECUTOR_ROUTE}}),"\n";
    exit;
}
open my $ctx,'-|',$ENV{SERVITOR_CLI},qw(executor context) or die $!;
my $request = decode_json(<$ctx>);
close $ctx or die $!;
open my $out,'>>',"$root/calls" or die $!;
print {$out} encode_json({id=>$ENV{SERVITOR_RUN_ID},route=>decode_json($ENV{SERVITOR_EXECUTOR_ROUTE}),
    context=>$request->{executor_route},recovery=>$ENV{SERVITOR_RECOVERY},resume=>$ENV{SERVITOR_RESUME_HANDLE}}),"\n";
close $out or die $!;
system($ENV{SERVITOR_RECORDER},'session_handle',$ENV{SERVITOR_ATTEMPT_ID},'private-handle') == 0 or die;
if ($ENV{SERVITOR_USAGE_FILE}) {
    open my $f,'>',$ENV{SERVITOR_USAGE_FILE} or die $!;
    print {$f} '{"credits":1}';
}
exit 2 if -f "$root/fail" && !$ENV{SERVITOR_RECOVERY};
open my $result,'>',$ENV{SERVITOR_RESULT_FILE} or die $!;
print {$result} $ENV{SERVITOR_RECOVERY}
    ? '{"outcome":"unknown","refs":{"report":"No evidence"}}'
    : '{"outcome":"ok","refs":{}}';
PROVIDER
put('codex',<<'MOCK',1);
#!/usr/bin/env perl
use strict;
use warnings;
use JSON::PP;
my $input = do { local $/; <STDIN> };
open my $args,'>',"$ENV{FIXTURE}/codex-args" or die $!;
print {$args} encode_json(\@ARGV),"\n";
my ($path) = map { $ARGV[$_+1] } grep { $ARGV[$_] eq '--output-last-message' } 0..$#ARGV;
open my $result,'>',$path or die $!;
print {$result} '{"result":{"ok":{"refs":{},"extra_refs":[]}}}';
MOCK
my $primary = {provider=>'alpha',model=>'small',effort=>'low'};
my $second = {provider=>'alpha',model=>'large',effort=>'high'};
my $developer = {profile=>'developer',%$primary};
my $reviewer = {profile=>'reviewer',%$second};
my $config = {version=>1,executors=>{
    developer=>{providers=>[$primary]},reviewer=>{providers=>[$second]},
    preset=>{providers=>[{provider=>'codex',model=>'model-1',effort=>'medium'}]}}};
sub profiles { put('.servitor/executors.json',$config) }
profiles();
put('.servitor/workflows.json',{version=>1,entry_points=>{brief=>'trial'},
    recovery=>{executor_profile=>'reviewer'},workflows=>{trial=>'trial.json'}});
put('shadow',{operation_id=>'observe',objective=>'Trace dispatch'});
my $shadow = one(qw(authorization create --file shadow))->{authorization_id};
sub start {
    my ($id,$profile,$read_only) = @_;
    put('trial.json',{version=>1,id=>'example',
        definition=>{initial=>'working',states=>[qw(working done)],terminal=>['done'],transitions=>[
            {name=>'finish',from=>'working',to=>'done',requires=>[]}]},
        policy=>{states=>{working=>{executor_profile=>$profile,outcomes=>{ok=>'finish'},
            ($read_only ? (recovery=>{read_only=>JSON::PP::true}) : ())}}}});
    put('brief',{id=>$id,title=>$id,brief=>$id,shadow_authorization_id=>$shadow});
    one(qw(project brief --file brief));
}
start('first','developer',1);
my $prepared = reach('first','prepared');
is_deeply($prepared->{executor_route},$developer,'prepared action pins profile settings');
$config->{executors}{developer}{providers}=[$second];
profiles();
my $first = reach('first','applied');
is_deeply($first->{executor_route},$developer,'new controller processes retain original route');
my ($call) = read_rows('calls');
is_deeply($call->{route},$developer,'adapter received pinned settings');
is_deeply($call->{context},$developer,'executor context agrees');
my $launch = $first->{run_id};
is_deeply(one(qw(run show),$launch)->{executor_route},$developer,'run shows route');
my $session = one(qw(run sessions),$launch);
is_deeply($session->{executor_route},$developer,'session shows route');
is($session->{session_handle},'private-handle','fixture supplied a handle');
is_deeply(one(qw(authorization launches --id),$shadow)->{executor_route},$developer,'Run attribution shows route');
my $trace = one(qw(executor trace first));
is_deeply($trace->{executor_routes}[0]{executor_route},$developer,'trace exposes launch settings');
unlike(encode_json($trace),qr/fixture-secret|private-handle/,'trace excludes credentials and session handles');

# A shared administrative pause excludes the first configured route.
put('.servitor/resources.json',{version=>1,providers=>{unexpected=>'held'},resources=>{held=>{paused=>JSON::PP::true}}});
$config->{executors}{reviewer}{providers}=[{provider=>'unexpected'},$second];
profiles();
start('second','reviewer',1);
reach('second','applied');
my @calls = read_rows('calls');
is_deeply($calls[1]{route},$reviewer,'second profile configures the same executable independently');
ok(!-e 'unexpected','dispatch skips a paused primary');
$config->{executors}{reviewer}{providers}=[$second];
profiles();
unlink '.servitor/resources.json' or die $!;
{
    local $ENV{SERVITOR_EXECUTOR_ROUTE}=encode_json($developer);
    one(qw(schedule --json --resume-attempt),$session->{attempt_id},qw(--prompt next --generation 1 --countdown 0));
    my ($manual) = read_rows('manual');
    is($manual->{handle},'','manual launch cannot reuse a profiled handle by provider name alone');
    ok(!defined $manual->{route},'unrelated launch ignores ambient profile');
}
# Drive the scheduler directly to test its independent session guard and
# the launch digest, even if a caller supplies a mismatched source attempt.
sub replay {
    my ($launch,$route) = @_;
    make_path($launch);
    local $ENV{SERVITOR_CLI}=$cli;
    local $ENV{SERVITOR_EXECUTOR_REQUEST}="$dir/$launch/request.json";
    put($ENV{SERVITOR_EXECUTOR_REQUEST},{launch_id=>$launch,executor_route=>$route});
    return WorkflowCheck::command('', $cli,qw(schedule --json --result-json --launch-key),$launch,
        qw(--provider alpha --generation 1 --countdown 0 --prompt test --resume-attempt),$session->{attempt_id});
}
my $key = '38cc4253-7732-46ac-a44f-20eccc0e30cd';
my ($status,undef,$errors) = replay($key,$developer);
is($status,0,'compatible session requested') or diag $errors;
is((read_rows('calls'))[-1]{resume},'private-handle','identical settings allow continuation');
my @before = read_rows('calls');
is((replay($key,$developer))[0],0,'same launch and route replay');
my $changed={%$developer,effort=>'high'};
like((replay($key,$changed))[2],qr/Launch key already used/,'same launch cannot change settings');
my @after = read_rows('calls');
is(scalar @after,scalar @before,'neither replay ran the adapter again');
is((replay('6087992e-40df-41ec-ac6a-d4e26b46911e',$changed))[0],0,'new launch with changed effort');
is((read_rows('calls'))[-1]{resume},'','same executable with incompatible settings gets no handle');
like((replay($key,{%$developer,api_key=>'fixture-secret'}))[2],qr/Unknown field/,'only allowlisted settings reach the scheduler');
like((replay($key,{%$developer,provider=>'different'}))[2],qr/route provider mismatch/,'provider must match the pinned route');
start('bundled','preset',1);
reach('bundled','applied');
my ($argv) = read_rows('codex-args');
like(join(' ',@$argv),qr/--model model-1\b/,'Codex adapter forwards model');
like(join(' ',@$argv),qr/--config model_reasoning_effort="medium"/,'Codex adapter forwards effort');

$config->{executors}{developer}{providers}=[$primary];
profiles();
put('fail','');
start('retry','developer',1);
my $failed = reach('retry','failed');
ok(!-e 'unexpected','legacy fallback cannot bypass the profile');
$config->{executors}{developer}{providers}=[$second];
profiles();
unlink 'fail' or die $!;
my $action = one(qw(action list --instance retry));
one(qw(workflow retry --id),$action->{id},'--expected',$action->{sequence},
    '--attempt',$failed->{launch_id},'--operation-id','61b36170-99bf-40cc-bd68-7b35c77b8c16');
my $again = reach('retry','applied');
is_deeply($again->{previous_attempts}[0]{executor_route},$developer,'prior settings survive retry');
is_deeply((read_rows('calls'))[-1]{route},$developer,'new launch of the same visit keeps settings');

put('fail','');
$config->{executors}{developer}{providers}=[$primary];
profiles();
start('broken','developer',0);
my $queued=reach('broken','recovery_queued');
is_deeply($queued->{recovery}{executor_route},$reviewer,'investigation pins its own profile');
$config->{executors}{reviewer}{providers}=[$primary];
profiles();
my $blocked=reach('broken','recovery_blocked');
my $investigator=(read_rows('calls'))[-1];
ok($investigator->{recovery},'investigator ran in recovery mode');
is_deeply($investigator->{route},$reviewer,'queued investigation survives profile edits');
is_deeply($investigator->{context},$reviewer,'recovery context agrees');
is_deeply(one(qw(executor trace broken))->{executor_routes}[1]{executor_route},$reviewer,
    'trace includes independent recovery settings');
unlink 'fail' or die $!;

my $pools = {version=>1,wait_on_refusal=>JSON::PP::true,
    providers=>{alpha=>'shared'},resources=>{shared=>{max_attempts=>0}}};
put('.servitor/resources.json',$pools);
start('waiting','developer',1);
my $waiting = reach('waiting','admission_wait');
$config->{executors}{developer}{providers}=[$second];
profiles();
$pools->{resources}{shared}{max_attempts}=1;
put('.servitor/resources.json',$pools);
my $done = reach('waiting','applied');
is($done->{run_id},$waiting->{launch_id},'suspension keeps the launch');
is_deeply((read_rows('calls'))[-1]{route},$developer,'admission resume restores the route');
ok(!-e 'unexpected','no dispatch escaped the configured profiles');
done_testing();
