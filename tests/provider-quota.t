#!/usr/bin/env perl
use strict;
use warnings;
use Cwd qw(abs_path);
use File::Path qw(make_path);
use File::Temp qw(tempdir);
use FindBin;
use lib "$FindBin::Bin/../lib";
use ProviderQuota ();
use Test::More;
use JSON::PP;

my $cli = abs_path("$FindBin::Bin/../bin/servitor");
my $dir = tempdir(CLEANUP=>1);
END { chdir '/' }
chdir $dir or die $!;
delete @ENV{grep { /^SERVITOR_/ } keys %ENV};
local $ENV{PATH} = "$dir:$ENV{PATH}";
local $ENV{XDG_STATE_HOME} = "$dir/state";
local $ENV{SERVITOR_QUOTA_FILE} = "$dir/leaked";
make_path('.servitor/providers');
sub put {
    my ($path,$body,$exec) = @_;
    open my $fh,'>:raw',$path or die $!;
    print {$fh} ref($body) ? encode_json($body) : $body;
    close $fh or die $!;
    chmod 0700,$path or die $! if $exec;
}
sub rows {
    open my $fh,'-|',$cli,@_ or die $!;
    my @out = map { decode_json($_) } <$fh>;
    close $fh or die "@_ failed\n";
    return @out;
}
sub one { (rows(@_))[0] }
sub quota { one(qw(executor quota),$_[0] // 'a')->{routes}[0]{quota} }
sub observe {
    my ($provider,$input) = @_;
    put('sample',$input);
    my $pid=fork // die $!;
    unless ($pid) {
        open STDIN,'<','sample' or die $!;
        open STDOUT,'>','observer-result' or die $!;
        exec $cli,qw(resource observe),$provider or die $!;
    }
    waitpid($pid,0);
    return $?==0;
}

my $cfg={version=>1,providers=>{alpha=>'plan',beta=>'plan',gamma=>'other'},
    resources=>{plan=>{},other=>{}}};
put('.servitor/resources.json',$cfg);
put('.servitor/executors.json',{version=>1,executors=>{
    a=>{providers=>[{provider=>'alpha',model=>'small'}]},
    b=>{providers=>[{provider=>'beta',model=>'big'}]},
    c=>{providers=>[{provider=>'gamma'}]},d=>{providers=>[{provider=>'plain'}]},
}});
put('at',"#!/bin/sh\nsh || :\necho 'job 1 at now' >&2\n",1);
for my $provider (qw(alpha beta gamma plain)) {
    put(".servitor/providers/$provider",<<'SH',1);
#!/bin/sh
set -eu
cat >/dev/null
echo "$SERVITOR_ATTEMPT_ID" >> calls
if test -f remap; then mv remap .servitor/resources.json; fi
if test -z "${SERVITOR_RESOURCE_ID:-}" && test -n "${SERVITOR_QUOTA_FILE:-}"; then touch leaked; fi
if test -f quota; then cp quota "$SERVITOR_QUOTA_FILE"; fi
if test -f usage; then cp usage "$SERVITOR_USAGE_FILE"; fi
if test -f fail; then exit 13; fi
SH
}

is_deeply(quota(),{state=>'unknown',reason=>'missing'},'no evidence is unknown');
is_deeply(quota('d'),{state=>'unknown',reason=>'unmapped'},'unmapped route has no quota scope');
is(scalar rows(qw(resource quota)),2,'one view per configured resource');
ok(!-e "$dir/state/servitor/runs.sqlite3" && !-e 'calls','reads do not create state or invoke providers');
my $now=time;
my $full={version=>1,state=>'exhausted',observed_at=>$now-100,reset_at=>$now+1234};
ok(observe('alpha',$full),'external provider observation');
my $shared=quota();
is($shared->{state},'exhausted','quota known');
is_deeply($shared->{latest},{%$full,source=>'observer',provider=>'alpha',resource=>'plan'},'preserve provenance and hint');
is_deeply(quota('b'),$shared,'different profile and adapter share the observation');
is(quota('c')->{state},'unknown','independent resource');
ok(observe('beta',{%$full,state=>'available',observed_at=>$now-110}),'delayed observation recorded');
is_deeply(quota(),$shared,'delayed receipt cannot rewind quota');
ok(observe('beta',{version=>1,state=>'unknown',reason=>'authentication_failed',observed_at=>$now-90}),
    'record an inconclusive observer response');
is(quota()->{state},'exhausted','authentication failure cannot clear an active shared refusal');
is(quota()->{latest}{reason},'authentication_failed','latest diagnostic visible');
ok(observe('beta',{%$full,state=>'available',observed_at=>$now-80}),'new observation available');
is(quota()->{state},'available','fresh positive evidence supersedes refusal');
ok(observe('alpha',{%$full,observed_at=>$now-30,reset_at=>$now-10}),'past reset');
is_deeply([@{quota()}{qw(state reason)}],[qw(unknown stale)],'reset is no proof of availability or continued exhaustion');
my $old={state=>'available',observed_at=>100};
is(ProviderQuota::view($old,$old,400)->{reason},'stale','default freshness ends at 300 seconds');
is(ProviderQuota::view($old,$old,99)->{reason},'stale','clock reversal cannot authorize fresh evidence');
my $short={%$old,valid_until=>110};
is(ProviderQuota::view($short,$short,110)->{reason},'stale','explicit validity boundary');
my $baseline=quota();
for my $bad ('not-json',[],{state=>'available',version=>1},{%$full,version=>'1'},
        {%$full,resource=>'other'},{%$full,observed_at=>$now+5000},{%$full,state=>'ok'},
        {%$full,reset_at=>'soon'},{%$full,outcome=>'quota_exhausted'},{%$full,api_key=>'private'}) {
    ok(!observe('alpha',$bad),'reject malformed or forged external observation');
}
ok(!observe('plain',$full),'observer cannot invent a resource');
is_deeply(quota(),$baseline,'invalid writes leave history untouched');
is_deeply(one(qw(resource usage))->{entries},[],'observer never consumed an attempt');
make_path('elsewhere/.servitor');
chdir 'elsewhere' or die $!;
put('.servitor/resources.json',$cfg);
my ($plan)=grep { $_->{resource} eq 'plan' } rows(qw(resource quota));
is($plan->{reason},'missing','other checkout cannot read this project quota');
chdir $dir or die $!;

put('grant',{objective=>'Trial',operation_id=>'observe'});
my $id=one(qw(authorization create --file grant))->{authorization_id};
sub call {
    my ($provider,$report,$status,$usage) = @_;
    unlink 'quota','usage','fail';
    put('quota',$report) if defined $report;
    put('usage',$usage) if defined $usage;
    put('fail','') if $status;
    my $launch=one(qw(schedule --json --generation 1 --countdown 0 --prompt test --provider),$provider,
        '--shadow-authorization-id',$id)->{run_id};
    my $row=one(qw(run sessions),$launch);
    is($row->{exit_status},$status,"provider status preserved ($provider)");
    return ($row,one(qw(resource usage --run),$launch)->{entries}[0]);
}
my ($missing,$usage)=call('alpha',undef,0,{credits=>4});
ok(!exists $missing->{quota} && !exists $usage->{quota},'usage alone conveys no availability');
is_deeply(quota(),$baseline,'missing report preserves previous evidence');
my ($denied,$charged)=call('alpha',{version=>1,outcome=>'quota_exhausted'},13,{credits=>3});
is($charged->{quota}{state},'exhausted','invocation only provider signals exhaustion');
is($charged->{quota}{outcome},'quota_exhausted','typed failure persisted');
is_deeply($charged->{metrics},{credits=>3},'failed call charged independently');
is_deeply($denied->{quota},$charged->{quota},'session and meter agree');
is_deeply((rows(qw(authorization launches --id),$id))[-1]{quota},$charged->{quota},'Run attribution shows quota report');
is(quota('b')->{latest}{attempt},$denied->{attempt_id},'attempt identity comes from scheduler');
is(quota('b')->{latest}{source},'invocation','shared refusal survived process restart');
put('fake',{version=>1,state=>'available'});
is(system($^X,"$FindBin::Bin/../lib/resource",'_finish',$dir,$denied->{attempt_id},'usage','fake',0),0,
    'duplicate settlement is harmless');
is(quota()->{state},'exhausted','only the first settlement can record quota');
put('fake',{version=>1,outcome=>'quota_exhausted',not_started=>JSON::PP::true});
open my $replay,'-|',$^X,"$FindBin::Bin/../lib/resource",'_finish',$dir,$denied->{attempt_id},'usage','fake',13 or die $!;
is(scalar <$replay>,'quota_uncertain','duplicate settlement cannot authorize a retry');
close $replay or die $!;
for my $invalid ({outcome=>'quota_exhausted',not_started=>1},
        {outcome=>'temporary_error',not_started=>JSON::PP::true}) {
    my ($row)=call('gamma',{version=>1,%$invalid},13);
    is($row->{quota}{reason},'malformed','no-work assertion requires typed exhaustion and a boolean');
}
for my $outcome (qw(authentication_failed temporary_error)) {
    my ($row,$debit)=call('gamma',{version=>1,outcome=>$outcome},13);
    is($row->{quota}{outcome},$outcome,'typed provider error');
    is($debit->{state},'missing','quota error is not zero usage');
    is(quota('c')->{state},'unknown','provider error is not exhaustion');
}
for my $bad ('malformed',{version=>1,outcome=>'quota_exhausted'},
        {version=>1,state=>'exhausted',provider=>'beta'},'x'x65537) {
    my ($row,$debit)=call('gamma',$bad,0,{tokens=>2});
    is($row->{quota}{reason},'malformed','bad or contradictory invocation report contained');
    is($debit->{metrics}{tokens},2,'usage still settles');
    is(quota('c')->{state},'unknown','no spurious refusal');
}
put('remap',{%$cfg,providers=>{%{$cfg->{providers}},alpha=>'other'}});
my ($moved,$invalid)=call('alpha',{version=>1,state=>'available'},0,{tokens=>-1});
is($invalid->{state},'invalid','bad usage kept distinct');
is($invalid->{resource},'plan','settlement uses original resource');
is(quota('b')->{state},'available','observed availability reaches original siblings');
is(quota('a')->{state},'unknown','new mapping did not receive another subscription observation');
call('plain',undef,0);
ok(!-e 'leaked','no inherited quota path used');
done_testing;
