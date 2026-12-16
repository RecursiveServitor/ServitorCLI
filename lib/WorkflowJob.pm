package WorkflowJob;
use strict;
use warnings;
use Digest::SHA;
use Encode qw(decode encode_utf8);
use ExecutorProfiles ();
use Fcntl qw(:flock);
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
use Time::HiRes qw(sleep clock_gettime CLOCK_MONOTONIC);

sub pin {
    my ($stage,$pin) = @_;
    ExecutorProfiles::fields('job stage',$stage,qw(job outcomes));
    my $job = $stage->{job};
    ExecutorProfiles::fields('job',$job,qw(argv resource));
    die "Workflow jobs require the build-test resource\n" unless ($job->{resource}//'') eq 'build-test';
    my $argv = $job->{argv};
    die "Expected fixed job argv with an absolute executable\n"
        unless ref($argv) eq 'ARRAY' && @$argv
            && !(grep { !ExecutorProfiles::string($_) || /\0/ } @$argv) && $argv->[0] =~ m{\A/};
    my $outcomes = $stage->{outcomes};
    ExecutorProfiles::fields('job outcomes',$outcomes,qw(reported incomplete));
    WorkflowStore::name($outcomes->{$_}) for qw(reported incomplete);
    die "A job cannot submit another candidate\n" if grep { $_ eq 'submit_candidate' } values %$outcomes;
    ($argv->[0],$job->{digest}) = $pin->($argv->[0]);
    $stage->{executor} = dirname(__FILE__).'/workflow-job';
}

sub validate_edges {
    my ($artifact,$policy,$visit) = @_;
    my $definition = $artifact->{definition};
    my @incoming = grep { $_->{to} eq $visit } @{$definition->{transitions}};
    die "Job '$visit' requires a candidate submission\n"
        unless @incoming && $definition->{initial} ne $visit;
    for my $edge (@incoming) {
        my $prior = $policy->{states}{$edge->{from}};
        die "Job '$visit' requires a candidate submission from '$edge->{from}'\n"
            unless $prior && ($prior->{candidate_transition}//'submit_candidate') eq $edge->{name}
                && grep { $_ eq 'candidate' } @{$edge->{requires} // []};
    }
    my %returns = map { $_=>1 } values %{$policy->{states}{$visit}{outcomes}};
    for my $edge (grep { $_->{from} eq $visit && $returns{$_->{name}} } @{$definition->{transitions}}) {
        die "Job '$visit' returns only job_result and workspace_revision\n"
            if grep { $_ ne 'job_result' && $_ ne 'workspace_revision' } @{$edge->{requires} // []};
    }
}

sub bind {
    my ($stage,$data,$incoming,$source) = @_;
    my $candidate = $data->{refs}{candidate} // '';
    my $prior = $source && $source->{data};
    die "Job requires a submitted Work candidate from the preceding visit\n"
        unless $data->{work} && $prior && $source->{state} eq 'applied'
            && $source->{sequence}+1 == $data->{sequence}
            && ($prior->{task}//'') eq $data->{work}{id}
            && ($prior->{candidate_transition}//'') eq $incoming->{name}
            && $candidate =~ /\A(?:[a-f0-9]{40}|[a-f0-9]{64})\z/
            && ($prior->{result}{refs}{candidate}//'') eq $candidate
            && ($prior->{workspace_revision}//'') eq $candidate;
    return {%{$stage->{job}},source_action=>$source->{id}};
}

sub result {
    my ($dir,$receipt) = @_;
    ServitorRunner::publish($dir,'job.json',$receipt);
    return {outcome=>$receipt->{state} eq 'finished' ? 'reported' : 'incomplete',
        refs=>{job_result=>JSON::PP->new->canonical->encode($receipt)}};
}

sub stale {
    my ($dir) = @_;
    my $receipt = ServitorRunner::read_record("$dir/job.json") or die "Missing job receipt\n";
    return result($dir,{%$receipt,state=>'stale'});
}

sub matches {
    my ($dir,$candidate) = @_;
    return GitWorkspace::working_tree('.',$dir) eq GitWorkspace::git('rev-parse',"$candidate^{tree}");
}

sub run {
    my ($request) = @_;
    my $dir = $request->{workspace_gate} or die "Job needs a task workspace\n";
    my $job = $request->{job};
    my $candidate = $request->{refs}{candidate};
    my $receipt = {id=>$request->{launch_id},source_action=>$job->{source_action},candidate=>$candidate,
        resource=>$job->{resource},stage=>$request->{visit},state=>'waiting',
        map { $_=>$request->{$_} } grep { defined $request->{$_} }
            qw(instance sequence task authorization_id shadow_authorization_id)};
    ServitorRunner::publish($dir,'job.json',$receipt);
    make_path("$Runs::dir/resources");
    open my $slot,'>>',"$Runs::dir/resources/build-test.lock" or die "Build slot: $!\n";
    until (flock($slot,LOCK_EX|LOCK_NB)) {
        die "Build slot: $!\n" unless $!{EWOULDBLOCK};
        return result($dir,{%$receipt,state=>'cancelled'}) if -f "$dir/cancel.json";
        sleep .1;
    }
    return result($dir,{%$receipt,state=>'stale'})
        unless ($job->{revision}//'') eq $candidate && matches($dir,$candidate);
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
    my $details = execute($dir,\@argv);
    $details->{state} = 'stale' if $details->{state} eq 'finished' && !matches($dir,$candidate);
    return result($dir,{%$receipt,%$details});
}

# The supervisor owns the slot until the foreground command settles. Keep only
# a bounded output tail while hashing every byte, including binary output.
sub execute {
    my ($dir,$argv) = @_;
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
    my ($tail,$size,$stop,$status) = ('',0);
    while (!defined $status) {
        if (-f "$dir/cancel.json") {
            $stop //= clock_gettime(CLOCK_MONOTONIC);
            my $signal = clock_gettime(CLOCK_MONOTONIC)-$stop < 1 ? 'TERM' : 'KILL';
            kill $signal,-$pid;
        }
        if ($output->count) {
            if ($output->can_read(.05)) {
                my $n = sysread($read,my $bytes,16384);
                die "Read job: $!\n" unless defined $n;
                $output->remove($read) unless $n;
                $size += $n;
                $sha->add($bytes);
                $tail .= $bytes;
                $tail = substr($tail,-8192) if length($tail)>8192;
            }
        } else { sleep .05 }
        # Keep the group leader unreaped while a descendant still holds the
        # pipe. This keeps its process group addressable for cancellation.
        next if $output->count;
        my $ended = waitpid($pid,WNOHANG);
        die "Lost job process\n" if $ended < 0;
        $status = $? if $ended == $pid;
    }
    my $error = do { local $/; <$errors> };
    return {state=>'unavailable',error=>"$error"} if length($error // '');
    return {state=>defined($stop) ? 'cancelled' : ($status & 127) ? 'interrupted' : 'finished',
        ($status & 127 ? (signal=>$status & 127) : (exit_status=>$status >> 8)),
        output_bytes=>$size,output_sha256=>$sha->hexdigest,output_tail=>decode('UTF-8',$tail)};
}
1;
