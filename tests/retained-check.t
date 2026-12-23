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
use GitWorkspace qw(git);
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
my $instance;
sub actions { rows(qw(action list --instance),$instance) }
sub balance { one(qw(authorization balance --id),$_[0])->{resources}{plan}{units}{credits} }
sub step { one(qw(step --policy policy)) }
sub advance {
    my ($condition) = @_;
    for (1..80) {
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
    $instance = 'example';
    my $named = $mode eq 'named';
    my $dir = tempdir(CLEANUP=>1);
    local %ENV = (HOME=>$dir, PATH=>"$dir:/usr/bin:/bin", XDG_STATE_HOME=>"$dir/state", FIXTURE=>$dir);
    chdir $dir or die $!;
    git('init','-q');
    git('config','user.name','trial');
    git('config','user.email','trial@example.org');
    put('source',"base\n");
    git('add','source');
    git('commit','-qm','base');
    my $head = git('rev-parse','HEAD');
    put('source',"tested\n");
    git('add','source');
    my $candidate = git('commit-tree',git('write-tree'),'-p',$head,'-m','candidate');
    git('update-ref','refs/heads/private/submission',$candidate);
    $ENV{CANDIDATE}=$candidate;
    $ENV{INLINE} = 1 if $mode eq 'inline';
    put('source',"dirty\n");
    put('untracked','preserve');
    my $index = git('write-tree');
    my $trees = git('worktree','list','--porcelain');
    make_path('.servitor/providers','state/servitor/resources');
    put('at',"#!/bin/sh\nsh || :\necho 'job 1 at now' >&2\n",1);
    put('.servitor/providers/scripted',<<'PROVIDER',1);
#!/usr/bin/env perl
use strict;
use warnings;
use JSON::PP;
1 while <STDIN>;
die unless $ENV{SERVITOR_COUNTDOWN} eq '0';
open my $ctx,'-|',$ENV{SERVITOR_CLI},qw(executor context) or die $!;
my $request = decode_json(<$ctx>);
close $ctx or die $!;
if ($request->{visit} eq 'design') {
    open my $answer,'>',$ENV{SERVITOR_RESULT_FILE} or die $!;
    my $grant = $request->{workflow_catalog}{writable}{implementation};
    die "missing named check" unless $grant->{checks}{unit} =~ /^[a-f0-9]{64}$/;
    my $result;
    if (!$request->{sequence}) {
        open my $proposal,'<',"$ENV{FIXTURE}/proposal" or die $!;
        $result = {outcome=>'change',refs=>{proposal=>scalar <$proposal>}};
    } else {
        die "installation failed" unless $request->{workflow_catalog}{workflows}{implementation};
        $result = {outcome=>'ready',refs=>{plan=>encode_json({selections=>['implementation'],rationale=>'Run tests'})}};
    }
    print {$answer} encode_json($result);
    close $answer or die $!;
    open my $usage,'>',$ENV{SERVITOR_USAGE_FILE} or die $!;
    print {$usage} '{"credits":1}';
    exit 0;
}
open my $calls,'>>',"$ENV{FIXTURE}/calls" or die $!;
print {$calls} encode_json({run=>$ENV{SERVITOR_AUTHORIZATION_ID},handle=>$ENV{SERVITOR_RESUME_HANDLE},
    refs=>$request->{refs}}),"\n";
close $calls or die $!;
system($ENV{SERVITOR_RECORDER},'session_handle',$ENV{SERVITOR_ATTEMPT_ID},'original') == 0 or die;
open my $usage,'>',$ENV{SERVITOR_USAGE_FILE} or die $!;
print {$usage} '{"credits":1}';
close $usage or die $!;
open my $result,'>',$ENV{SERVITOR_RESULT_FILE} or die $!;
print {$result} encode_json($request->{sequence} || $ENV{INLINE}
    ? {outcome=>'received',refs=>{}}
    : {outcome=>'test',refs=>{candidate=>$ENV{CANDIDATE}}});
close $result or die $!;
PROVIDER
    put('inherit','1') if $mode eq 'inherited';
    put('check',<<'CHECK',1);
#!/bin/sh
set -eu
test "$1" = 'fixed argument'
test "$(git rev-parse HEAD)" = "$CANDIDATE"
test "$(cat source)" = tested
test ! -e untracked
test ! -e .git/objects/info/alternates
test -z "$(git remote)"
git tag check-only
pwd >> "$FIXTURE/checks"
for i in $(seq 1 300); do
    if test -f "$FIXTURE/release"; then
        if test -f "$FIXTURE/inherit"; then
            sleep 30 3>&1 >/dev/null 2>&1 &
            echo "$!" > "$FIXTURE/worker"
        fi
        echo checked
        exit 7
    fi
    sleep .1
done
exit 9
CHECK
    put('.servitor/resources.json',{version=>1,providers=>{scripted=>'plan'},
        resources=>{plan=>{}},reports=>{scripted=>['credits']}});
    put('grant',{mode=>'measured',objective=>'Check a commit',operation_id=>'trial',
        allocations=>[{resource=>'plan',unit=>'credits',amount=>($named ? 4 : 2)}]});
    my $id = one(qw(authorization create --file grant))->{authorization_id};
    my $definition = {initial=>'work',states=>[qw(work check done stopped)],terminal=>['done','stopped'],transitions=>[
        {from=>'work',name=>'submit',to=>'check',requires=>['candidate']},
        {from=>'check',name=>'return',to=>'work',requires=>[qw(candidate job_result)]},
        {from=>'check',name=>'cancel',to=>'stopped',requires=>[]},
        {from=>'check',name=>'incomplete',to=>'stopped',requires=>['job_result']},
        {from=>'work',name=>'finish',to=>'done',requires=>[]}]};
    my $job = {argv=>["$dir/check","fixed argument"],resource=>'build-test',source=>'retained'};
    my $states = {work=>{provider=>'scripted',outcomes=>{test=>'submit',received=>'finish'}},
        check=>{job=>$job,outcomes=>{reported=>'return',incomplete=>'incomplete'}}};
    my $registry;
    if ($named) {
        open my $fh,'<',"$FindBin::Bin/../workflows/setup.json" or die $!;
        my $setup = decode_json(do { local $/; <$fh> });
        delete $setup->{subscriptions};
        delete $setup->{policy}{role_bindings};
        my $setup_states = $setup->{policy}{states};
        # This fixture starts directly from a brief. There is no published
        # Spec authority to interpret in its title-only handoff.
        delete @{$setup_states->{design}}{qw(result_interpreters invalid_result)};
        $setup_states->{install}{workflow_install}{selections} = ['implementation'];
        $setup_states->{select}{workflow_select}{selections} = ['implementation'];
        $setup_states->{select}{workflow_select}{handoff}{inputs} = {title=>'initial.title'};
        put('setup.json',$setup);
        put('.servitor/executors.json',{version=>1,executors=>{default=>{providers=>[{provider=>'scripted'}]}}});
        $registry = {version=>1,workflows=>{setup=>'setup.json'},entry_points=>{brief=>'setup'},
            verification=>{attempt_timeout_seconds=>1},
            installation=>{implementation=>{executor_profiles=>['default'],
                checks=>{unit=>{argv=>$job->{argv},resource=>'build-test'}}}}};
        put('.servitor/workflows.json',$registry);
        delete $states->{check}{job};
        $states->{check}{check} = 'unit';
        delete $states->{work}{provider};
        $states->{work}{executor_profile} = 'default';
        my $artifact = {version=>1,id=>'validated',definition=>$definition,policy=>{states=>$states}};
        put('proposal',{selection=>'implementation',expected=>undef,artifact=>$artifact});
        put('brief',{id=>'setup-trial',title=>'Test',brief=>'Test a retained revision',authorization_id=>$id});
        one(qw(project brief --file brief));
        advance(sub {
            my ($child) = grep { $_->{predecessor} } rows(qw(workflow instance list));
            $instance = $child->{id} if $child;
            return $child;
        });
        my $catalog = one(qw(workflow catalog));
        is_deeply($catalog->{workflows}{implementation}{artifact},$artifact,'portable installed artifact has only named authority');
        my $checked = one(qw(workflow check implementation));
        ok($checked->{ok},'installed check resolves under its selection');
        ok(!grep({ exists $_->{attempt_timeout_seconds} } @{$checked->{stages}}),
            'verification ceiling excludes named build jobs and writable visits');
        my $before = $catalog->{workflows}{implementation}{revision};
        $registry = decode_json(do { open my $f,'<','.servitor/workflows.json' or die; local $/; <$f> });
        $registry->{installation}{implementation}{checks}{unit}{argv} = ['/bin/false'];
        put('.servitor/workflows.json',$registry);
        isnt(one(qw(workflow catalog))->{workflows}{implementation}{revision},$before,'changed grant invalidates observed revision');
    } else {
        put('definition',$definition);
        put('policy',{definition=>'flow',states=>$states});
        one(qw(workflow definition publish --id flow --expected 0 --file definition));
        one(qw(workflow instance start --id example --definition flow --revision 1 --authorization-id),$id);
    }
    open my $slot,'>>','state/servitor/resources/build-test.lock' or die $!;
    flock($slot,LOCK_EX) or die $!;
    if ($mode eq 'inline') {
        advance(sub { one(qw(workflow instance show --id example))->{state} eq 'done' });
        ok(!-e 'checks','ordinary outcome can bypass the offered check');
        is(scalar @{lines('calls')},1,'inline work needs no callback');
        chdir '/' or die $!;
        return;
    }
    advance(sub { (check_action()->{job}{state}//'') eq 'waiting' });
    ok(!-e 'checks','waits for shared build slot');
    is(balance($id)->{remaining},1,'no pending provider attempt');
    git('tag','retain',$candidate) unless $mode eq 'lost';
    git('update-ref','refs/heads/private/submission',$head);
    close $slot or die $!;
    if ($mode eq 'lost') {
        advance(sub { check_action()->{state} eq 'applied' });
        ok(!-e 'checks','unretained candidate cannot enter');
        is(check_action()->{job}{state},'stale','stale candidate recorded');
        is(one(qw(workflow instance show --id example))->{state},'stopped','incomplete edge taken');
    } else {
        advance(sub { -s 'checks' });
        my $copy = lines('checks')->[0];
        isnt($copy,$dir,'private repository');
        ok(-d "$copy/.git",'independent object store');
        step() for 1..2;
        if ($mode eq 'lost-running' || $mode eq 'lost-late') {
            if ($mode eq 'lost-late') {
                put('release','go');
                advance(sub { check_action()->{state} eq 'result_recorded' });
            }
            git('tag','-d','retain');
            put('release','go');
            advance(sub { check_action()->{state} eq 'applied' });
            is(check_action()->{job}{state},'stale','loss of reachability before settlement invalidates result');
            is(scalar @{lines('calls')},1,'no ordinary callback for stale evidence');
        } elsif ($mode eq 'cancel') {
            one(qw(workflow transition apply --id example --expected 1 --operation-id external --name cancel));
            advance(sub { check_action()->{state} eq 'superseded' });
            is(check_action()->{job}{state},'cancelled','runner retired');
            is(scalar @{lines('calls')},1,'no callback');
        } else {
            put('release','go');
            advance(sub { 3 == grep { $_->{state} eq 'applied' } actions() });
            my @calls = map { decode_json($_) } @{lines('calls')};
            is_deeply([map { $_->{run} } @calls],[$id,$id],'single return to same Run');
            is($calls[1]{handle},'original','compatible session offered');
            is($calls[1]{refs}{candidate},$candidate,'exact submitted commit returned');
            my $r = decode_json($calls[1]{refs}{job_result});
            is($r->{exit_status},7,'failure available to callback');
            is($r->{output_tail},"checked\n",'complete command output');
            if ($mode eq 'inherited') {
                my $worker = lines('worker')->[0];
                die "Invalid worker" unless $worker =~ /^\d+$/ && $worker>1;
                ok(kill(0,$worker),'reusable worker still alive');
                ok(!$r->{output_complete},'callback sees incomplete capture');
                ok(grep($_==$worker,@{$r->{lingering_pids}}),'worker recorded in receipt');
                open my $next,'>>','state/servitor/resources/build-test.lock' or die $!;
                ok(flock($next,LOCK_EX|LOCK_NB),'next build can acquire slot before worker exits');
                kill 'TERM',$worker;
            } else {
                ok($r->{output_complete},'ordinary capture reached EOF');
            }
            is_deeply($r,check_action()->{job},'receipt survives controller restart');
            is($r->{check},'unit','receipt identifies the pinned named check') if $named;
            is(balance($id)->{reported},$named ? 4 : 2,'one debit per provider call');
        }
        ok(!-e $copy,'checkout removed before retirement');
        is_deeply(lines('checks'),[$copy],'only one invocation');
        is(git('rev-parse','retain'),$candidate,'candidate still reachable') unless $mode =~ /^lost-/;
    }
    is(git('tag','--list','check-only'),'','local check cannot affect original tags by ordinary Git operations');
    is(git('worktree','list','--porcelain'),$trees,'no extra worktree registrations');
    is(git('rev-parse','HEAD'),$head,'original HEAD preserved');
    is(git('write-tree'),$index,'original index preserved');
    is_deeply(lines('source'),['dirty'],'dirty worktree preserved');
    is_deeply(lines('untracked'),['preserve'],'untracked file preserved');
    chdir '/' or die $!;
}
subtest 'Setup grant boundary' => sub {
    my $dir = tempdir(CLEANUP=>1);
    local %ENV = (HOME=>$dir, PATH=>'/usr/bin:/bin', XDG_STATE_HOME=>"$dir/state");
    chdir $dir or die $!;
    make_path('.servitor/providers');
    put('.servitor/providers/scripted',"#!/bin/sh\nexit 1\n",1);
    put('.servitor/executors.json',{version=>1,executors=>{default=>{providers=>[{provider=>'scripted'}]}}});
    my $entry = {resource=>'build-test',argv=>['/bin/true']};
    my $grants = {implementation=>{executor_profiles=>['default'],checks=>{unit=>$entry}},
        other=>{executor_profiles=>['default']}};
    my $registry = {version=>1,workflows=>{},installation=>$grants};
    put('.servitor/workflows.json',$registry);
    open my $fh,'<',"$FindBin::Bin/../workflows/software-delivery.json" or die $!;
    my $artifact = decode_json(do { local $/; <$fh> });
    my $def = $artifact->{definition};
    push @{$def->{states}},'suite';
    push @{$def->{transitions}},
        {from=>'implement',name=>'run',to=>'suite',requires=>['candidate']},
        {from=>'suite',name=>'inspect',to=>'test',requires=>[qw(candidate job_result)]},
        {from=>'suite',name=>'repair',to=>'implement',requires=>[qw(candidate job_result)]};
    $artifact->{policy}{states}{implement}{outcomes}{test}='run';
    my $stage = $artifact->{policy}{states}{suite} = {check=>'unit',outcomes=>{reported=>'inspect',incomplete=>'repair'}};
    my $validate = sub {
        put('candidate',$artifact);
        open my $pipe,'-|',$cli,'workflow','check',$_[0]//'implementation','--file','candidate' or die $!;
        my $report = decode_json(scalar <$pipe>);
        close $pipe;
        return $report->{error} // '';
    };
    is($validate->(),'','named check and inline route both reach independent software verification');
    {
        local $stage->{outcomes} = {passed=>'inspect',failed=>'repair',incomplete=>'repair'};
        is($validate->(),'','split exit status can skip the submitter');
        { local $stage->{outcomes}{reported}='inspect';
          like($validate->(),qr/Unknown field/,'cannot mix reported and split exits') }
        { local $stage->{outcomes}{failed};
          like($validate->(),qr/Expected a name/,'cannot omit a failure route') }
        local $def->{transitions}[-2]{requires}=['candidate'];
        like($validate->(),qr/retained commit and job_result/,'direct verifier must receive the receipt');
    }
    like($validate->('other'),qr/Unauthorized check/,'grant cannot cross selection boundaries');
    { local $stage->{check} = 'missing'; like($validate->(),qr/Unauthorized check/,'unknown check denied') }
    for my $field (qw(argv job executor provider resource)) {
        local $stage->{$field} = 'override';
        like($validate->(),qr/Unknown field/,"cannot override $field");
    }
    my $pin = WorkflowCatalog::grant($registry,'implementation');
    like($pin->{checks}{unit},qr/^[0-9a-f]{64}$/,'catalog exposes the command identity');
    $entry->{argv} = ['/bin/false'];
    $grants->{implementation}{checks}{new}={resource=>'build-test',argv=>['/bin/true']};
    my $now = WorkflowCatalog::grant($registry,'implementation');
    my $limited = WorkflowCatalog::intersection($pin,$now);
    ok(!$limited->{checks},'changed and newly added commands excluded from old installation scope');
    eval { WorkflowCatalog::permitted($artifact,undef,$limited) };
    like($@,qr/Unauthorized check/,'old installer cannot use changed definition');
    chdir '/' or die $!;
};

for my $mode (@ARGV ? @ARGV : qw(return inherited cancel lost lost-running lost-late inline named)) {
    subtest $mode => sub { exercise($mode) };
}
done_testing;
