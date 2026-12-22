package Authorization;
use strict;
use warnings;
use File::Basename qw(dirname);
use JSON::PP;
use Runs;
use Fcntl qw(LOCK_EX);
use RunAccounting ();
use RunGrants ();
use StateDB;
use ProjectScope;
use Digest::SHA qw(sha256_hex);
use ProviderAdapter;

my $json = JSON::PP->new->canonical->ascii;
my $uuid_pattern = qr/[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}/;
my %next = (create=>'active',pause=>'paused',resume=>'active',close=>'closed');

# One append per operator action. The creation row holds the immutable source.
# The shared scheduler database may predate this ledger or have no launches.
my $schema = <<'SQL';
CREATE TABLE IF NOT EXISTS authorization_events(
    project TEXT NOT NULL, authorization_id TEXT NOT NULL,
    revision INTEGER NOT NULL CHECK(revision > 0),
    operation_id TEXT NOT NULL, action TEXT NOT NULL,
    state TEXT NOT NULL CHECK(state IN ('active','paused','closed')),
    at INTEGER NOT NULL, source TEXT, provider_root TEXT,
    allocations TEXT NOT NULL DEFAULT '[]',
    PRIMARY KEY(project,authorization_id,revision),
    UNIQUE(project,operation_id),
    CHECK((revision=1 AND action='create' AND source IS NOT NULL AND provider_root IS NOT NULL)
       OR (revision>1 AND action IN ('pause','resume','close','increase') AND source IS NULL AND provider_root IS NULL))
);
CREATE INDEX IF NOT EXISTS authorization_by_id ON authorization_events(authorization_id,revision);
SQL

sub quote { Runs::quote_sql($_[0]) }
sub project {
    my $scope = ProjectScope::key();
    # A running web server can outlive a change of Git identity in its cwd.
    exit 77 if $ENV{SERVITOR_API_ERRORS} && defined $ENV{SERVITOR_API_PROJECT}
        && sha256_hex($scope) ne $ENV{SERVITOR_API_PROJECT};
    return quote($scope);
}
sub exists_ledger {
    return -f $Runs::db && @{StateDB::query($Runs::db,
        "SELECT 1 FROM sqlite_master WHERE name='authorization_events'",1)};
}
sub has_allocations {
    return scalar @{StateDB::query($Runs::db,
        "SELECT 1 FROM pragma_table_info('authorization_events') WHERE name='allocations'",1)};
}

