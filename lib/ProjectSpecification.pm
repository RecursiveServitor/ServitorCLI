package ProjectSpecification;
use strict;
use warnings;
use Runs ();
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
sub inspect {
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

# First intake and legacy adoption use the same serialized decision. An
# attachment alone never designates the root of an ambiguous history.
sub resolve {
    my ($adopt) = @_;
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
