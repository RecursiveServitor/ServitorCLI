#!/usr/bin/env perl
use strict;
use warnings;
use Cwd qw(abs_path);
use File::Path qw(make_path);
use File::Temp qw(tempdir);
use FindBin;
use Test::More;
use JSON::PP;

my $cli=abs_path("$FindBin::Bin/../bin/servitor");
my $observer="$cli-codex-quota";
my $dir=tempdir(CLEANUP=>1);
END { chdir '/' }
chdir $dir or die $!;
delete @ENV{grep { /^SERVITOR_/ } keys %ENV};
local $ENV{PATH}="$dir:$ENV{PATH}";
local $ENV{XDG_STATE_HOME}="$dir/state";
make_path('.servitor');
sub put {
    my ($path,$body,$exe)=@_;
    open my $fh,'>:raw',$path or die $!;
    print {$fh} ref($body) ? encode_json($body) : $body;
    close $fh or die $!;
    chmod 0700,$path or die $! if $exe;
}
sub read_file { open my $fh,'<',$_[0] or die $!; local $/; scalar <$fh> }
sub one {
    open my $fh,'-|',@_ or die $!;
    my @items = map { decode_json($_) } <$fh>;
    close $fh or die "@_ failed";
    die "Expected one response" unless @items==1;
    return $items[0];
}
put('at',"#!/bin/sh\nsh || :\necho 'job 1 at now' >&2\n",1);
put('.servitor/resources.json',{version=>1,providers=>{codex=>'plan'},resources=>{plan=>{}}});
put('codex',<<'CODEX',1);
#!/usr/bin/env perl
use strict;
use warnings;
use JSON::PP;
$|=1;
if ($ARGV[0] eq 'app-server') {
    die unless "@ARGV" eq 'app-server --listen stdio://';
    open my $log,'>','rpc' or die $!;
    for my $method (qw(initialize initialized account/rateLimits/read)) {
        my $q=decode_json(scalar <STDIN>);
        die unless $q->{method} eq $method;
        print {$log} "$method\n";
        if ($method eq 'initialize') {
            print encode_json({id=>$q->{id},result=>{userAgent=>'trial'}}),"\n";
            print encode_json({method=>'noise',params=>{}}),"\n";
        } elsif ($method eq 'account/rateLimits/read') {
            close $log;
            open my $data,'<','reply' or die $!;
            print scalar <$data>,"\n";
        }
    }
    exit 0;
}
die unless $ARGV[0] eq 'exec';
open my $data,'<','events' or die $!;
while (<$data>) { print }
exit(-f 'fail' ? 1 : 0);
CODEX
my $now=time;
my $a={usedPercent=>40,resetsAt=>$now+300};
my $b={usedPercent=>100,resetsAt=>$now+900};
sub observe {
    my ($body,@args)=@_;
    put('reply',ref($body) ? {id=>2,%$body} : $body);
    my $r=one($observer,@args);
    is($r->{version},1,'portable observation');
    ok($r->{observed_at}>=$now && $r->{observed_at}<=time,'timestamped on read');
    return $r;
}
my $ok=observe({result=>{rateLimits=>{primary=>$a,secondary=>undef},accountId=>'sensitive'}});
is_deeply([@$ok{qw(state reset_at)}],['available',$a->{resetsAt}],'available primary window');
is(read_file('rpc'),"initialize\ninitialized\naccount/rateLimits/read\n",'only handshake and quota read');
unlike(encode_json($ok),qr/sensitive|accountId/,'no account details');
my $multi={result=>{rateLimits=>{primary=>$a},rateLimitsByLimitId=>{
    codex=>{limitId=>'codex',primary=>$a,secondary=>$b},other=>{primary=>$a}}}};
my $full=observe($multi);
is_deeply([@$full{qw(state reset_at)}],['exhausted',$b->{resetsAt}],'secondary exhaustion in the selected bucket');
is(observe($multi,'other')->{state},'available','independent bucket');
is(observe($multi,'missing')->{reason},'unsupported','no silent substitution for missing bucket');
my $both=observe({result=>{rateLimits=>{primary=>$b,secondary=>{%$b,resetsAt=>$now+400}}}});
is($both->{reset_at},$b->{resetsAt},'longest exhausted window');
my $hard=observe({result=>{rateLimits=>{primary=>$a,rateLimitReachedType=>'rate_limit_reached'}}});
is($hard->{state},'exhausted','explicit server refusal');
ok(!exists $hard->{reset_at},'no invented reset');
for my $case (
    [{result=>{rateLimits=>{primary=>undef,secondary=>undef}}},'unsupported'],
    [{result=>{rateLimits=>{primary=>$a,spendControlReached=>JSON::PP::true}}},'spend_control'],
    [{result=>{rateLimits=>{primary=>$a,rateLimitReachedType=>'workspace_owner_credits_depleted'}}},'spend_control'],
    [{result=>{rateLimits=>{primary=>$a,rateLimitReachedType=>'future'}}},'unsupported'],
    [{error=>{code=>401,message=>'sensitive'}},'authentication_failed'],
    [{error=>{code=>429,message=>'sensitive'}},'temporary_error'],
    [{result=>{rateLimits=>{primary=>{usedPercent=>'100'}}}},'malformed'],
    [{result=>{rateLimits=>{primary=>{usedPercent=>101}}}},'malformed'],
    ['garbage','malformed']) {
    my $r=observe($case->[0]);
    is_deeply([@$r{qw(state reason)}],['unknown',$case->[1]],'inconclusive response');
    unlike(encode_json($r),qr/sensitive/,'no raw error');
}
ok(!-e "$dir/state/servitor/runs.sqlite3",'observer creates no launch');
my $message="You've hit your usage limit. Try again later.";
sub invoke {
    my ($failed,@events)=@_;
    put('events',join('',map { encode_json($_)."\n" } @events));
    if ($failed) { put('fail','') } else { unlink 'fail' }
    my $launch=one($cli,qw(schedule --json --generation 1 --countdown 0 --prompt test --provider codex))->{run_id};
    my $entry=one($cli,qw(resource usage --run),$launch)->{entries}[0];
    is(one($cli,qw(run sessions),$launch)->{exit_status},$failed,'exit status preserved');
    return $entry;
}
my $charged={type=>'turn.completed',usage=>{output_tokens=>5}};
my $denied={type=>'turn.failed',error=>{message=>$message}};
my $attempt=invoke(1,$charged,$denied);
is($attempt->{quota}{outcome},'quota_exhausted','terminal Codex usage-limit response');
is($attempt->{metrics}{output_tokens},5,'actual usage preserved');
is(invoke(1,{type=>'error',code=>'usage_limit_reached'})->{quota}{outcome},'quota_exhausted','typed error');
is(invoke(1,{type=>'turn.failed',error=>{message=>'unexpected status 401 Unauthorized'}})->{quota}{outcome},
    'authentication_failed','authentication classified');
is(invoke(1,{type=>'turn.failed',error=>{message=>'unexpected status 429 Too Many Requests'}})->{quota}{outcome},
    'temporary_error','ordinary throttling does not imply exhaustion');
ok(!exists invoke(0,$denied,$charged)->{quota},'successful recovery does not report a failure');
ok(!exists invoke(1,{type=>'item.completed',item=>{type=>'agent_message',text=>$message}})->{quota},
    'agent text cannot report exhaustion');
ok(!exists invoke(1,{type=>'turn.failed',error=>{message=>'Something went wrong'}})->{quota},'unknown failure stays unclassified');
done_testing;
