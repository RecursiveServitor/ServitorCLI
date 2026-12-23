package WorkflowJob;
use strict;
use warnings;
use Digest::SHA;
use Encode qw(decode encode_utf8);
use ExecutorProfiles ();
use Fcntl qw(:flock);
use Errno qw(EINTR);
use File::Basename qw(dirname);
use File::Path qw(make_path);
use GitWorkspace ();
use IO::Select;
use JSON::PP;
use LaunchEligibility ();
use POSIX qw(_exit setpgid WNOHANG);
use Runs ();
use ServitorRunner ();
use WorkflowStore ();
use TelosObligations ();
use Time::HiRes qw(sleep clock_gettime CLOCK_MONOTONIC);

sub validate_command {
    my ($job,@extra) = @_;
    ExecutorProfiles::fields('job',$job,qw(argv resource),@extra);
    die "Workflow jobs require the build-test resource\n" unless ($job->{resource}//'') eq 'build-test';
    my $argv = $job->{argv};
    die "Expected fixed job argv with an absolute executable\n"
        unless ref($argv) eq 'ARRAY' && @$argv
            && !(grep { !ExecutorProfiles::string($_) || /\0/ } @$argv) && $argv->[0] =~ m{\A/};
}

sub pin {
    my ($stage,$pin) = @_;
    ExecutorProfiles::fields('job stage',$stage,qw(job outcomes));
    my $job = $stage->{job};
    validate_command($job,qw(source name));
    die "Expected workspace or retained job source\n"
        if exists $job->{source} && ($job->{source}//'') !~ /\A(?:workspace|retained)\z/;
    die "Invalid check name\n" if exists $job->{name} && !ExecutorProfiles::name($job->{name});
    my $argv = $job->{argv};
    my $outcomes = $stage->{outcomes};
    my @names = ref($outcomes) eq 'HASH' && exists $outcomes->{passed}
        ? qw(passed failed incomplete) : qw(reported incomplete);
    ExecutorProfiles::fields('job outcomes',$outcomes,@names);
    WorkflowStore::name($outcomes->{$_}) for @names;
    die "A job cannot submit another candidate\n" if grep { $_ eq 'submit_candidate' } values %$outcomes;
    ($argv->[0],$job->{digest}) = $pin->($argv->[0]);
    $stage->{executor} = dirname(__FILE__).'/workflow-job';
}

sub validate_edges {
    my ($artifact,$policy,$visit) = @_;
    my $definition = $artifact->{definition};
    my $retained = ($policy->{states}{$visit}{job}{source}//'') eq 'retained';
    my @incoming = grep { $_->{to} eq $visit } @{$definition->{transitions}};
    die "Job '$visit' requires a candidate submission\n"
        unless @incoming && $definition->{initial} ne $visit;
    for my $edge (@incoming) {
        my $prior = $policy->{states}{$edge->{from}};
        die "Job '$visit' requires a candidate submission from '$edge->{from}'\n"
            unless $prior && ($retained ? ($prior->{provider} || $prior->{executor_profile})
                : ($prior->{candidate_transition}//'submit_candidate') eq $edge->{name})
                && grep { $_ eq 'candidate' } @{$edge->{requires} // []};
    }
    my %returns = map { $_=>1 } values %{$policy->{states}{$visit}{outcomes}};
    for my $edge (grep { $_->{from} eq $visit && $returns{$_->{name}} } @{$definition->{transitions}}) {
        my $target = $policy->{states}{$edge->{to}};
        if ($target && $target->{delivery_check}) {
            die "Direct delivery verification requires a retained commit and job_result\n"
                unless $retained && $target->{delivery_check}{kind} eq 'git_commit'
                    && grep { $_ eq 'job_result' } @{$edge->{requires} // []};
        }
        my $extra = $retained ? 'candidate' : 'workspace_revision';
        die "Job '$visit' returns only job_result and $extra\n"
            if grep { $_ ne 'job_result' && $_ ne $extra } @{$edge->{requires} // []};
    }
}

sub bind {
    my ($stage,$data,$incoming,$source) = @_;
    my $candidate = $data->{refs}{candidate} // '';
    my $prior = $source && $source->{data};
    die "Job requires a submitted candidate from the preceding visit\n"
        unless $prior && $source->{state} eq 'applied' && $source->{sequence}+1 == $data->{sequence}
            && TelosObligations::object_id($candidate)
            && ($incoming->{refs}{candidate}//'') eq $candidate
            && ($prior->{result}{refs}{candidate}//'') eq $candidate;
    if (($stage->{job}{source}//'') eq 'retained') {
        die "Retained checks require a provider submission without a Work workspace\n"
            if $data->{work} || $prior->{task} || !$prior->{scheduled};
    } else {
        die "Job requires a submitted Work candidate\n" unless $data->{work}
            && ($prior->{task}//'') eq $data->{work}{id}
            && ($prior->{candidate_transition}//'') eq $incoming->{name}
            && ($prior->{workspace_revision}//'') eq $candidate;
    }
    return {%{$stage->{job}},source_action=>$source->{id},
        (exists $stage->{outcomes}{passed} ? (split_exit=>1) : ())};
}

sub identity {
    my ($request) = @_;
    my $job = $request->{job};
    return {id=>$request->{launch_id},source_action=>$job->{source_action},candidate=>$request->{refs}{candidate},
        resource=>$job->{resource},stage=>$request->{visit},
        (($job->{source}//'') eq 'retained' ? (source=>'retained') : ()),
        (defined $job->{name} ? (check=>$job->{name}) : ()),
        map { $_=>$request->{$_} } grep { defined $request->{$_} }
            qw(instance sequence task authorization_id shadow_authorization_id)};
}

sub outcome {
    my ($receipt,$split) = @_;
    return 'incomplete' unless $receipt->{state} eq 'finished';
    return 'reported' unless $split;
    return $receipt->{exit_status} == 0 ? 'passed' : 'failed';
}

# Bind the saved result to the runner's receipt before settling the queue.
# A replay may see the replacement receipt before the controller record.
sub recheck {
    my ($dir,$data) = @_;
    my $saved = eval { ServitorRunner::read_record("$dir/job.json") };
    my $expected = identity($data);
    my $result = $data->{result};
    my $json = JSON::PP->new->canonical;
    my $matches = ref($saved) eq 'HASH'
        && !(grep { ($saved->{$_}//'') ne $expected->{$_} } keys %$expected);
    return result($dir,$saved) if $matches && ($saved->{state}//'') eq 'stale';
    unless ($matches && ($saved->{state}//'') eq 'finished'
            && ($result->{refs}{job_result}//'') eq $json->encode($saved)
            && ($result->{refs}{candidate}//'') eq $expected->{candidate}
            && ($saved->{exit_status}//'') =~ /\A[0-9]+\z/
            && outcome($saved,$data->{job}{split_exit}) eq $result->{outcome}) {
        return result($dir,{%$expected,state=>'invalid'});
    }
    return if GitWorkspace::retained($expected->{candidate});
    return result($dir,{%$saved,state=>'stale'});
}

sub result {
    my ($dir,$receipt,$split) = @_;
    ServitorRunner::publish($dir,'job.json',$receipt);
    return {outcome=>outcome($receipt,$split),
        refs=>{job_result=>JSON::PP->new->canonical->encode($receipt),
            ($receipt->{source} ? (candidate=>$receipt->{candidate}) : ())}};
}

sub stale {
    my ($dir) = @_;
    my $receipt = ServitorRunner::read_record("$dir/job.json") or die "Missing job receipt\n";
    return result($dir,{%$receipt,state=>'stale'});
}

sub matches {
    my ($dir,$candidate,$copy) = @_;
    my $tree = $copy ? "$copy" : '.';
    return 0 if $copy && (!GitWorkspace::retained($candidate)
        || GitWorkspace::git('-C',$tree,'rev-parse','HEAD') ne $candidate);
    return GitWorkspace::working_tree($tree,$dir) eq GitWorkspace::git('-C',$tree,'rev-parse',"$candidate^{tree}");
}

sub run {
    my ($request) = @_;
    my $job = $request->{job};
    my $retained = ($job->{source}//'') eq 'retained';
    my $dir = $retained ? dirname($ENV{SERVITOR_EXECUTOR_REQUEST}) : $request->{workspace_gate};
    die "Missing job launch directory\n" unless $dir && -d $dir;
    my $candidate = $request->{refs}{candidate};
    my $receipt = {%{identity($request)},state=>'waiting'};
    ServitorRunner::publish($dir,'job.json',$receipt);
    make_path("$Runs::dir/resources");
    open my $slot,'>>',"$Runs::dir/resources/build-test.lock" or die "Build slot: $!\n";
    until (flock($slot,LOCK_EX|LOCK_NB)) {
        die "Build slot: $!\n" unless $!{EWOULDBLOCK};
        return result($dir,{%$receipt,state=>'cancelled'}) if -f "$dir/cancel.json";
        sleep .1;
    }
    local %ENV = %ENV;
    my $copy;
    if ($retained) {
        delete @ENV{qw(GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_COMMON_DIR GIT_OBJECT_DIRECTORY GIT_ALTERNATE_OBJECT_DIRECTORIES)};
        $ENV{GIT_NO_REPLACE_OBJECTS} = 1;
        return result($dir,{%$receipt,state=>'stale'}) unless GitWorkspace::retained($candidate);
        $copy = eval { GitWorkspace::checkout($dir,$candidate) };
        return result($dir,{%$receipt,state=>'unavailable',error=>"$@"}) unless $copy;
    } elsif (($job->{revision}//'') ne $candidate) {
        return result($dir,{%$receipt,state=>'stale'});
    }
    return result($dir,{%$receipt,state=>'stale'}) unless matches($dir,$candidate,$copy);
    my @argv = map { encode_utf8($_) } @{$job->{argv}};
    return result($dir,{%$receipt,state=>'unavailable'}) unless -f $argv[0] && -x _;
    open my $binary,'<:raw',$argv[0] or return result($dir,{%$receipt,state=>'unavailable'});
    my $digest = Digest::SHA->new(256)->addfile($binary)->hexdigest;
    close $binary;
    return result($dir,{%$receipt,state=>'changed'}) unless $digest eq $job->{digest};
    return result($dir,{%$receipt,state=>'cancelled'})
        unless LaunchEligibility::current($request,$dir) && !-f "$dir/cancel.json";
    $receipt->{state} = 'running';
    ServitorRunner::publish($dir,'job.json',$receipt);
    my $details = execute($dir,\@argv,$copy);
    $details->{state} = 'stale' if $details->{state} eq 'finished' && !eval { matches($dir,$candidate,$copy) };
    undef $copy;
    return result($dir,{%$receipt,%$details},$job->{split_exit});
}

# Linux waitid(P_PID, ..., WEXITED | WNOHANG | WNOWAIT) reports exit
# without freeing the group leader's PID during cancellation or draining.
sub foreground_exited {
    my ($pid) = @_;
    my $info = "\0" x 128; # siginfo_t, first int is si_signo
    my $ret = syscall(&SYS_waitid,1,$pid,$info,4 | WNOHANG | 0x01000000,0);
    return 0 if $ret < 0 && $! == EINTR;
    die "Observe job exit: $!\n" if $ret < 0;
    return unpack('i',$info) != 0;
}

# Best effort only. Group membership and ownership of the pipe are
# independent, and a detached process is outside our cancellation scope.
sub lingering_pids {
    my ($leader) = @_;
    my @live;
    opendir my $proc,'/proc' or return undef;
    while (defined(my $pid = readdir $proc)) {
        next unless $pid =~ /\A[0-9]+\z/ && $pid != $leader;
        open my $fh,'<',"/proc/$pid/stat" or next;
        local $/;
        my $stat = <$fh> // next;
        push @live,0+$pid if $stat =~ /\A\d+ \(.*\) [^ZX] \d+ $leader /s;
    }
    return [sort {$a <=> $b} @live];
}

# The supervisor owns the slot until the foreground command settles. Keep only
# a bounded output tail while hashing every byte, including binary output.
sub execute {
    my ($dir,$argv,$copy) = @_;
    require 'syscall.ph';
    pipe(my $read,my $write) or die $!;
    # Perl closes this second pipe on successful exec. A startup failure
    # must stay distinguishable from a command that itself exits 126 or 127.
    pipe(my $errors,my $startup) or die $!;
    my $pid = fork // die "Fork job: $!\n";
    if (!$pid) {
        close $read;
        close $errors;
        my $fail = sub { syswrite($startup,"$!"); _exit(127) };
        setpgid(0,0) == 0 or $fail->();
        if ($copy) { chdir("$copy") or $fail->() }
        open STDIN,'<','/dev/null' or $fail->();
        open STDOUT,'>&',$write or $fail->();
        open STDERR,'>&',$write or $fail->();
        close $write;
        $ENV{SERVITOR_GENERATION} = 0;
        $ENV{SERVITOR_COUNTDOWN} = 0;
        exec { $argv->[0] } @$argv or $fail->();
    }
    close $write;
    close $startup;
    my $output = IO::Select->new($read);
    my $sha = Digest::SHA->new(256);
    my ($tail,$size,$stop,$deadline) = ('',0);
    while (1) {
        my $now = clock_gettime(CLOCK_MONOTONIC);
        if (defined $stop || -f "$dir/cancel.json") {
            $stop //= $now;
            kill($now-$stop < 1 ? 'TERM' : 'KILL', -$pid);
        }
        $deadline = $now + 1 if !defined($deadline) && foreground_exited($pid);
        if (defined $deadline) {
            # A late cancellation must still get its full escalation window.
            if (defined $stop) {
                last if $now-$stop >= 1;
            } else {
                last if !$output->count || $now >= $deadline;
            }
        }
        if (!$output->count) { sleep .05; next }
        next unless $output->can_read(.05);
        my $n = sysread($read,my $bytes,16384);
        next if !defined($n) && $! == EINTR;
        die "Read job: $!\n" unless defined $n;
        $output->remove($read) unless $n;
        $size += $n;
        $sha->add($bytes);
        $tail .= $bytes;
        $tail = substr($tail,-8192) if length($tail)>8192;
    }
    my $complete = $output->count ? JSON::PP::false : JSON::PP::true;
    my $lingering = lingering_pids($pid);
    close $read;
    my $ended;
    do { $ended = waitpid($pid,0) } while $ended < 0 && $! == EINTR;
    die "Lost job process\n" unless $ended == $pid;
    my $status = $?;
    my $error = do { local $/; <$errors> };
    return {state=>'unavailable',error=>"$error"} if length($error // '');
    return {state=>defined($stop) ? 'cancelled' : ($status & 127) ? 'interrupted' : 'finished',
        ($status & 127 ? (signal=>$status & 127) : (exit_status=>$status >> 8)),
        output_complete=>$complete,lingering_pids=>$lingering,
        output_bytes=>$size,output_sha256=>$sha->hexdigest,output_tail=>decode('UTF-8',$tail)};
}
1;
