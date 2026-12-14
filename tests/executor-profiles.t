#!/usr/bin/env perl
use strict;
use warnings;
use Cwd qw(abs_path);
use File::Path qw(make_path);
use File::Temp qw(tempdir);
use FindBin;
use lib "$FindBin::Bin/../lib";
use JSON::PP;
use Test::More;
use ExecutorProfiles ();
use WorkflowCheck ();

my $cli = abs_path("$FindBin::Bin/../bin/servitor");
my $dir = tempdir(CLEANUP=>1);
chdir $dir or die $!;
END { chdir '/' }
delete @ENV{grep { /^SERVITOR_/ } keys %ENV};
local $ENV{XDG_STATE_HOME} = "$dir/state";
make_path('.servitor/providers','nested');
system(qw(git init -q)) == 0 or die;

sub put {
    my ($path,$data) = @_;
    open my $fh,'>:raw',$path or die $!;
    print {$fh} ref($data) ? encode_json($data) : $data;
    close $fh or die $!;
}
sub report {
    my ($expected,@args) = @_;
    my ($status,$output,$err) = WorkflowCheck::command('', $cli,@args);
    is($status,$expected << 8,"@args exit $expected") or diag "$output$err";
    return decode_json($output);
}
sub check { return report($_[0],qw(workflow check trial)) }
sub preview { return report(0,qw(executor resolve developer)) }
sub artifact {
    my ($id,$stage) = @_;
    return {
        version=>1,id=>$id,
        definition=>{initial=>'work',states=>[qw(work done)],terminal=>['done'],transitions=>[
            {name=>'finish',from=>'work',to=>'done',requires=>[]}]},
        policy=>{states=>{work=>{outcomes=>{ok=>'finish'},%$stage}}},
    };
}
my $file = '.servitor/executors.json';
my $registry = {version=>1,entry_points=>{brief=>'trial'},workflows=>{trial=>'trial.json'}};
put('.servitor/workflows.json',$registry);
for my $provider (qw(alpha beta gamma)) {
    my $path = ".servitor/providers/$provider";
    put($path,"#!/bin/sh\ntouch '$dir/invoked'\nexit 1\n");
    chmod 0700,$path or die $!;
}
my $workflow = artifact('example',{executor_profile=>'developer'});
put('trial.json',$workflow);
like(check(1)->{error},qr/Missing .*executors.json/,'missing catalog is explicit');
my $primary = {provider=>'alpha',model=>'family/model-2',effort=>'medium'};
my $secondary = {provider=>'beta',model=>'other',effort=>'high'};
my $last = {provider=>'gamma'};
my $config = {version=>1,executors=>{
    developer=>{providers=>[$primary,$secondary,$last]},
    reviewer=>{providers=>[{provider=>'alpha',model=>'review'}]},
}};
put($file,$config);
is_deeply(preview(),{executor_profile=>'developer',preview=>JSON::PP::true,
    selected=>$primary,excluded=>[]},'unmapped route is visible without inventing a resource');
my $pools = {version=>1,resources=>{shared=>{},spare=>{}},
    providers=>{alpha=>'shared',beta=>'shared',gamma=>'spare'}};
put('.servitor/resources.json',$pools);
my @routes = ({%$primary,resource=>'shared'},{%$secondary,resource=>'shared'},{%$last,resource=>'spare'});
$workflow->{children} = {review=>artifact('child',{executor_profile=>'reviewer'})};
put('trial.json',$workflow);
chdir 'nested' or die $!;
my $checked = check(0);
is_deeply($checked->{stages}[0],{workflow=>'trial',stage=>'work',executor_profile=>'developer',
    routes=>\@routes,validation=>'validated',startup=>'not_exercised'},'all routes in configuration order');
is_deeply($checked->{stages}[1]{routes},[{provider=>'alpha',model=>'review',resource=>'shared'}],
    'child uses separate settings on same provider');
is_deeply(preview()->{selected},$routes[0],'lookup uses project root');
chdir $dir or die $!;
my $bad = report(1,qw(workflow check trial --probe work));
like($bad->{error},qr/no local executor/,'static check cannot imply profile startup');

# Even an unavailable last fallback is a broken reference. Preview instead
# answers the narrower question of which installed route could be selected.
chmod 0600,'.servitor/providers/gamma' or die $!;
like(check(1)->{error},qr/trial\/work.*gamma.*developer.*unavailable/,'check inspects unused alternatives');
is_deeply(preview()->{selected},$routes[0],'first eligible route wins');
chmod 0700,'.servitor/providers/gamma' or die $!;
chmod 0600,'.servitor/providers/alpha' or die $!;
my $missing = preview();
is_deeply($missing->{selected},$routes[1],'provider outage leaves its sibling eligible');
is_deeply($missing->{excluded},[{route=>$routes[0],reasons=>[{code=>'unavailable'}]}],
    'explains the unavailable adapter');
chmod 0700,'.servitor/providers/alpha' or die $!;
$pools->{resources}{shared}{paused}=JSON::PP::true;
put('.servitor/resources.json',$pools);
my $pause = preview();
is_deeply($pause->{selected},$routes[2],'shared resource excludes both providers');
is_deeply($pause->{excluded},[map { {route=>$_,reasons=>[{code=>'paused'}]} } @routes[0,1]],
    'reports both reasons in order');
