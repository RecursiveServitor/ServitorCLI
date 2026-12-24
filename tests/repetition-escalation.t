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
    return $out[0];
}
sub action { return one(qw(action list --instance),$_[0]) }
put('at',<<'AT',1);
#!/bin/sh
sh || :
echo 'job 1 at now' >&2
AT
put('.servitor/providers/first',<<'FIRST',1);
#!/bin/sh
cat >/dev/null
echo first >> calls
echo '{"credits":1,"repetition_warnings":1,"repetition_exhausted":1}' > "$SERVITOR_USAGE_FILE"
exit 1
FIRST
put('.servitor/providers/second',<<'SECOND',1);
#!/bin/sh
cat >/dev/null
echo second >> calls
test "$SERVITOR_READ_ONLY" = 1 || exit 2
echo '{"credits":1}' > "$SERVITOR_USAGE_FILE"
echo '{"outcome":"ok","refs":{"report":"Recovered"}}' > "$SERVITOR_RESULT_FILE"
SECOND
put('.servitor/executors.json',encode_json({version=>1,executors=>{
  planning=>{providers=>[{provider=>'first'}],repetition_profile=>'escalation'},
  escalation=>{providers=>[{provider=>'second'}]}
}}));
put('.servitor/resources.json',encode_json({version=>1,resources=>{test=>{}},providers=>{first=>'test',second=>'test'},reports=>{first=>['credits'],second=>['credits']}}));
put('.servitor/workflows.json',encode_json({version=>1,entry_points=>{brief=>'trial'},workflows=>{trial=>'.servitor/workflows/trial.json'}}));
put('.servitor/workflows/trial.json',encode_json({
    version=>1,id=>'trial',
    definition=>{initial=>'working',states=>[qw(working done)],terminal=>['done'],transitions=>[
        {name=>'finish',from=>'working',to=>'done',requires=>['report']},
    ]},
    policy=>{states=>{working=>{executor_profile=>'planning',outcomes=>{ok=>'finish'},recovery=>{read_only=>JSON::PP::true}}}}
}));
put('grant',encode_json({mode=>'measured',objective=>'exercise',operation_id=>'trial',allocations=>[{resource=>'test',unit=>'credits',amount=>10}]}));
my $auth=one(qw(authorization create --file grant))->{authorization_id};
put('brief',encode_json({id=>'trial',title=>'trial',brief=>'test',authorization_id=>$auth}));
one(qw(project brief --file brief));
my $a;
for(1..60){
    my $step=one('step');
    last if $step->{blocker} || ($step->{state}//'') =~ /^(failed|applied|recovery_blocked|preparation_blocked)$/;
}
$a=action('trial');
is($a->{state},'applied','escalation completed the original visit') or diag explain $a;
is($a->{data}{previous_attempts}[0]{actual_provider},'first','original retained');
is($a->{data}{actual_provider},'second','new provider');
ok(!$a->{data}{executor_route}{git_write},'no write capability');
is($a->{data}{authorization_id},$auth,'same authorization');
open my $calls,'<','calls' or die;is_deeply([<$calls>],["first\n","second\n"],'exactly one escalation');
use lib "$FindBin::Bin/../lib";
use WorkflowRecovery ();
my $d={scheduled=>1,recovery_policy=>{read_only=>1},authorization_id=>'auth',launch_id=>'l',
    attempt_id=>'a',executor_route=>{profile=>'planning'}};
my $attempt={run_id=>'l',attempt_id=>'a',ended_at=>7,exit_status=>1,provider=>'first'};
my $usage={run=>'l',attempt=>'a',authorization_id=>'auth',provider=>'first',state=>'reported',
    units=>['credits'],metrics=>{credits=>1,repetition_warnings=>1,repetition_exhausted=>1}};
is(WorkflowRecovery::repeated_tools($d,'failed',$attempt,$usage),'planning','matching failure');
for my $invalid ({repetition_escalated=>1},{task=>'task'},{delivery_check=>{}},{effect=>{}},{recovery_policy=>{}},{executor_route=>{git_write=>1}}){
    ok(!WorkflowRecovery::repeated_tools({%$d,%$invalid},'failed',$attempt,$usage),'unsafe replay refused');
}
for my $invalid ({state=>'missing'},{metrics=>{repetition_exhausted=>1,repetition_warnings=>1}},{attempt=>'b'},{authorization_id=>'other'},{metrics=>{credits=>1,repetition_warnings=>1}}){
    ok(!WorkflowRecovery::repeated_tools($d,'failed',$attempt,{%$usage,%$invalid}),'incomplete or stale usage refused');
}
ok(!WorkflowRecovery::repeated_tools($d,'stopped',$attempt,$usage),'operator stop does not escalate');
done_testing;
