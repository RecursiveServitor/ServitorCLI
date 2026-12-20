package ProjectSpecification;
use strict;
use warnings;
use Runs ();
use JSON::PP;
use Fcntl qw(LOCK_SH);
use SpecificationRoot ();
use PortableSpecification ();
use StateDB ();
use TelosObligations ();
use TelosInterview ();
use TelosAuthority ();
use TelosContracts ();

my $db = $TelosObligations::db;

sub selection {
    my ($scope) = @_;
    return "SELECT p.project_id,p.spec_id,s.title,s.current_revision,
        CASE WHEN s.id IS NULL THEN 'draft' ELSE 'published' END AS state
        FROM project_specifications p LEFT JOIN specs s ON s.id=p.spec_id AND s.project=p.scope
        WHERE p.scope=$scope;";
}

# Inspection must also work before the first brief and before a schema upgrade.
sub local_binding {
    my $scope = TelosObligations::project();
    my $empty = {state=>'unbound',candidates=>[]};
    return $empty unless -s $db;
    my $version = StateDB::query($db,'PRAGMA user_version;',1)->[0]{user_version};
    return $empty unless $version;
    if ($version >= 7) {
        my ($root) = @{StateDB::query($db,selection($scope),1)};
        return $root if $root;
    }
    my $choices = StateDB::query($db,"SELECT id,title,current_revision FROM specs
        WHERE project=$scope ORDER BY id;",1);
    return {state=>@$choices > 1 ? 'ambiguous' : 'unbound',candidates=>$choices};
}

sub spec_row {
    my ($project,$where) = @_;
    return "SELECT s.id,s.title,s.created_at,s.current_revision,r.revision,r.body,r.published_at,a.record AS authority,c.record AS contracts
            FROM specs s JOIN spec_revisions r ON r.spec_id=s.id
            LEFT JOIN spec_authority a ON a.spec_id=r.spec_id AND a.revision=r.revision
            LEFT JOIN spec_contracts c ON c.spec_id=r.spec_id AND c.revision=r.revision
            WHERE s.project=$project AND $where ORDER BY s.created_at,s.id;";
}

sub decode_spec {
    my ($row) = @_;
    for my $field (qw(authority contracts)) {
        if (defined $row->{$field}) { $row->{$field} = JSON::PP->new->decode($row->{$field}) }
        else { delete $row->{$field} }
    }
}

sub publication {
    my ($spec_id,$rev) = @_;
    my $id = TelosObligations::quote($spec_id);
    my $sql = spec_row(TelosObligations::project(),"s.id=$id AND r.revision=".Runs::quote_sql($rev));
    my ($row) = @{StateDB::query($db,$sql,1)};
    return unless $row;
    decode_spec($row);
    return $row;
}

# A portable identity never selects a different checkout's SQLite scope.
# A local publisher may be ahead of its exported copy. Compare against
# the precise historical revision, not the current publication.
sub check_binding {
    my ($doc) = @_;
    my $binding = local_binding();
    if ($binding->{state} eq 'unbound' && !@{$binding->{candidates}}) {
        return {state=>'portable',map { $_=>$doc->{$_} } qw(project_id spec_id title)};
    }
    die "Specification conflicts with the local Project binding or history\n"
        unless $binding->{state} eq 'published' && $binding->{project_id} eq $doc->{project_id}
            && $binding->{spec_id} eq $doc->{spec_id};
    my $row = publication($binding->{spec_id},$doc->{revision});
    die "Specification differs from the local publication at revision $doc->{revision}\n"
        unless $row && PortableSpecification::from_publication($binding->{project_id},$row)->{digest} eq $doc->{digest};
    return $binding;
}

sub inspect {
    my $found = SpecificationRoot::discover() or return local_binding();
    my $doc = delete $found->{document};
    my $binding = check_binding($doc);
    $binding->{snapshot} = {%$found,revision=>$doc->{revision},digest=>$doc->{digest}};
    return $binding;
}

sub connect {
    SpecificationRoot::connect($_[0],\&check_binding);
    return inspect();
}

sub publication_guard {
    my $lock = SpecificationRoot::checkout_lock(LOCK_SH);
    my $found = SpecificationRoot::discover() or return $lock;
    return $lock if check_binding($found->{document})->{state} eq 'published';
    my $error = "Portable specification is read-only here. Use the publishing Project for new Work or changes.\n";
    if ($ENV{SERVITOR_API_ERRORS}) { print STDERR $error; exit 69 }
    die $error;
}

# Creation records both identities in the new checkout before it becomes
# visible. Replay can only finish that reservation, never adopt old history.
sub reserve_draft {
    my ($project_id,$spec_id) = @_;
    my $scope = TelosObligations::project();
    my ($project,$spec) = map { Runs::quote_sql($_) } ($project_id,$spec_id);
    TelosObligations::transact("INSERT INTO project_specifications
        SELECT $scope,$project,$spec WHERE NOT EXISTS (SELECT 1 FROM specs WHERE project=$scope)
        ON CONFLICT(scope) DO NOTHING;"
        . StateDB::guard('project_creation_conflict',"EXISTS (SELECT 1 FROM project_specifications
            WHERE scope=$scope AND project_id=$project AND spec_id=$spec)"));
}

# First intake and legacy adoption use the same serialized decision. An
# attachment alone never designates the root of an ambiguous history.
sub resolve {
    my ($adopt) = @_;
    my $guard = publication_guard();
    my $scope = TelosObligations::project();
    my $project = Runs::quote_sql(Runs::uuid());
    my $candidates = "SELECT id FROM specs WHERE project=$scope";
    my $sql;
    if (defined $adopt) {
        die "Invalid Spec ID\n" unless TelosObligations::token($adopt);
        my $id = Runs::quote_sql($adopt);
        $sql = StateDB::guard('unknown_project_specification',"$id IN ($candidates)")
            . StateDB::guard('project_specification_already_bound',
                "NOT EXISTS (SELECT 1 FROM project_specifications WHERE scope=$scope AND spec_id<>$id)")
            . "INSERT INTO project_specifications VALUES($scope,$project,$id) ON CONFLICT(scope) DO NOTHING;";
    } else {
        my $draft = Runs::quote_sql(Runs::uuid());
        $sql = "INSERT INTO project_specifications
            SELECT $scope,$project,coalesce(($candidates),$draft)
            WHERE (SELECT count(*) FROM ($candidates))<=1
            ON CONFLICT(scope) DO NOTHING;";
    }
    my ($root) = @{TelosObligations::transact($sql . selection($scope))};
    return $root if $root;
    my $error = "Multiple Specs. Inspect with 'servitor project specification' and select the Project root with 'servitor project specification --adopt SPEC_ID'.\n";
    if ($ENV{SERVITOR_API_ERRORS}) { print STDERR $error; exit 69 }
    die $error;
}

sub pin {
    my ($attachment) = @_;
    my $root = resolve();
    my $id = $root->{spec_id};
    my %refs = (project_id=>$root->{project_id});
    if (defined $attachment && $attachment ne $id) {
        my $error = "Attachment must belong to the Project specification\n";
        if ($ENV{SERVITOR_API_ERRORS}) { print STDERR $error; exit 69 }
        die $error;
    }
    return \%refs if defined $attachment;
    my $rev = $root->{current_revision};
    return {%refs,draft_id=>$id} unless defined $rev;
    my ($spec) = TelosInterview::rows('telos','spec','show','--id',$id,'--revision',$rev);
    return {%refs,title=>$spec->{title},spec_id=>$id,base_revision=>$rev,
        $spec->{contracts} ? (base_contracts=>TelosContracts::serialize($spec->{contracts})) : (),
        $spec->{authority} ? (base_authority=>TelosAuthority::serialize($spec->{authority})) : (),
        length($spec->{body}) ? (base_body=>$spec->{body}) : ()};
}

1;
