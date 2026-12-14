package Authorization;
use strict;
use warnings;
use File::Path qw(make_path);
use File::Basename qw(dirname);
use JSON::PP;
use Runs;
use StateDB;
use ProjectScope;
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
    PRIMARY KEY(project,authorization_id,revision),
    UNIQUE(project,operation_id),
    CHECK((revision=1 AND action='create' AND source IS NOT NULL AND provider_root IS NOT NULL)
       OR (revision>1 AND action IN ('pause','resume','close') AND source IS NULL AND provider_root IS NULL))
);
SQL

sub quote { Runs::quote_sql($_[0]) }
sub project { quote(ProjectScope::key()) }
sub exists_ledger {
    return -f $Runs::db && @{StateDB::query($Runs::db,
        "SELECT 1 FROM sqlite_master WHERE name='authorization_events'",1)};
}
sub valid_id {
    die "Expected authorization UUID\n" unless defined($_[0]) && $_[0] =~ /\A$uuid_pattern\z/;
    return quote($_[0]);
}
sub operation {
    my ($id) = @_;
    die "Expected operation_id\n" unless defined($id) && !ref($id)
        && $id =~ /\A[A-Za-z0-9][A-Za-z0-9_.:-]{0,127}\z/;
    return quote($id);
}

sub select_rows {
    my ($project,$where) = @_;
    return "SELECT e.authorization_id,e.operation_id,e.revision,e.action,e.state,e.at,
            first.at AS created_at,first.source,first.provider_root
        FROM authorization_events e JOIN authorization_events first
          ON first.project=e.project AND first.authorization_id=e.authorization_id AND first.revision=1
        WHERE e.project=$project AND $where ORDER BY first.rowid,e.revision;";
}
sub receipts {
    my ($rows) = @_;
    for my $row (@$rows) {
        $row->{source} = decode_json($row->{source});
        $row->{spending_enabled} = JSON::PP::false;
    }
    return $rows;
}
sub inspect {
    my ($action,$id) = @_;
    my $where = $action eq 'list' ? '1' : 'e.authorization_id='.valid_id($id);
    $where .= ' AND NOT EXISTS (SELECT 1 FROM authorization_events newer
        WHERE newer.project=e.project AND newer.authorization_id=e.authorization_id
          AND newer.revision>e.revision)' unless $action eq 'history';
    my $rows = exists_ledger() ? StateDB::query($Runs::db,select_rows(project(),$where),1) : [];
    die "Unknown authorization\n" if !@$rows && $action ne 'list';
    return receipts($rows);
}

# Observational only. A matching ID never grants provider entry.
sub shadow_args {
    my ($id) = @_;
    return () unless defined $id;
    return ('--shadow-authorization-id',$id);
}
sub check_shadow {
    my ($id) = @_;
    return unless defined $id;
    my $key = valid_id($id);
    die "Unknown authorization\n" unless exists_ledger() && @{StateDB::query($Runs::db,
        "SELECT 1 FROM authorization_events WHERE project=".project()." AND authorization_id=$key AND revision=1",1)};
    return $id;
}

sub has_launches {
    return -f $Runs::db && @{StateDB::query($Runs::db,
        "SELECT 1 FROM sqlite_master WHERE name='launch_attribution'",1)};
}

sub launch_shadow {
    my ($explicit,$parent,$attempt) = @_;
    my %ids;
    $ids{$explicit}=1 if defined $explicit;
    if ((length($parent) || length($attempt)) && has_launches()) {
        my $rows = StateDB::query($Runs::db,
            "SELECT authorization_id FROM launch_attribution WHERE run_id=".quote($parent).
            " OR run_id=(SELECT run_id FROM provider_attempts WHERE attempt_id=".quote($attempt).")",1);
        $ids{$_->{authorization_id}}=1 for @$rows;
    }
    die "Conflicting launch attribution\n" if keys(%ids)>1;
    return check_shadow((keys %ids)[0]) // '';
}

