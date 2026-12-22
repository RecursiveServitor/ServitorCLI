package AdmissionWait;
use strict;
use warnings;
use File::Basename qw(dirname);
use POSIX ();
my $lib = dirname(__FILE__);
use Cwd qw(getcwd);
use JSON::PP;
use Digest::SHA;
use MIME::Base64 qw(decode_base64);
use Runs ();
use StateDB ();

{
    package AdmissionWait::Error;
    use overload '""' => sub { $_[0]{message} }, fallback => 1;
    sub new {
        my ($class, $code, $message) = @_;
        $message .= "\n" unless $message =~ /\n\z/;
        return bless { code => $code, message => $message }, $class;
    }
}
{
    package AdmissionWait::DispatchGuard;
    sub DESTROY {
        my ($self) = @_;
        my $fh = delete $self->{fh} or return;
        print {$fh} "Admission dispatch exited ($?)\n";
        close $fh;
    }
}
sub missing { die AdmissionWait::Error->new('missing', $_[0]) }
sub conflict { die AdmissionWait::Error->new('conflict', $_[0]) }

# Only restore scheduler context. Provider credentials and ordinary process
# environment come from the resuming caller.
my @context = map { "SERVITOR_$_" } qw(
    RUN_ID RECORDER CALLER_PROMPT CALLER_MANIFEST WORKER FALLBACK BUILTIN_PROVIDERS
    USAGE_PROJECT PROVIDER_WORKSPACE PROVIDER_PROJECT WORKSPACE_GATE CONTROL_PROJECT
    GENERATION COUNTDOWN EXECUTOR_REQUEST EXECUTOR_SCOPE EXECUTOR_ROUTE SHADOW_AUTHORIZATION_ID AUTHORIZATION_ID
    AFTER_JOB JOB_ID JOB_RESOURCE RECOVERY CLI READ_ONLY
);
sub quote { Runs::quote_sql($_[0]) }
sub stamp {
    my ($path) = @_;
    my @s = lstat($path);
    conflict("Missing admission directory\n") unless @s && -d _;
    return "$s[0]:$s[1]";
}

# Bind the checkpoint to exactly the files the provider stage consumes.
# Optional controls must not disappear or appear while suspended.
sub fingerprint {
    my ($dir) = @_;
    my $sha = Digest::SHA->new(256);
    for my $name (qw(prompt manifest footer structured result-contract guard plan dispatch)) {
        my $file = "$dir/$name";
        next unless -e $file;
        conflict("Invalid admission input\n") unless -f $file && !-l $file;
        open my $fh,'<:raw',$file or die "Cannot open admission input: $!";
        $sha->add($name,Digest::SHA->new(256)->addfile($fh)->digest);
    }
    return $sha->hexdigest;
}