# R1 constrained the action names. Rebuild only old ledgers, with a
# second check under the lock for racing first writes.
sub upgrade_ledger {
    return unless exists_ledger() && !has_allocations();
    open my $lock,'>>',"$Runs::dir/authorization-upgrade.lock" or die $!;
    flock $lock,LOCK_EX or die $!;
    return if has_allocations();
    StateDB::transaction($Runs::db,
        "ALTER TABLE authorization_events RENAME TO old_authorization_events;
         $schema
         INSERT INTO authorization_events SELECT *, '[]' FROM old_authorization_events ORDER BY rowid;
         DROP TABLE old_authorization_events;");
}

sub balance {
    my ($id) = @_;
    my $key = valid_id($id);
    RunAccounting::request_error("Unknown authorization\n",44) unless exists_ledger();
    my $row = RunAccounting::balance(project(),$key);
    RunAccounting::apply_mode($row,mode($id));
    return [{%$row,authorization_id=>$id}];
}

sub valid_id {
    RunAccounting::request_error("Expected authorization UUID\n") unless defined($_[0]) && $_[0] =~ /\A$uuid_pattern\z/;
    return quote($_[0]);
}
sub operation {
    my ($id) = @_;
    RunAccounting::request_error("Expected operation_id\n") unless defined($id) && !ref($id)
        && $id =~ /\A[A-Za-z0-9][A-Za-z0-9_.:-]{0,127}\z/;
    return quote($id);
}

sub select_rows {
    my ($project,$where,$current) = @_;
    my $delta = $current ? 'e.allocations' : "'[]'";
    return "SELECT e.authorization_id,e.operation_id,e.revision,e.action,e.state,e.at,$delta AS allocations,
            first.at AS created_at,first.source,first.provider_root
        FROM authorization_events e JOIN authorization_events first
          ON first.project=e.project AND first.authorization_id=e.authorization_id AND first.revision=1
        WHERE e.project=$project AND $where ORDER BY first.rowid,e.revision;";
}
sub receipts {
    my ($rows) = @_;
    for my $row (@$rows) {
        $row->{source} = decode_json($row->{source});
        $row->{allocations} = decode_json($row->{allocations});
        delete $row->{allocations} unless @{$row->{allocations}};
        RunAccounting::apply_mode($row,delete($row->{source}{mode}) // 'shadow');
    }
    return $rows;
}
sub inspect {
    my ($action,$id) = @_;
    my $where = $action eq 'list' ? '1' : 'e.authorization_id='.valid_id($id);
    $where .= ' AND NOT EXISTS (SELECT 1 FROM authorization_events newer
        WHERE newer.project=e.project AND newer.authorization_id=e.authorization_id
          AND newer.revision>e.revision)' unless $action eq 'history';
    my $rows = [];
    if (exists_ledger()) {
        my $current = has_allocations();
        $rows = StateDB::query($Runs::db,select_rows(project(),$where,$current),1);
        $rows = StateDB::query($Runs::db,select_rows(project(),$where,1),1)
            if !$current && has_allocations();
    }
    RunAccounting::request_error("Unknown authorization\n",44) if !@$rows && $action ne 'list';
    return receipts($rows);
}

# Mode is part of the immutable creation payload. Existing records are
# observational forever. A transport field cannot upgrade or downgrade a Run.
sub mode {
    my ($id) = @_;
    my $key = valid_id($id);
    my $row = exists_ledger() && StateDB::query($Runs::db,
        "SELECT source FROM authorization_events WHERE project=".project()."
         AND authorization_id=$key AND revision=1",1)->[0];
    RunAccounting::request_error("Unknown authorization\n",44) unless $row;
    return decode_json($row->{source})->{mode} // 'shadow';
}

sub binding_id {
    my ($input) = @_;
    return $input->{authorization_id} // $input->{shadow_authorization_id};
}
sub fields {
    my ($input) = @_;
    return map { $_=>$input->{$_} } grep { defined $input->{$_} } qw(authorization_id shadow_authorization_id);
}
sub check_binding {
    my ($measured,$shadow) = @_;
    die "Conflicting authorization modes\n" if defined $measured && defined $shadow;
    my $id = $measured // $shadow;
    return unless defined $id;
    die "Wrong authorization mode\n" if mode($id) ne (defined $measured ? 'measured' : 'shadow');
    return $id;
}
sub binding_args {
    my ($id) = @_;
    return () unless defined $id;
    return (mode($id) eq 'measured' ? '--authorization-id' : '--shadow-authorization-id',$id);
}

# Project the existing neutral foreign key without changing the historical
# wire name on shadow instances or introducing a lookup per workflow row.
sub project_bindings {
    my ($rows) = @_;
    my @bound = grep { defined $_->{shadow_authorization_id} } @$rows;
    return unless @bound && exists_ledger();
    my %ids = map { $_->{shadow_authorization_id}=>1 } @bound;
    my @keys = map { valid_id($_) } keys %ids;
    my %measured;
    while (@keys) {
        my $batch = join ',',splice(@keys,0,500);
        my $matches = StateDB::query($Runs::db,
            "SELECT authorization_id FROM authorization_events WHERE revision=1 AND authorization_id IN ($batch)
             AND json_extract(source,'\$.mode')='measured'",1);
        $measured{$_->{authorization_id}} = 1 for @$matches;
    }
    for my $row (@bound) {
        $row->{authorization_id} = delete $row->{shadow_authorization_id}
            if $measured{$row->{shadow_authorization_id}};
    }
}

sub has_launches {
    return -f $Runs::db && @{StateDB::query($Runs::db,
        "SELECT 1 FROM sqlite_master WHERE name='launch_attribution'",1)};
}

sub launch_binding {
    my ($parent,$attempt,$measured,$shadow) = @_;
    my $explicit = check_binding($measured,$shadow);
    my %ids;
    $ids{$explicit}=1 if defined $explicit;
    if ((length($parent) || length($attempt)) && has_launches()) {
        my $rows = StateDB::query($Runs::db,
            "SELECT authorization_id FROM launch_attribution WHERE run_id=".quote($parent).
            " OR run_id=(SELECT run_id FROM provider_attempts WHERE attempt_id=".quote($attempt).")",1);
        $ids{$_->{authorization_id}}=1 for @$rows;
    }
    die "Conflicting launch attribution\n" if keys(%ids)>1;
    return '' unless keys %ids;
    my ($id) = keys %ids;
    return mode($id).":".$id;
}

sub launches {
    my ($id) = @_;
    my $key = valid_id($id);
    mode($id);
    return [] unless has_launches();
    my %tables = map { $_->{name}=>1 } @{StateDB::query($Runs::db,
        "SELECT name FROM sqlite_master WHERE name IN ('resource_usage','resource_refusals','admission_checkpoints','run_executor_routes','attempt_executor_routes','quota_reports')",1)};
    my $metered = $tables{resource_usage};
    my $fields = $metered ? ',u.resource,u.state AS usage_state,u.metrics' : '';
    my $join = $metered ? 'LEFT JOIN resource_usage u ON u.attempt=a.attempt_id AND u.run=l.run_id' : '';
    $fields .= ',(SELECT report FROM quota_reports WHERE attempt=a.attempt_id) AS quota' if $tables{quota_reports};
    if ($tables{run_executor_routes}) {
        $join .= ' LEFT JOIN run_executor_routes er ON er.run_id=l.run_id';
        if ($tables{attempt_executor_routes}) {
            $join .= ' LEFT JOIN attempt_executor_routes ar ON ar.attempt_id=a.attempt_id';
            $fields .= ',coalesce(ar.route,er.route) AS executor_route';
        } else {
            $fields .= ',er.route AS executor_route';
        }
    }
    # Only the checkpoint still held by this launch describes a current wait.
    # A withheld fallback must not be presented as a paid attempt.
    if ($tables{resource_refusals} && $tables{admission_checkpoints}) {
        $join .= " LEFT JOIN admission_checkpoints c ON c.run=r.id AND r.state='admission_wait'
                   LEFT JOIN resource_refusals f ON f.entry=c.entry AND f.run=c.run";
        $fields .= ",CASE WHEN f.entry IS NOT NULL THEN json_object('entry',f.entry,
            'provider',f.provider,'resource',nullif(f.resource,''),'reasons',json(f.reasons),
            'controller',json_extract(c.payload,'\$.env.SERVITOR_EXECUTOR_REQUEST') IS NOT NULL) END AS wait";
    }
    my $rows = StateDB::query($Runs::db,
        "SELECT l.authorization_id AS shadow_authorization_id,l.run_id AS launch_id,r.parent,r.state,
                a.attempt_id,a.provider,a.started_at,a.ended_at,a.exit_status$fields
         FROM launch_attribution l JOIN runs r ON r.id=l.run_id
         LEFT JOIN provider_attempts a ON a.run_id=l.run_id $join
         WHERE l.authorization_id=$key ORDER BY r.rowid,a.rowid",1);
    project_bindings($rows);
    for my $row (@$rows) {
        $row->{metrics} = decode_json($row->{metrics}) if defined $row->{metrics};
        if (defined $row->{quota}) { $row->{quota} = decode_json($row->{quota}) }
        else { delete $row->{quota} }
        if (defined $row->{executor_route}) { $row->{executor_route} = decode_json($row->{executor_route}) }
        else { delete $row->{executor_route} }
        if (defined $row->{wait}) { $row->{wait} = decode_json($row->{wait}) }
        else { delete $row->{wait} }
    }
    return $rows;
}

# The submission and scheduler ledgers can commit independently. Name the
# creation operation from the submission key and pin the original request,
# so a lost acknowledgement cannot broaden a grant or create a second Run.
sub submission_operation {
    my ($kind,$key) = @_;
    return "submission.$kind.".sha256_hex($json->encode($key));
}

# The creation event survives a crash before the workflow start receipt.
sub submission_source {
    my ($kind,$key) = @_;
    return unless exists_ledger();
    my $op = operation(submission_operation($kind,$key));
    my $row = StateDB::query($Runs::db,
        "SELECT source FROM authorization_events WHERE project=".project()." AND operation_id=$op",1)->[0];
    return $row ? decode_json($row->{source}) : undef;
}

sub bind_submission {
    my ($kind,$input,$existing) = @_;
    if (defined binding_id($input)) {
        RunAccounting::request_error("Cannot override a bound Run\n") if exists $input->{run_overrides};
        return;
    }
    my $digest = sha256_hex($json->encode($input));
    if ($existing) {
        # Only restore an implicit binding for the identical submission.
        # Legacy unbound receipts stay unbound after project opt-in.
        my $id = binding_id($existing);
        my $saved = defined $id ? inspect('show',$id)->[0]{source}{submission} : undef;
        if (defined $saved) {
            RunAccounting::request_error("Submission differs from the original Run request\n",73)
                unless $saved eq $digest;
            $input->{authorization_id} = $id;
        } elsif (exists $input->{run_overrides}) {
            RunAccounting::request_error("Cannot override a recorded submission\n",49);
        }
        return;
    }
    my ($key,$objective) = $kind eq 'brief' ? @$input{qw(id brief)} : @$input{qw(operation_id text)};
    my $request = {mode=>'measured',objective=>$objective,
        operation_id=>submission_operation($kind,$key)};
    $request->{spec} = $input->{spec} if $kind eq 'composer' && defined $input->{spec};
    $request->{spec} = "telos:spec:$input->{spec_id}:$input->{expected_revision}" if defined $input->{spec_id};
    $request->{run_overrides} = $input->{run_overrides} if exists $input->{run_overrides};
    my $receipt = create($request,$digest);
    $input->{authorization_id} = $receipt->[0]{authorization_id} if $receipt;
}

sub create {
    my ($request,$submission) = @_;
    RunAccounting::request_error("Expected a JSON object\n") unless ref($request) eq 'HASH';
    for (keys %$request) {
        RunAccounting::request_error("Unknown creation field: $_\n") unless /\A(?:operation_id|objective|spec|allocations|mode|run_overrides)\z/;
    }
    RunAccounting::request_error("Expected operation_id string\n") unless $json->encode($request->{operation_id}) =~ /^"/;
    my $op = operation($request->{operation_id});
    my $source = {};
    if (exists $request->{objective}) {
        my $text = $request->{objective};
        RunAccounting::request_error("Expected nonempty objective text\n") unless defined($text) && !ref($text)
            && $json->encode($text) =~ /^"/ && $text =~ /\S/ && index($text,"\0") < 0;
        $source->{objective} = $text;
    }
    my $project = project();
    my $prior = exists_ledger() && StateDB::query($Runs::db,
        "SELECT * FROM authorization_events WHERE project=$project AND operation_id=$op",1)->[0];
    if (exists $request->{mode}) {
        RunAccounting::request_error("Expected mode measured or shadow\n") unless ($request->{mode}//'') =~ /\A(?:measured|shadow)\z/;
        $source->{mode} = 'measured' if $request->{mode} eq 'measured';
    }
    my $root = ProviderAdapter::project_root();
    my $delta = exists $request->{allocations} ? RunAccounting::allocations($request->{allocations}) : [];
    if (exists $request->{run_overrides}) {
        RunAccounting::request_error("Run overrides require measured mode without allocations\n")
            unless $source->{mode} && !@$delta;
        $source->{run_overrides} = $request->{run_overrides};
    }
    $source->{submission} = $submission if $submission;
    if ($source->{mode} && !@$delta) {
        if ($prior) {
            # Replay against the recorded resolution even if the project
            # configuration has since changed, disappeared or become invalid.
            my $saved = decode_json($prior->{source} // '{}');
            if (exists $saved->{grants}) {
                $source->{grants} = $saved->{grants};
                $delta = decode_json($prior->{allocations});
            }
        } else {
            my $plan = eval { RunGrants::resolve($root,$request) };
            RunAccounting::request_error($@) if $@;
            return if $submission && !$plan;
            if ($plan) {
                $source->{grants} = $plan->{grants};
                $delta = $plan->{allocations};
            }
        }
    }
    if (exists $request->{spec}) {
        my $ref = $request->{spec};
        RunAccounting::request_error("Expected telos:spec:UUID:REVISION\n") unless defined($ref) && !ref($ref)
            && $ref =~ /\Atelos:spec:($uuid_pattern):([1-9][0-9]{0,17})\z/;
        my ($id,$rev) = ($1,$2);
        # A replay returns its original receipt even after Telos advances.
        unless ($prior) {
            my ($body,$ok,$status);
            {
                local $ENV{SERVITOR_API_ERRORS} = 1;
                open my $pipe,'-|',dirname(__FILE__)."/../telos",qw(spec show --id),$id,'--revision',$rev or die $!;
                local $/;
                $body = <$pipe>;
                $ok = close $pipe;
                $status = $? >> 8;
            }
            unless ($ok) {
                exit 75 if $status == 75;
                RunAccounting::request_error("Spec revision unavailable in this project\n",44) if $status == 44;
                die "Spec revision unavailable in this project\n";
            }
            my $spec = decode_json($body);
            die "Spec revision mismatch\n" unless $spec->{id} eq $id && $spec->{revision} == $rev;
        }
        $source->{spec} = $ref;
    }
    RunAccounting::request_error("Provide an objective or a pinned Spec\n") unless exists $source->{objective} || exists $source->{spec};
    open my $fh,'<','/proc/sys/kernel/random/uuid' or die $!;
    chomp(my $uuid = <$fh>);
    my $id = valid_id($uuid);
    my $data = quote($json->encode($source));
    return append_event($project,$op,'create',$id,1,$data,"source=$data",$delta,$root);
}

sub transition {
    my ($action,$authorization,$expected,$operation,$delta) = @_;
    my $id = valid_id($authorization);
    my $op = operation($operation);
    RunAccounting::request_error("Expected a positive revision\n") unless defined($expected) && $expected =~ /\A[1-9][0-9]{0,17}\z/;
    my $revision = $expected+1;
    return append_event(project(),$op,$action,$id,$revision,'NULL',
        "authorization_id=$id AND revision=$revision",$delta);
}

sub append_event {
    my ($project,$op,$action,$id,$revision,$source,$same,$delta,$provider_root) = @_;
    my $root = $action eq 'create' ? quote($provider_root) : 'NULL';
    my $lock = RunAccounting::usage_lock();
    upgrade_ledger();
    my $grants = quote($json->encode($delta // []));
    $same .= " AND allocations=$grants";
    my $run = "project=$project AND authorization_id=$id";
    my $target = $action eq 'increase'
        ? "(SELECT state FROM authorization_events WHERE $run AND revision=$revision-1)"
        : quote($next{$action} // die "Unknown authorization action\n");
    my $key = "project=$project AND operation_id=$op";
    my $fresh = "NOT EXISTS(SELECT 1 FROM authorization_events WHERE $key)";
    my $sql = $schema . StateDB::guard('authorization_operation_conflict',
        "$fresh OR EXISTS(SELECT 1 FROM authorization_events WHERE $key AND action='$action' AND $same)");
    if ($action ne 'create') {
        $sql .= StateDB::guard('authorization_missing',"EXISTS(SELECT 1 FROM authorization_events WHERE $run)");
        my $allowed = ($action eq 'close' || $action eq 'increase') ? "state IN ('active','paused')"
            : $action eq 'pause' ? "state='active'" : "state='paused'";
        $sql .= StateDB::guard('authorization_revision_conflict',
            "NOT ($fresh) OR EXISTS(SELECT 1 FROM authorization_events WHERE $run
             AND revision=$revision-1 AND $allowed)
             AND NOT EXISTS(SELECT 1 FROM authorization_events WHERE $run AND revision>=$revision)");
    }
    $sql .= "INSERT INTO authorization_events(project,authorization_id,revision,operation_id,action,state,at,source,provider_root,allocations)
        SELECT $project,$id,$revision,$op,'$action',$target,unixepoch(),$source,$root,$grants WHERE $fresh;";
    $sql .= select_rows($project,"e.operation_id=$op",1);
    my $rows = eval { StateDB::transaction($Runs::db,$sql) };
    if (my $err = $@) {
        if ($err =~ /CHECK constraint failed: authorization_(missing|operation_conflict|revision_conflict)\b/) {
            my $code = $1 eq 'missing' ? 44 : $1 eq 'operation_conflict' ? 73 : 49;
            RunAccounting::request_error($err,$code);
        }
        die $err;
    }
    return receipts($rows);
}
1;
