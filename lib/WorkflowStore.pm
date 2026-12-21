package WorkflowStore;
use strict;
use warnings;
use Encode qw(encode_utf8);
use File::Basename qw(dirname);
use ProjectScope ();
use Runs ();
use StateDB ();

sub database {
    my $db = "$Runs::dir/workflow.sqlite3";
    my $dir = dirname(__FILE__);
    StateDB::init($db,{10=>"$dir/workflow.sql",11=>"$dir/workflow-v11.sql"},11,1);
    return $db;
}

sub project_sql { Runs::quote_sql(ProjectScope::key()) }

sub name {
    my ($value) = @_;
    die "Expected a name using letters, digits, underscores or hyphens\n"
        unless defined $value && !ref($value) && $value =~ /\A[a-zA-Z0-9_][a-zA-Z0-9_-]*\z/;
    return $value;
}

sub quoted {
    my ($value) = @_;
    die "Invalid workflow compensation value\n"
        unless defined($value) && !ref($value) && length($value) && index($value,"\0") < 0;
    return Runs::quote_sql(encode_utf8($value));
}

# Project only the current visit and, when requested, one reference from
# its incoming transition. Never inherit a value from a previous visit.
sub visit_heads {
    my ($ids,$ref,$readonly) = @_;
    return {} unless @$ids;
    my $project = project_sql();
    my $members = join ',',map { quoted($_) } @$ids;
    my $field = '';
    if (defined $ref) {
        my $key = quoted(name($ref));
        $field = ",(SELECT ref FROM transition_refs t WHERE t.project=i.project
            AND t.instance=i.id AND t.sequence=i.sequence AND t.name=$key) AS value";
    }
    my $db = $readonly ? "$Runs::dir/workflow.sqlite3" : database();
    return {} unless -f $db;
    my $rows = StateDB::query($db,"SELECT i.id,i.sequence$field FROM instances i
        WHERE i.project=$project AND i.id IN ($members)",1);
    return {map { $_->{id}=>$_ } @$rows};
}

sub same_rows {
    my ($stored,$request) = @_;
    return "NOT EXISTS ($stored EXCEPT $request) AND NOT EXISTS ($request EXCEPT $stored)";
}

# Internal only. The caller authorizes the operation and selects its members.
# Each row can only reverse the immediately preceding transition. The original
# visit and its evidence remain intact, including on an exact replay.
sub compensate {
    my ($label,$operation,$rows) = @_;
    my $edge = quoted(name($label));
    my $op = quoted($operation);
    my $project = project_sql();
    die "Expected a nonempty compensation batch\n" unless ref($rows) eq 'ARRAY' && @$rows;
    my $sql = "CREATE TEMP TABLE restore(instance TEXT PRIMARY KEY, visit INTEGER, src TEXT, dst TEXT, prior TEXT);
        CREATE TEMP TABLE inputs(instance TEXT, name TEXT, ref TEXT, PRIMARY KEY(instance,name));";
    my %seen;
    for my $row (@$rows) {
        die "Invalid compensation row\n" unless ref($row) eq 'HASH' && ref($row->{refs}) eq 'HASH'
            && ($row->{sequence}//'') =~ /\A[1-9][0-9]{0,17}\z/;
        my ($id,$prior) = map { quoted($_) } @$row{qw(id prior)};
        my ($from,$to) = map { quoted(name($_)) } @$row{qw(from to)};
        die "Duplicate instance in compensation batch\n" if $seen{$id}++;
        $sql .= "INSERT INTO restore VALUES($id,$row->{sequence},$from,$to,$prior);";
        for my $key (sort keys %{$row->{refs}}) {
            my $k = quoted(name($key));
            my $v = quoted($row->{refs}{$key});
            $sql .= "INSERT INTO inputs VALUES($id,$k,$v);";
        }
    }

    # The transition set is the durable receipt, including for retries written
    # by older controllers. Never mix replayed rows and newly appended visits.
    $sql .= "CREATE TEMP TABLE receipt AS
        SELECT instance,sequence,source,destination FROM transitions
        WHERE project=$project AND operation_id=$op AND name=$edge;";
    my $same = same_rows('SELECT * FROM receipt','SELECT instance,visit+1,src,dst FROM restore');
    my $refs = same_rows("SELECT t.instance,t.name,t.ref FROM transition_refs t
        JOIN receipt r ON r.instance=t.instance AND r.sequence=t.sequence WHERE t.project=$project",
        'SELECT * FROM inputs');
    $sql .= StateDB::guard('compensation_predecessor',"NOT EXISTS (
        SELECT 1 FROM restore r WHERE NOT EXISTS (
            SELECT 1 FROM transitions t WHERE t.project=$project AND t.instance=r.instance
            AND t.sequence=r.visit AND t.operation_id=r.prior AND t.source=r.dst AND t.destination=r.src))");
    $sql .= StateDB::guard('compensation_replay',"NOT EXISTS (SELECT 1 FROM receipt) OR ($same AND $refs)");
    $sql .= StateDB::guard('compensation_visit',"EXISTS (SELECT 1 FROM receipt) OR NOT EXISTS (
        SELECT 1 FROM restore r WHERE NOT EXISTS (
            SELECT 1 FROM instances i WHERE i.project=$project AND i.id=r.instance
            AND i.sequence=r.visit AND i.state=r.src)
        OR EXISTS (SELECT 1 FROM visit_reservations v WHERE v.project=$project
            AND v.instance=r.instance AND v.sequence=r.visit))");
    $sql .= "INSERT INTO transitions(project,instance,sequence,operation_id,name,source,destination,applied_at)
        SELECT $project,instance,visit+1,$op,$edge,src,dst,unixepoch() FROM restore
        WHERE NOT EXISTS (SELECT 1 FROM receipt);
        INSERT INTO transition_refs(project,instance,sequence,name,ref)
        SELECT $project,r.instance,r.visit+1,i.name,i.ref FROM restore r JOIN inputs i USING(instance)
        WHERE NOT EXISTS (SELECT 1 FROM receipt);
        UPDATE instances SET sequence=r.visit+1,state=r.dst FROM restore r
        WHERE instances.project=$project AND instances.id=r.instance AND NOT EXISTS (SELECT 1 FROM receipt);";
    StateDB::transaction(database(),$sql);
}

1;