# The controller attaches one canonical, single-line JSON visit. Work from
# the frozen input, including on an older parked launch. Neither the saved
# prompt nor the manifest, dispatch or controller request is rewritten.
sub catalog_renderer {
    my ($launch,$attempt) = @_;
    my $path = $ENV{SERVITOR_EXECUTOR_REQUEST} // return;
    return unless $ENV{SERVITOR_AUTHORIZATION_ID} && !$ENV{SERVITOR_RECOVERY}
        && $path =~ m{/launches/\Q$launch\E/request\.json\z};
    my $dir = dirname($ENV{SERVITOR_CALLER_PROMPT});
    my $profile = -f "$dir/plan";
    $path =~ s{/request\.json\z}{/visit.json} if $profile;
    open my $fh,'<:raw',"$dir/input" or die "Open attempt input: $!\n";
    my $input = do { local $/; <$fh> };
    my $header = "\n\n[File: $path]\n";
    # The controller manifest has literal roles and instructions, then
    # one file. A matching header in role text or failure evidence is data.
    open my $manifest,'<:raw',"$dir/manifest" or die "Open visit manifest: $!\n";
    my $offset = 0;
    my $file;
    while (<$manifest>) {
        chomp;
        next if $_ eq 'format 2';
        if (/^literal (.*)$/) { $offset += length decode_base64($1); next }
        $file = decode_base64($1) if /^file (.*)$/;
        last;
    }
    die "Missing workflow visit in attempt input\n" unless defined($file) && $file eq $path
        && substr($input,$offset,length $header) eq $header;
    $offset += length $header;
    my $end = index($input,"\n",$offset);
    die "Missing workflow visit boundary\n" if $end < 0;
    my $visit = decode_json(substr($input,$offset,$end-$offset));
    return unless $visit->{workflow_catalog};
    die "Workflow catalog launch mismatch\n" unless ($visit->{launch_id}//'') eq $launch;
    my $json = JSON::PP->new->canonical->utf8;
    return sub {
        my ($grant,$route) = @_;
        die "Workflow catalog Run mismatch\n" unless $grant
            && ($visit->{authorization_id}//'') eq $grant->{authorization_id}
            && ($visit->{workflow_catalog}{run}{authorization_id}//'') eq $grant->{authorization_id};
        $visit->{workflow_catalog}{run} = $grant->{balance};
        substr($input,$offset,$end-$offset) = $json->encode($visit);
        open my $out,'>:raw',"$dir/input" or die "Open attempt input: $!\n";
        print {$out} $input or die "Write attempt input: $!\n";
        close $out or die "Close attempt input: $!\n";
        # Profile prompts expose the profile name. Only the adapter's
        # context receives the selected route, never the alternative plan.
        if ($profile) {
            delete $visit->{executor_profile};
            $visit->{executor_route} = $route;
        }
        open my $ctx,'>:raw',"$dir/request-$attempt.json" or die "Open attempt context: $!\n";
        print {$ctx} $json->encode($visit) or die "Write attempt context: $!\n";
        close $ctx or die "Close attempt context: $!\n";
    };
}

# Every transition checks ownership in the same transaction as the write.
# No stale runner can spend after a takeover or a branch stop.
sub change {
    my ($run,$state,$detail,$pid,$identity,$condition,$extra) = @_;
    my $id = quote($run);
    my $fields = join ',',map { quote($_) } ($state,$detail,$pid,$identity);
    Runs::query(0,"BEGIN IMMEDIATE;
        CREATE TEMP TABLE ownership(ok INTEGER CONSTRAINT stale_admission CHECK(ok=1));
        UPDATE runs SET (state,detail,pid,identity)=($fields),updated=unixepoch()
            WHERE id=$id AND NOT EXISTS(SELECT 1 FROM stopped WHERE run=$id) AND ($condition);
        INSERT INTO ownership VALUES(changes());
        INSERT INTO events SELECT id,updated,state,detail FROM runs WHERE id=$id;
        $extra
        COMMIT;");
}
sub owner {
    my ($pid,$identity) = @_;
    return 'pid='.quote($pid).' AND identity='.quote($identity);
}
sub prepare {
    my ($root,$entry,$pid,@cursor) = @_;
    my $run = $ENV{SERVITOR_RUN_ID};
    my $identity = Runs::identity($pid) or die "Missing scheduler owner\n";
    my %env = map { $_=>$ENV{$_} } grep { defined $ENV{$_} } @context;
    my $dir = $env{SERVITOR_CALLER_PROMPT} =~ s{/prompt\z}{}r;
    my ($plan,$instance);
    if (-f "$dir/plan") {
        open my $fh,'<:raw',"$dir/plan" or die $!;
        $plan = decode_json(do { local $/; <$fh> });
        open my $dispatch,'<:raw',"$dir/dispatch" or die $!;
        $instance = decode_json(do { local $/; <$dispatch> })->{instance};
    }
    my $payload = encode_json({cwd=>getcwd(),stamp=>stamp('.'),env=>\%env,
        ($plan ? (plan=>$plan,instance=>$instance) : ()),
        fingerprint=>fingerprint($dir),cursor=>\@cursor});
    my $values = join ',',map { quote($_) } ($run,$entry,$root,$payload);
    change($run,'admitting',$entry,$pid,$identity,owner($pid,$identity),
        "INSERT INTO admission_checkpoints VALUES($values)
         ON CONFLICT(run) DO UPDATE SET entry=excluded.entry,payload=excluded.payload;");
}
sub decide {
    my ($run,$entry,$pid,$blocked,$sql,$grant) = @_;
    my $identity = Runs::identity($pid) or die "Missing scheduler owner\n";
    my $id = quote($run);
    # A missing or mismatched launch link must never turn a measured
    # checkpoint into an ordinary launch. Only the ledger can grant entry.
    my $binding = quote($grant ? $grant->{authorization_id} : undef);
    my $check = owner($pid,$identity)." AND state='admitting' AND EXISTS(
        SELECT 1 FROM admission_checkpoints WHERE run=$id AND entry=".quote($entry)."
        AND json_extract(payload,'\$.env.SERVITOR_AUTHORIZATION_ID') IS $binding)";
    if ($blocked) {
        change($run,'admission_wait',"$entry $blocked",undef,undef,$check,$sql);
    } else {
        change($run,'admitted',$entry,$pid,$identity,$check,
            "$sql; DELETE FROM admission_checkpoints WHERE run=$id;");
    }
}
sub resume {
    my ($root,$entry,$controller_run) = @_;
    missing("No matching admission checkpoint\n") unless -f $Runs::db;
    my $tables = StateDB::query($Runs::db,
        "SELECT name FROM sqlite_master WHERE type='table' AND name IN ('admission_checkpoints','runs','run_resources')",
        1);
    missing("No matching admission checkpoint\n") unless @$tables == 3;
    my $key = quote($entry);
    my $project = quote($root);
    my $row = StateDB::query($Runs::db,
        "SELECT c.run,c.payload,r.pid,r.identity,r.state,x.workdir,x.stamp
        FROM admission_checkpoints c JOIN runs r ON r.id=c.run JOIN run_resources x ON x.run=c.run
        WHERE c.project=$project AND c.entry=$key", 1)->[0]
        or missing("No matching admission checkpoint\n");
    my $condition = "state='admission_wait'";
    if ($row->{state} eq 'admitting') {
        conflict("Admission still active\n")
            if length($row->{identity} // '') && Runs::identity($row->{pid}) eq $row->{identity};
        $condition = "state='admitting' AND ".owner(@$row{qw(pid identity)});
    } elsif ($row->{state} ne 'admission_wait') {
        conflict("Admission checkpoint is not waiting (state: $row->{state})\n");
    }
    my $data = decode_json($row->{payload});
    die "Corrupt admission checkpoint\n" unless ref($data) eq 'HASH';
    conflict("Controller admission must resume through its action\n")
        if ref($data->{env}) eq 'HASH' && $data->{env}{SERVITOR_EXECUTOR_REQUEST} && !$controller_run;
    conflict("Wrong controller launch\n") if $controller_run && $controller_run ne $row->{run};
    my $dir = $row->{workdir};
    conflict("Admission directory changed\n") unless stamp($dir) eq $row->{stamp}
        && ref($data->{env}) eq 'HASH'
        && defined($data->{env}{SERVITOR_CALLER_PROMPT})
        && $data->{env}{SERVITOR_CALLER_PROMPT} eq "$dir/prompt"
        && -f "$dir/prompt" && -f "$dir/manifest" && -f "$dir/footer";
    conflict("Admission inputs changed\n") unless defined($data->{fingerprint})
        && fingerprint($dir) eq $data->{fingerprint};
    conflict("Missing scheduler workspace\n") unless defined($data->{cwd}) && chdir $data->{cwd};
    conflict("Scheduler workspace changed\n") unless defined($data->{stamp}) && stamp('.') eq $data->{stamp};
    my $identity = Runs::identity($$) or die "Missing continuation owner\n";
    my $id = quote($row->{run});
    my $fields = join ',', map { quote($_) } ('admitting', $entry, $$, $identity);
    my $claimed = StateDB::query($Runs::db, "BEGIN IMMEDIATE;
        UPDATE runs SET (state,detail,pid,identity)=($fields),updated=unixepoch()
            WHERE id=$id AND NOT EXISTS(SELECT 1 FROM stopped WHERE run=$id)
              AND ($condition)
              AND EXISTS(SELECT 1 FROM admission_checkpoints WHERE entry=$key AND run=runs.id);
        INSERT INTO events SELECT id,updated,state,detail FROM runs WHERE id=$id AND changes()>0;
        SELECT changes() AS claimed;
        COMMIT;", 0)->[0]{claimed} // 0;
    conflict("Admission checkpoint is no longer resumable\n") unless $claimed;
    delete @ENV{@context};
    $ENV{$_} = $data->{env}{$_} for keys %{$data->{env}};
    $ENV{PWD} = $data->{cwd};
    exec '/bin/sh',"$lib/resume-admission",$dir,@{$data->{cursor}};
    die "Cannot start admission continuation: $!";
}

# Wait only for takeover. The close-on-exec pipe is closed before the shell
# can enter a provider. Neither controller lock travels into the worker.
sub dispatch {
    my ($root,$entry,$run,$log,@locks) = @_;
    pipe(my $reader,my $writer) or die "Admission pipe: $!";
    my $pid = fork // die "Admission fork: $!";
    if (!$pid) {
        close $reader;
        close $_ for grep { defined } @locks;
        my $guard = bless { fh => $writer }, 'AdmissionWait::DispatchGuard';
        eval {
            POSIX::setsid() >= 0 or die "Admission session: $!";
            open STDIN,'<','/dev/null' or die $!;
            open STDOUT,'>>',$log or die $!;
            open STDERR,'>&',\*STDOUT or die $!;
            resume($root,$entry,$run);
        };
        delete $guard->{fh};
        print {$writer} $@;
        close $writer;
        POSIX::_exit(1);
    }
    close $writer;
    local $/;
    my $error = <$reader>;
    die $error if length($error // '');
}
1;
