#!/usr/bin/env perl
use strict;
use warnings;
use Cwd qw(abs_path);
use File::Path qw(make_path);
use File::Temp qw(tempdir);
use FindBin;
use lib "$FindBin::Bin/../lib";
use GitWorkspace qw(git);
use WorkflowCheck ();
use JSON::PP;
use Test::More;
use Time::HiRes qw(sleep);

my $root = abs_path("$FindBin::Bin/..");
my $cli = "$root/bin/servitor";
END { chdir '/' }

sub put {
    my ($path,$body,$executable) = @_;
    open my $fh,'>',$path or die $!;
    print {$fh} ref($body) ? encode_json($body) : $body;
    close $fh or die $!;
    chmod 0700,$path or die $! if $executable;
}
sub read_file {
    open my $fh,'<',$_[0] or die "$_[0]: $!";
    local $/;
    return scalar <$fh>;
}
sub rows {
    open my $fh,'-|',$cli,@_ or die $!;
    my @out = map { decode_json($_) } <$fh>;
    close $fh or die "@_ failed";
    return @out;
}
sub one { (rows(@_))[0] }
sub action {
    my ($visit) = @_;
    return (grep { ($_->{data}{visit}//'') eq $visit } rows(qw(action list)))[0] // {};
}
sub advance {
    my ($condition) = @_;
    for (1..180) {
        my $r = one('step');
        die encode_json($r) if ($r->{event}//'') =~ /^(blocked|attempt_failed)$/ || $r->{blocker};
        return if $condition->($r);
        sleep .03 if $r->{status};
    }
    die encode_json(one('status'));
}

# Publish a fixture through a real decision so both delivery checks can
# verify the immutable publication and inherit a measured Run.
sub publish {
    my ($id) = @_;
    put('publisher',{initial=>'review',states=>[qw(review release done)],terminal=>['done'],transitions=>[
        {from=>'review',name=>'accept',to=>'release',requires=>['candidate']},
        {from=>'release',name=>'publish',to=>'done'}]});
    one(qw(workflow definition publish --id proof --expected 0 --file publisher));
    one(qw(workflow instance start --definition proof --revision 1 --id fixture --authorization-id),$id);
    my $spec = 'The submitted source must contain exactly hello and a newline.';
    put('review',{prompt=>'Use fixture?',subject=>$spec,preview=>$spec,choices=>[
        {id=>'approve',label=>'Use fixture',edge=>'accept',bind_subject=>'candidate'}]});
    my $q = one(qw(workflow decision request --id fixture --expected 0 --file review));
    put('response',{expected=>0,subject=>$spec,operation_id=>'test-decision',choice=>'approve'});
    one(qw(workflow decision respond --id),$q->{id},qw(--file response));
    my @visit = qw(--id fixture --expected 1 --operation-id fixture --name publish);
    one(qw(workflow transition reserve),@visit);
    put('text',$spec);
    one(qw(telos spec publish --body-file text --title Trial --source-instance fixture
        --source-visit 1 --source-approval),$q->{id},qw(--operation-id fixture));
    one(qw(workflow transition apply),@visit);
}

sub configure {
    my ($mode) = @_;
    my $setup = decode_json(read_file("$root/workflows/setup.json"));
    delete $setup->{policy}{role_bindings};
    my $stages = $setup->{policy}{states};
    $stages->{install}{workflow_install}{selections} = ['implementation'];
    $stages->{select}{workflow_select}{selections} = ['implementation'];
    put('setup.json',$setup);
    my $flow = decode_json(read_file("$root/workflows/software-delivery.json"));
    my $states = $flow->{policy}{states};
    my $def = $flow->{definition};
    push @{$def->{states}},'suite';
    $states->{implement}{outcomes}{test} = 'run';
    my $routes = $mode eq 'reported' ? {reported=>'inspect',incomplete=>'repair'}
        : {passed=>'inspect',failed=>'repair',incomplete=>'repair'};
    $states->{suite} = {check=>'unit',outcomes=>$routes};
    push @{$def->{transitions}},
        {from=>'implement',name=>'run',to=>'suite',requires=>['candidate']},
        {from=>'suite',name=>'inspect',to=>($mode eq 'callback'?'implement':'test'),requires=>[qw(candidate job_result)]},
        {from=>'suite',name=>'repair',to=>'implement',requires=>[qw(candidate job_result)]};
    put('flow.json',$flow);
    put('.servitor/workflows.json',{version=>1,examples=>{},workflows=>{setup=>'setup.json',implementation=>'flow.json'},
        installation=>{implementation=>{executor_profiles=>['default'],
            checks=>{unit=>{resource=>'build-test',argv=>['/bin/sh','check']}}}}});
    put('.servitor/executors.json',{version=>1,executors=>{default=>{providers=>[{provider=>'scripted'}]}}});
    put('.servitor/resources.json',{version=>1,providers=>{scripted=>'plan'},
        resources=>{plan=>{}},reports=>{scripted=>['credits']}});
    put('at',"#!/bin/sh\nsh || :\necho 'job 1 at now' >&2\n",1);
    put('.servitor/providers/scripted',<<'PROVIDER',1);
#!/usr/bin/env perl
use strict;
use warnings;
use JSON::PP;
1 while <STDIN>;
open my $ctx,'-|',$ENV{SERVITOR_CLI},qw(executor context) or die $!;
my $r = decode_json(<$ctx>);
close $ctx or die $!;
my $visit = $r->{visit};
open my $log,'>>','calls' or die $!;
print {$log} "$visit\n";
close $log or die $!;
open my $usage,'>',$ENV{SERVITOR_USAGE_FILE} or die $!;
print {$usage} '{"credits":1}';
close $usage or die $!;
sub result {
    my ($outcome,%refs) = @_;
    open my $out,'>',$ENV{SERVITOR_RESULT_FILE} or die $!;
    print {$out} encode_json({outcome=>$outcome,refs=>\%refs});
    close $out or die $!;
    exit 0;
}
result('ready',plan=>'{"selections":["implementation"],"rationale":"Check and verify"}') if $visit eq 'design';
my $oid = $ENV{CANDIDATE};
if ($visit eq 'implement') {
    if (!$r->{sequence} && $ENV{MODE} ne 'inline') { result('test',candidate=>$oid) }
    if ($ENV{MODE} eq 'callback') {
        my $job = decode_json($r->{refs}{job_result});
        die unless $job->{candidate} eq $oid && !$job->{exit_status};
        result('submitted',candidate=>$oid,test_run=>$r->{refs}{job_result});
    }
    if ($ENV{MODE} eq 'repair') {
        die unless $r->{history}[-1]{refs}{gap};
        chomp($oid = qx{git rev-parse HEAD});
    } else { die unless $ENV{MODE} eq 'inline' }
    my $output = qx{/bin/sh check};
    die unless $? == 0;
    result('submitted',candidate=>$oid,test_run=>$output);
}
if ($ENV{MODE} eq 'repair' && $r->{sequence} > 2) {
    chomp($oid = qx{git rev-parse HEAD});
}
die unless $ENV{SERVITOR_READ_ONLY} && $r->{refs}{candidate} eq $oid;
if ($visit eq 'test' && $r->{history}[-1]{source} eq 'suite') {
    my $receipt = decode_json($r->{history}[-1]{refs}{job_result});
    die unless $receipt->{candidate} eq $oid && $receipt->{check} eq 'unit'
        && $receipt->{authorization_id} eq $ENV{SERVITOR_AUTHORIZATION_ID};
    # Deliberately overclaim a legacy nonzero result to test the controller.
    die if $receipt->{exit_status} && $ENV{MODE} ne 'reported';
}
my $actual = qx{git show $oid:source};
die if $?;
result('repair',gap=>'Expected hello in committed source') if $actual ne "hello\n";
result('verified',verification=>encode_json({version=>1,spec=>$r->{initial_refs}{spec},
    candidate=>$oid,observations=>[{obligations=>$r->{delivery_check}{obligations},outcome=>'pass',
        detail=>"Read committed source: $actual"}]}));
PROVIDER
    return unless $mode eq 'capability';
    # Use the shipped Codex adapter with a local sandbox and structured
    # result double. The implementation and both verifiers share a profile.
    put('.servitor/executors.json',{version=>1,executors=>{default=>{providers=>[{provider=>'codex'}]}}});
    put('.servitor/resources.json',{version=>1,providers=>{codex=>'plan'},
        resources=>{plan=>{}},reports=>{codex=>['credits']}});
    put('codex',<<'CODEX',1);
#!/usr/bin/env perl
use strict;
use warnings;
use JSON::PP;
use Cwd qw(getcwd);
if ($ARGV[0] eq 'sandbox') {
    die if getcwd() eq $ENV{FIXTURE};
    exit 1 unless grep { /writable_roots/ } @ARGV;
    shift @ARGV while @ARGV && $ARGV[0] ne '--';
    shift @ARGV;
    exec @ARGV or die $!;
}
die unless $ARGV[0] eq 'exec';
my ($output) = map { $ARGV[$_+1] } grep { $ARGV[$_] eq '--output-last-message' } 0..$#ARGV;
my $route = decode_json($ENV{SERVITOR_EXECUTOR_ROUTE});
if ($ENV{SERVITOR_READ_ONLY}) {
    die "Verifier gained write access" if $route->{git_write} || grep { $_ eq '--add-dir' } @ARGV;
    die unless grep { $_ eq 'read-only' } @ARGV;
} else {
    die unless $route->{git_write} && grep { $_ eq 'workspace-write' } @ARGV;
    die unless grep { $_ eq "$ENV{FIXTURE}/.git" } @ARGV;
}
local $ENV{SERVITOR_RESULT_FILE} = 'answer.json';
system('.servitor/providers/scripted') == 0 or die;
open my $in,'<','answer.json' or die $!;
my $result = decode_json(<$in>);
open my $fh,'>',$output or die $!;
print {$fh} encode_json({result=>{$result->{outcome}=>{refs=>$result->{refs},extra_refs=>[]}}});
CODEX
}

sub delivery_access {
    my ($dir,$report,$oid) = @_;
    my $member = $report->{workflows}[0];
    my $git = $member->{deliverable}{git};
    is($git->{commit},$oid,'report names exact verified commit');
    is_deeply($git->{retained_by},['refs/heads/retain'],'report names retaining branch');
    is_deeply($git->{workspace_mappings},[{branch=>'retain',options=>['--repository',"app=$dir",
        '--branch','app=retain','--expect-commit',"app=$oid"]}],'explicit guarded mapping');
    my @get = qw(project deliverable);
    my $initial = git('show-ref');
    my $index = git('write-tree');
    my $registrations = git('worktree','list','--porcelain');
    my $selected = one(@get);
    is($selected->{instance},$member->{instance},'unique latest result');
    is($selected->{status},'verified','selected workflow is verified');
    is($selected->{delivery_status},$report->{status},'overall delivery status is separate');
    my $checkout = one(@get,'--open','my view');
    is($checkout->{opened},"$dir/my view",'opened into a path with spaces');
    is(git('-C','my view','rev-parse','HEAD'),$oid,'exact commit');
    is(git('-C','my view','branch','--show-current'),'','detached');
    is(git('-C','my view','remote'),'','no remote configured');
    is(git('-C','my view','status','--porcelain'),'','clean checkout');
    is(git('symbolic-ref','HEAD'),'refs/heads/main','default branch still unborn');
    is(git('show-ref'),$initial,'all original refs unchanged');
    is(git('write-tree'),$index,'same source index');
    is(git('worktree','list','--porcelain'),$registrations,'no worktree registration');
    my $new = git('commit-tree',git('write-tree'),'-p',$oid,'-m','later work');
    git('update-ref','refs/heads/retain',$new,$oid);
    git('tag','checked',$oid);
    my $after = one(@get,'--instance',$member->{instance});
    is_deeply($after->{git}{retained_by},[qw(refs/heads/retain refs/tags/checked)],'advanced branch and tag retain output');
    is_deeply($after->{git}{workspace_mappings},[],'no mapping for a descendant or tag');
    is(one(@get,'--spec',$report->{spec},'--export','files')->{ref},$oid,'export ignores newer branch tip');
    is(read_file('files/source'),"hello\n",'export reads committed bytes');
    ok(!-e 'files/.git' && !-e 'files/.servitor','plain verified tree');
    is(read_file('source'),"local change\n",'uncommitted source intact');
    symlink 'files','link' or die $!;
    mkdir 'empty' or die $!;
    for my $args ([qw(--export files)],[qw(--open empty)],[qw(--export link)],
            [qw(--open .git/other)],['--instance','unknown','--export','bad'],
            ['--instance',$member->{instance},'--spec','wrong','--export','bad'],
            [qw(--repository app --open bad)],[qw(--open bad --export bad)]) {
        my ($status,$out) = WorkflowCheck::command('',$cli,@get,@$args);
        ok($status && !$out,"reject @$args");
    }
    ok(!-e 'bad' && !-e '.git/other' && -l 'link','no partial or overwritten destination');
}

sub exercise {
    my ($mode) = @_;
    my $dir = tempdir(CLEANUP=>1);
    local %ENV = (HOME=>$dir,PATH=>"$dir:/usr/bin:/bin",XDG_STATE_HOME=>"$dir/state",FIXTURE=>$dir,MODE=>$mode);
    chdir $dir or die $!;
    make_path('.servitor/providers');
    git('init','-q','-b','main');
    git('config','user.name','trial');
    git('config','user.email','trial@example.org');
    put('source',"hello\n");
    put('check',<<'CHECK');
set -eu
test -s source
echo once >> "$FIXTURE/count"
case "$MODE" in
  failed|reported) echo failed; exit 7;;
  incomplete) echo changed >> source;;
esac
echo passed
CHECK
    git('add','source','check');
    git('commit','-qm','base') unless $mode eq 'access';
    if ($mode eq 'repair') {
        put('source',"wrong\n");
        git('add','source');
    }
    my $oid = $mode eq 'access' ? git('commit-tree',git('write-tree'),'-m','first') :
        $mode eq 'inline' ? git('rev-parse','HEAD') :
        git('commit-tree',git('write-tree'),'-p','HEAD','-m','candidate');
    git('restore','--staged','--worktree','source') if $mode eq 'repair';
    git('update-ref','refs/heads/retain',$oid);
    if ($mode eq 'access') {
        put('source',"local change\n");
        git('add','source');
    }
    $ENV{CANDIDATE}=$oid;
    configure($mode);
    ok(one(qw(workflow check implementation --file flow.json))->{ok},'permitted generated policy');
    is(one('step')->{status},'idle','activated');
    put('grant',{mode=>'measured',objective=>'Verify a delivery',operation_id=>'trial',
        allocations=>[{resource=>'plan',unit=>'credits',amount=>6}]});
    my $id = one(qw(authorization create --file grant))->{authorization_id};
    publish($id);
    my $approval;
    if ($mode eq 'capability') {
        my $event;
        for (1..80) {
            $event = one('step');
            last if ($event->{event}//'') eq 'blocked';
            die encode_json($event) if ($event->{event}//'') eq 'attempt_failed';
        }
        is($event->{state},'preparation_blocked','read-only implementation stopped before dispatch');
        like($event->{detail},qr/git_write/,'specific remedy');
        is(read_file('calls'),"design\n",'no implementation or verification call');
        ok(!-e 'count','no browser job ran before the candidate');
        is(one(qw(authorization balance --id),$id)->{resources}{plan}{attempts},1,'only Setup charged');
        $approval = one(qw(project deliveries))->{approval};
        ok($approval,'original approval recorded');
        put('.servitor/executors.json',{version=>1,executors=>{default=>{providers=>[
            {provider=>'codex'},{provider=>'codex',git_write=>JSON::PP::true}]}}});
        my $check = one(qw(workflow check implementation));
        my ($writer) = grep { $_->{stage} eq 'implement' } @{$check->{stages}};
        is($writer->{capabilities}[1]{checks}{git_commit},'exercised','later route passed disposable commit check');
        my ($suite) = grep { $_->{stage} eq 'suite' } @{$check->{stages}};
        is($suite->{named_check},'unit','reports the granted check');
        sleep 5.1;
    }
    my $repair = $mode =~ /^(failed|incomplete|mismatch|missing|stale|reported)$/;
    if ($mode =~ /^(paused|stale|missing|mismatch)$/) {
        advance(sub { ($_[0]{state}//'') eq 'result_recorded' && (action('suite')->{state}//'') eq 'result_recorded' });
        if ($mode eq 'missing' || $mode eq 'mismatch') {
            my $launch = action('suite')->{data}{launch_id};
            my ($file) = glob "state/servitor/servitor/*/launches/$launch/job.json";
            my $receipt = decode_json(read_file($file));
            if ($mode eq 'missing') { unlink $file or die $! }
            else { put($file,{%$receipt,candidate=>git('rev-parse','HEAD')}) }
        } else {
            one(qw(authorization pause --id),$id,qw(--expected 1 --operation-id hold));
            advance(sub { ($_[0]{state}//'') eq 'admission_wait' });
            is(read_file('calls'),"design\nimplement\n",'no verifier until readmission');
            is(action('test')->{state},'admission_wait','return held by Run');
            git('update-ref','-d','refs/heads/retain') if $mode eq 'stale';
            one(qw(authorization resume --id),$id,qw(--expected 2 --operation-id release));
        }
    }
    my $target = !$repair ? 'review' : $mode =~ /^(stale|reported)$/ ? 'test' : 'suite';
    advance(sub { ($_[0]{state}//'') eq 'applied' && (action($target)->{state}//'') eq 'applied' });
    my $last = action($target);
    my $instance = one(qw(workflow instance show --id),$last->{instance});
    is($instance->{state},$repair?'implement':'delivered','correct destination');
    my $report = one(qw(project deliveries));
    is($report->{status},$repair?'incomplete':'verified','delivery requires independent evidence');
    if ($mode eq 'capability') {
        is($report->{approval},$approval,'same approval through verification');
        my $writer = action('implement')->{data};
        is($writer->{authorization_id},$id,'recovered under original Run');
        is(scalar @{$writer->{executor_plan}},1,'only writable candidate route pinned');
        ok($writer->{actual_executor_route}{git_write},'opt-in reaches implementation');
        ok(!action('review')->{data}{actual_executor_route}{git_write},'verifier has no added grant');
    }
    delivery_access($dir,$report,$oid) if $mode eq 'access';
    if ($mode eq 'direct') {
        my $suite = action('suite')->{id};
        is_deeply([map { $_->{job_basis} } @{$report->{workflows}[0]{checks}}],
            [$suite,$suite],'both delivery checks cite the job in the public report');
    }
    my @visits = qw(design implement);
    push @visits,'implement' if $mode eq 'callback';
    push @visits,qw(test implement) if $mode eq 'repair';
    push @visits,'test' if $target ne 'suite';
    push @visits,'review' unless $repair;
    is_deeply([split /\n/,read_file('calls')],\@visits,'exact provider visits');
    is(read_file('count'),"once\n" x ($mode eq 'repair' ? 2 : 1),'check executed once per candidate');
    my $balance = one(qw(authorization balance --id),$id)->{resources}{plan};
    is($balance->{units}{credits}{reported},scalar @visits,'one debit per visit');
    is($balance->{pending},0,'no pending calls');
    if ($mode ne 'inline') {
        my $job = action('suite');
        my $outcome = $mode eq 'failed' ? 'failed' : $mode eq 'reported' ? 'reported' :
            $target eq 'suite' ? 'incomplete' : 'passed';
        is($job->{data}{result}{outcome},$outcome,'runner disposition');
        is($job->{data}{result}{refs}{candidate},$oid,'candidate preserved');
        is($job->{job}{exit_status},7,'failure details retained') if $mode eq 'failed';
        is($job->{job}{state},'invalid','rejected missing or mismatched receipt') if $mode =~ /^(mismatch|missing)$/;
        if ($mode eq 'repair') {
            is(action('test')->{data}{result}{outcome},'repair','verifier rejects defective source after exit zero');
            is($last->{data}{delivery_receipt}{candidate},git('rev-parse','HEAD'),'new candidate verified');
            ok(!exists $last->{data}{delivery_receipt}{job_basis},'inline repair leaves prior job behind');
        } elsif ($target ne 'suite' && $mode ne 'callback') {
            is($last->{data}{delivery_receipt}{job_basis},$job->{id},'originating check linked through verification');
        }
    }
    is($last->{data}{result}{outcome},$repair?'repair':'verified','review disposition') unless $target eq 'suite';
    my $revision = $mode =~ /^(paused|stale)$/ ? 3 : 1;
    one(qw(authorization close --id),$id,'--expected',$revision,qw(--operation-id finish));
    chdir '/' or die $!;
}

for my $mode (@ARGV ? @ARGV : qw(access capability direct callback inline repair failed incomplete paused stale reported mismatch missing)) {
    subtest $mode => sub { exercise($mode) };
}
done_testing;
