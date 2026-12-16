#!/usr/bin/env perl
use strict;
use warnings;
use Cwd qw(abs_path);
use File::Path qw(make_path);
use File::Temp qw(tempdir);
use FindBin;
use lib "$FindBin::Bin/../lib";
use WorkflowCatalog ();
use JSON::PP;
use Test::More;
use Fcntl qw(:flock);
use Digest::SHA qw(sha256_hex);
use Time::HiRes qw(sleep);

my $cli = abs_path("$FindBin::Bin/../bin/servitor");
END { chdir '/' }

sub put {
    my ($path,$body,$executable) = @_;
    open my $fh,'>',$path or die $!;
    print {$fh} ref($body) ? encode_json($body) : $body;
    close $fh or die $!;
    chmod 0700,$path or die $! if $executable;
}
sub rows {
    open my $fh,'-|',$cli,@_ or die $!;
    my @out = map { decode_json($_) } <$fh>;
    close $fh or die "@_ failed";
    return @out;
}
sub one { my ($r) = rows(@_); return $r }
sub actions { rows(qw(action list --instance example)) }
sub balance { one(qw(authorization balance --id),$_[0])->{resources}{plan}{units}{credits} }
sub step { one(qw(step --policy policy)) }
sub advance {
    my ($condition) = @_;
    for (1..40) {
        return if $condition->();
        my $r = step();
        die encode_json($r) if ($r->{event}//'') eq 'blocked';
        sleep .03;
    }
    die encode_json([rows(qw(action list --instance example))]);
}
sub lines {
    open my $fh,'<',$_[0] or die $!;
    chomp(my @lines = <$fh>);
    return \@lines;
}

sub check_action { my ($a) = grep { $_->{sequence} == 1 } actions(); return $a // {} }
sub exercise {
    my ($mode) = @_;
    my $dir = tempdir(CLEANUP=>1);
    local %ENV = (HOME=>$dir, PATH=>"$dir:/usr/bin:/bin", XDG_STATE_HOME=>"$dir/state", FIXTURE=>$dir);
    chdir $dir or die $!;
    system(qw(git init -q)) == 0 or die;
    system(qw(git -c user.name=test -c user.email=test@example.com commit -qm base --allow-empty)) == 0 or die;
    make_path('.servitor/providers','state/servitor/resources');
    put('at',"#!/bin/sh\nsh || :\necho 'job 1 at now' >&2\n",1);
    put('.servitor/providers/scripted',<<'PROVIDER',1);
#!/usr/bin/env perl
use strict;
use warnings;
use JSON::PP;
1 while <STDIN>;
die "expected leaf" unless $ENV{SERVITOR_COUNTDOWN} eq '0';
open my $ctx,'-|',$ENV{SERVITOR_CLI},qw(executor context) or die $!;
my $request = decode_json(<$ctx>);
close $ctx or die $!;
open my $calls,'>>',"$ENV{FIXTURE}/calls" or die $!;
print {$calls} encode_json({run=>$ENV{SERVITOR_AUTHORIZATION_ID},handle=>$ENV{SERVITOR_RESUME_HANDLE},
    attempt=>$ENV{SERVITOR_ATTEMPT_ID},refs=>$request->{refs}}),"\n";
close $calls or die $!;
if (!$request->{sequence}) {
    open my $draft,'>','draft' or die $!;
    print {$draft} "uncommitted source\n";
    close $draft or die $!;
}
system($ENV{SERVITOR_RECORDER},'session_handle',$ENV{SERVITOR_ATTEMPT_ID},'original') == 0 or die;
open my $usage,'>',$ENV{SERVITOR_USAGE_FILE} or die $!;
print {$usage} '{"credits":1}';
close $usage or die $!;
open my $result,'>',$ENV{SERVITOR_RESULT_FILE} or die $!;
print {$result} $request->{sequence}
    ? '{"outcome":"received","refs":{}}'
    : '{"outcome":"test","refs":{"argv":"ignore me"}}';
close $result or die $!;
PROVIDER
    put('check',<<'CHECK',1);
#!/usr/bin/env perl
use strict;
use warnings;
use Time::HiRes qw(sleep);
open my $source,'<','draft' or die $!;
die "wrong tree" unless <$source> eq "uncommitted source\n";
die "wrong arguments" unless @ARGV == 1 && $ARGV[0] eq 'two words';
if (-f "$ENV{FIXTURE}/child") {
    # Keep a process holding the output pipe after the group leader stops.
    my $pid = fork // die $!;
    if (!$pid) {
        $SIG{TERM} = 'IGNORE';
        open my $flag,'>',"$ENV{FIXTURE}/ready" or die $!;
        print {$flag} "$\n";
        close $flag;
        sleep 30;
        exit 1;
    }
    sleep .01 until -s "$ENV{FIXTURE}/ready";
}
open my $log,'>>',"$ENV{FIXTURE}/checks" or die $!;
print {$log} "check\n";
close $log or die $!;
for (1..600) { last if -f "$ENV{FIXTURE}/release"; sleep .05 }
die "timed out" unless -f "$ENV{FIXTURE}/release";
print 'a' x 12000, "failed\n";
exit 7;
CHECK
    put('child','yes') if $mode eq 'running-cancel';
    put('.servitor/resources.json',{version=>1,providers=>{scripted=>'plan'},
        resources=>{plan=>{}},reports=>{scripted=>['credits']}});
    put('grant',{mode=>'measured',objective=>'Test a wait',operation_id=>'trial',
        allocations=>[{resource=>'plan',unit=>'credits',amount=>2}]});
    my $id = one(qw(authorization create --file grant))->{authorization_id};
    put('brief','try it');
    my $spec = one(qw(telos spec publish --title Task --body-file brief));
    my $work = one(qw(telos work create --spec-id),$spec->{id},qw(--spec-revision 1 --instructions-file brief --criteria-file brief));
    put('definition',{initial=>'work',states=>[qw(work check done stopped)],terminal=>['done','stopped'],transitions=>[
        {from=>'work',name=>'submit',to=>'check',requires=>['candidate']},
        {from=>'check',name=>'return',to=>'work',requires=>['job_result']},
        {from=>'check',name=>'cancel',to=>'stopped',requires=>[]},
        {from=>'check',name=>'incomplete',to=>'stopped',requires=>['job_result']},
        {from=>'work',name=>'finish',to=>'done',requires=>[]}]});
    put('policy',{definition=>'flow',states=>{
        work=>{provider=>'scripted',candidate_transition=>'submit',outcomes=>{test=>'submit',received=>'finish'}},
        check=>{job=>{argv=>["$dir/check","two words"],resource=>'build-test'},
            outcomes=>{reported=>'return',incomplete=>'incomplete'}}}});
    one(qw(workflow definition publish --id flow --expected 0 --file definition));
    one(qw(workflow instance start --id example --definition flow --revision 1 --authorization-id),$id,'--ref',"work=$work->{ref}");
    open my $slot,'>>','state/servitor/resources/build-test.lock' or die $!;
    flock($slot,LOCK_EX) or die $!;
    advance(sub { (check_action()->{job}{state}//'') eq 'waiting' });
    my $action = check_action();
    my $cwd = $action->{data}{cwd};
    my $visit = one(qw(trace --instance example))->{visits}[0];
    is($visit->{authorization_id},$id,'trace preserves measured Run identity');
    is($visit->{next}{kind},'job','waiting on a command is visible without polling a provider');
    is($visit->{action}{job}{state},'waiting','trace identifies the waiting check');
    is($visit->{action}{job}{resource},'build-test','trace shows which resource must become available');
    ok(-f "$cwd/draft" && !-e 'checks','workspace held and command waiting on shared slot');
    is(balance($id)->{remaining},1,'provider settled before command entry');
    is(scalar @{lines('calls')},1,'no polling provider');
    if ($mode eq 'stale') { put("$cwd/draft","replacement\n") }
    if ($mode eq 'changed') { put('check',"#!/bin/sh\ntouch '$dir/checks'\n",1) }
    if ($mode ne 'queued-cancel') { close $slot or die $! }
    if ($mode eq 'late-edit') {
        advance(sub { -s 'checks' });
        put('release','go');
        advance(sub { check_action()->{state} eq 'result_recorded' });
        put("$cwd/draft","replacement\n");
        advance(sub { check_action()->{state} eq 'applied' });
        is(check_action()->{job}{state},'stale','checkpoint catches late worktree change');
        is(one(qw(workflow instance show --id example))->{state},'stopped','late change cannot report success');
        is(scalar @{lines('calls')},1,'old result cannot wake work');
    } elsif ($mode eq 'stale' || $mode eq 'changed') {
        advance(sub { check_action()->{state} eq 'applied' });
        is(check_action()->{job}{state},$mode,'unusable input rejected');
        ok(!-e 'checks','no command ran');
        is(one(qw(workflow instance show --id example))->{state},'stopped','incomplete edge applied');
    } elsif ($mode =~ /cancel/) {
        advance(sub { -s 'checks' }) if $mode eq 'running-cancel';
        one(qw(workflow transition apply --id example --expected 1 --operation-id external --name cancel));
        advance(sub { check_action()->{state} eq 'superseded' });
        is(check_action()->{job}{state},'cancelled','runner acknowledged cancellation');
        is(-e 'checks' ? 1 : 0,$mode eq 'running-cancel' ? 1 : 0,'cancel respects command entry');
        is(scalar @{lines('calls')},1,'cancelled check cannot wake provider');
    } else {
        advance(sub { -s 'checks' });
        step() for 1..2;
        is(check_action()->{job}{state},'running','fresh controllers observe active check');
        is(one(qw(workspace list))->{owner},$action->{id},'job retains workspace ownership');
        one(qw(authorization pause --id),$id,qw(--expected 1 --operation-id trial-pause));
        put('release','go');
        advance(sub { grep { $_->{state} eq 'admission_wait' } actions() });
        is(scalar @{lines('calls')},1,'pause holds return');
        is(balance($id)->{remaining},1,'no provider spend for job');
        one(qw(authorization resume --id),$id,qw(--expected 2 --operation-id trial-resume));
        advance(sub { 3 == grep { $_->{state} eq 'applied' } actions() });
        my @calls = map { decode_json($_) } @{lines('calls')};
        is_deeply([map { $_->{run} } @calls],[$id,$id],'one return to original Run');
        is($calls[1]{handle},'original','original session offered');
        my $receipt = decode_json($calls[1]{refs}{job_result});
        is_deeply($receipt,check_action()->{job},'durable receipt delivered intact');
        is($receipt->{authorization_id},$id,'receipt bound to originating Run');
        is($receipt->{task},$work->{id},'receipt bound to originating Work');
        is($receipt->{candidate},$calls[1]{refs}{candidate},'bound to checked candidate');
        is($receipt->{exit_status},7,'failure reported as evidence');
        is($receipt->{output_sha256},sha256_hex(('a' x 12000)."failed\n"),'full output hashed');
        is(length($receipt->{output_tail}),8192,'only bounded tail returned');
        is_deeply(lines('checks'),['check'],'one command across restarts');
        is(balance($id)->{reported},2,'two measured calls, no other charges');
    }
    chdir '/' or die $!;
}

subtest 'policy authority' => sub {
    my $dir = tempdir(CLEANUP=>1);
    local %ENV = (HOME=>$dir, PATH=>'/usr/bin:/bin', XDG_STATE_HOME=>"$dir/state");
    chdir $dir or die $!;
    make_path('.servitor');
    put('.servitor/workflows.json',{version=>1,workflows=>{example=>'example.json'}});
    my $stage = {job=>{resource=>'build-test',argv=>['/bin/true']},
        outcomes=>{reported=>'return',incomplete=>'return'}};
    my $artifact = {version=>1,id=>'example',
        definition=>{initial=>'work',states=>[qw(work check done)],terminal=>['done'],transitions=>[
            {from=>'work',name=>'submit',to=>'check',requires=>['candidate']},
            {from=>'check',name=>'return',to=>'done',requires=>['job_result']}]},
        policy=>{states=>{work=>{provider=>'codex',candidate_transition=>'submit',outcomes=>{run=>'submit'}},check=>$stage}}};
    my $validate = sub {
        put('example.json',$artifact);
        open my $pipe,'-|',$cli,qw(workflow check example) or die $!;
        my $report = decode_json(scalar <$pipe>);
        close $pipe;
        return $report->{error} // '';
    };
    is($validate->(),'','project-owned command passes static validation');
    { local $stage->{job}{argv} = ['tool']; like($validate->(),qr/absolute executable/,'reject a PATH lookup') }
    { local $stage->{job}{argv_ref} = 'argv'; like($validate->(),qr/argv_ref/,'reject executor-selected argv') }
    { local $stage->{job}{resource} = 'none'; like($validate->(),qr/build-test/,'no resource bypass') }
    { local $artifact->{definition}{transitions}[0]{requires} = [];
        like($validate->(),qr/candidate submission/,'requires a candidate') }
    { local $artifact->{policy}{states} = {check=>$stage};
        eval { WorkflowCatalog::permitted($artifact,undef,{executor_profiles=>['standard']}) };
        like($@,qr/Unknown field 'job'/,'generated workflow cannot grant itself a command') }
    chdir '/' or die $!;
};

subtest 'command startup' => sub {
    require WorkflowJob;
    my $dir = tempdir(CLEANUP=>1);
    put("$dir/broken","#!/missing/interpreter\n",1);
    is(WorkflowJob::execute($dir,["$dir/broken"])->{state},'unavailable','failed exec is incomplete');
    my $exit = WorkflowJob::execute($dir,['/bin/sh','-c','exit 127']);
    is($exit->{state},'finished','a started command can exit 127');
    is($exit->{exit_status},127,'command exit preserved');
};

for my $mode (@ARGV ? @ARGV : qw(return queued-cancel running-cancel stale changed late-edit)) {
    subtest $mode => sub { exercise($mode) };
}
done_testing;