sub launches {
    my ($id) = @_;
    my $key = valid_id($id);
    check_shadow($id);
    return [] unless has_launches();
    return StateDB::query($Runs::db,
        "SELECT l.authorization_id AS shadow_authorization_id,l.run_id AS launch_id,r.parent,r.state,
                a.attempt_id,a.provider,a.started_at,a.ended_at,a.exit_status
         FROM launch_attribution l JOIN runs r ON r.id=l.run_id
         LEFT JOIN provider_attempts a ON a.run_id=l.run_id
         WHERE l.authorization_id=$key ORDER BY r.rowid,a.rowid",1);
}

sub create {
    my ($request) = @_;
    die "Expected a JSON object\n" unless ref($request) eq 'HASH';
    for (keys %$request) {
        die "Unknown creation field: $_\n" unless /\A(?:operation_id|objective|spec)\z/;
    }
    die "Expected operation_id string\n" unless $json->encode($request->{operation_id}) =~ /^"/;
    my $op = operation($request->{operation_id});
    my $source = {};
    if (exists $request->{objective}) {
        my $text = $request->{objective};
        die "Expected nonempty objective text\n" unless defined($text) && !ref($text)
            && $json->encode($text) =~ /^"/ && $text =~ /\S/ && index($text,"\0") < 0;
        $source->{objective} = $text;
    }
    my $project = project();
    if (exists $request->{spec}) {
        my $ref = $request->{spec};
        die "Expected telos:spec:UUID:REVISION\n" unless defined($ref) && !ref($ref)
            && $ref =~ /\Atelos:spec:($uuid_pattern):([1-9][0-9]{0,17})\z/;
        my ($id,$rev) = ($1,$2);
        # A replay returns its original receipt even after Telos advances.
        my $prior = exists_ledger() && @{StateDB::query($Runs::db,
            "SELECT 1 FROM authorization_events WHERE project=$project AND operation_id=$op",1)};
        unless ($prior) {
            open my $pipe,'-|',dirname(__FILE__)."/../telos",qw(spec show --id),$id,'--revision',$rev or die $!;
            local $/;
            my $body = <$pipe>;
            close $pipe or die "Spec revision unavailable in this project\n";
            my $spec = decode_json($body);
            die "Spec revision mismatch\n" unless $spec->{id} eq $id && $spec->{revision} == $rev;
        }
        $source->{spec} = $ref;
    }
    die "Provide an objective or a pinned Spec\n" unless keys %$source;
    open my $fh,'<','/proc/sys/kernel/random/uuid' or die $!;
    chomp(my $uuid = <$fh>);
    my $id = valid_id($uuid);
    my $data = quote($json->encode($source));
    return append_event($project,$op,'create',$id,1,$data,"source=$data");
}

sub transition {
    my ($action,$authorization,$expected,$operation) = @_;
    my $id = valid_id($authorization);
    my $op = operation($operation);
    die "Expected a positive revision\n" unless defined($expected) && $expected =~ /\A[1-9][0-9]{0,17}\z/;
    my $revision = $expected+1;
    return append_event(project(),$op,$action,$id,$revision,'NULL',
        "authorization_id=$id AND revision=$revision");
}

sub append_event {
    my ($project,$op,$action,$id,$revision,$source,$same) = @_;
    my $root = $action eq 'create' ? quote(ProviderAdapter::project_root()) : 'NULL';
    my $target = $next{$action} or die "Unknown authorization action\n";
    my $key = "project=$project AND operation_id=$op";
    my $fresh = "NOT EXISTS(SELECT 1 FROM authorization_events WHERE $key)";
    my $sql = $schema . StateDB::guard('authorization_operation_conflict',
        "$fresh OR EXISTS(SELECT 1 FROM authorization_events WHERE $key AND action='$action' AND $same)");
    if ($action ne 'create') {
        my $allowed = $action eq 'close' ? "state IN ('active','paused')"
            : $action eq 'pause' ? "state='active'" : "state='paused'";
        my $run = "project=$project AND authorization_id=$id";
        $sql .= StateDB::guard('authorization_revision_conflict',
            "NOT ($fresh) OR EXISTS(SELECT 1 FROM authorization_events WHERE $run
             AND revision=$revision-1 AND $allowed)
             AND NOT EXISTS(SELECT 1 FROM authorization_events WHERE $run AND revision>=$revision)");
    }
    $sql .= "INSERT INTO authorization_events(project,authorization_id,revision,operation_id,action,state,at,source,provider_root)
        SELECT $project,$id,$revision,$op,'$action','$target',unixepoch(),$source,$root WHERE $fresh;";
    $sql .= select_rows($project,"e.operation_id=$op");
    make_path($Runs::dir);
    return receipts(StateDB::transaction($Runs::db,$sql));
}
1;