ok(check(0)->{ok},'an administrative pause does not invalidate the workflow');
$pools->{resources}{spare}{paused}=JSON::PP::true;
put('.servitor/resources.json',$pools);
my $none = preview();
is($none->{selected},undef,'no eligible route');
is(scalar @{$none->{excluded}},3,'every exclusion explained');
put('.servitor/resources.json',{%$pools,providers=>{alpha=>'unknown'}});
like(check(1)->{error},qr/Invalid resource binding/,'same mapping rules as the meter');
unlink '.servitor/resources.json' or die $!;
like(check(0)->{stages}[0]{routes}[0]{provider},qr/^alpha$/,'catalog refreshes between commands');

my $blocked = {providers=>{alpha=>[{code=>'adapter'}]},resources=>{shared=>[{code=>'quota'}]}};
my $choice = ExecutorProfiles::resolve(\@routes,$blocked);
is_deeply($choice->{excluded}[0]{reasons},[{code=>'adapter'},{code=>'quota'}],
    'keeps independent provider and resource reasons');
is_deeply($choice->{selected},$routes[2],'policy accepts external observations');
is_deeply(ExecutorProfiles::resolve([reverse @routes],{})->{selected},$routes[2],
    'reordering inputs changes preference');
my $empty = {};
ExecutorProfiles::resolve(\@routes,$empty);
is_deeply($empty,{},'resolution never changes the snapshot');

for my $case (
    [[],qr/ordered providers/],
    [{},qr/ordered providers/],
    [[undef],qr/Expected object/],
    [[{provider=>'../alpha'}],qr/Invalid provider/],
    [[{provider=>1}],qr/Invalid provider/],
    [[{%$primary,model=>42}],qr/Invalid model/],
    [[{%$primary,model=>'  '}],qr/Invalid model/],
    [[{%$primary,effort=>undef}],qr/Invalid effort/],
    [[{%$primary,effort=>JSON::PP::true}],qr/Invalid effort/],
    [[{%$primary,effort=>"x\nz"}],qr/Invalid effort/],
    [[{%$primary,resource=>'other'}],qr/Unknown field 'resource'/],
    [[{%$primary,command=>'other'}],qr/Unknown field 'command'/],
) {
    my ($providers,$error) = @$case;
    eval { ExecutorProfiles::parse({version=>1,executors=>{dev=>{providers=>$providers}}}) };
    like($@,$error,"bad routes ".encode_json($providers));
}
for my $case (
    [{%$config,version=>2},qr/version 1/],
    [{%$config,version=>'1'},qr/version 1/],
    [{%$config,unexpected=>1},qr/Unknown field/],
    [{version=>1,executors=>[]},qr/executors object/],
    [{version=>1,executors=>{'bad name'=>{}}},qr/Invalid executor profile/],
    [{version=>1,executors=>{dev=>{fallback=>'x'}}},qr/Unknown field/],
) {
    eval { ExecutorProfiles::parse($case->[0]) };
    like($@,$case->[1],'reject malformed catalog');
}
my $pair = {version=>1,executors=>{dev=>{providers=>[$primary,{%$primary,effort=>'low'}]}}};
is_deeply(ExecutorProfiles::parse($pair)->{dev},$pair->{executors}{dev}{providers},
    'same provider with different settings preserves both alternatives');
put($file,{version=>1,executors=>{developer=>$config->{executors}{developer}}});
like(check(1)->{error},qr/Unknown executor profile 'reviewer'/,'nested profile must exist');
put($file,{version=>1,executors=>{developer=>{providers=>[$primary,{%$secondary,model=>[]}]}}});
like(check(1)->{error},qr/Invalid model in executors\.developer\.providers\[1\]/,'bad fallback setting has a location');
put($file,$config);
for my $field (qw(provider provider_ref executor decision effect publish_ref publish_ref_input)) {
    put('trial.json',artifact('example',{executor_profile=>'developer',$field=>'another'}));
    like(check(1)->{error},qr/Cannot combine executor_profile with $field/,"profile conflicts with $field");
}
put('trial.json',artifact('example',{executor_profile=>undef}));
like(check(1)->{error},qr/Expected executor_profile name/,'null profile fails');
put('trial.json',artifact('example',{executor_profile=>'developer',outcomes=>{ok=>'not-an-edge'}}));
like(check(1)->{error},qr/unknown transition/,'profile stages still validate transitions');
put($file,'invalid JSON');
put('trial.json',artifact('example',{provider=>'alpha'}));
is_deeply(check(0)->{stages},[{workflow=>'trial',stage=>'work',validation=>'validated',startup=>'not_exercised'}],
    'direct provider ignores unused catalog and keeps its report shape');
put('trial.json',artifact('example',{executor=>'.servitor/providers/beta'}));
ok(check(0)->{ok},'local executable keeps its original meaning');
ok(!-e $ENV{XDG_STATE_HOME},'checks and previews leave no live state');

put('trial.json',$workflow);
put($file,$config);
put('brief.json',{id=>'example',title=>'Example',brief=>'Do work'});
my ($status,undef,$error) = WorkflowCheck::command('', $cli,qw(project brief --file brief.json));
ok($status,'profile cannot dispatch through a legacy default');
like($error,qr/profile dispatch is not enabled/,'explicit pre-dispatch failure');
ok(!-e 'invoked','no provider calls');
done_testing();
