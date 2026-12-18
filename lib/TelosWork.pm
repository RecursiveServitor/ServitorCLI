package TelosWork;
use strict;
use warnings;
use JSON::PP;
use TelosAuthority ();
use TelosContracts ();
use TelosObligations ();
use StateDB ();
use ProjectScope ();

my $json = JSON::PP->new->canonical;
sub quote { TelosObligations::quote($_[0]) }

# The Project revision supplies the root, inherited decisions and every
# dependency target. Only the choice of affected entities belongs to Telos.
sub scope {
    my ($graph,$ids) = @_;
    my $selected = TelosContracts::ids($ids,'entity');
    my %index = map { $_->{id}=>$_ } @{$graph->{entities}};
    my %direct = map { $_=>1 } @$selected;
    my @queue = @$selected;
    my %seen;
    while (@queue) {
        my $id = pop @queue;
        next if $seen{$id}++;
        my $entity = $index{$id} or die "Unknown contract '$id' at this revision\n";
        push @queue,@{$entity->{depends_on}};
    }
    return [map { +{id=>$_,revision=>$index{$_}{revision},
        relation=>($direct{$_} ? 'direct' : 'dependency')} } sort keys %seen];
}

sub contract_scope {
    my ($graph,$ids) = @_;
    my $pins = scope($graph,$ids);
    return {entities=>[map { $_->{id} } grep { $_->{relation} eq 'direct' } @$pins],pins=>$pins};
}

# The request remains the history of the brief even if a later author
# changes the instructions and supplies a different revision-specific scope.
sub scope_expression {
    my ($id,$rev) = @_;
    return "coalesce((SELECT record FROM work_contract_scopes WHERE work_id=$id AND revision=$rev),
        (SELECT record FROM work_requests WHERE work_id=$id AND $rev=1 AND json_type(record,'\$.pins')='array'))";
}

sub publication {
    my ($id,$rev) = @_;
    die "Work requires an approved Project revision. Use the Spec route for new commitments.\n"
        unless TelosObligations::token($id) && defined $rev && $rev =~ /\A[1-9][0-9]{0,17}\z/;
    my $project = TelosObligations::project();
    my $spec = quote($id);
    my ($row) = @{TelosObligations::read_rows("SELECT s.title,r.body AS spec_body,p.approval,
        p.instance AS publisher,coalesce(p.operation_id,'publication:'||p.sequence) AS publication,
        a.record AS authority,c.record AS contracts
        FROM publications p JOIN specs s ON s.id=p.spec_id
        JOIN project_specifications b ON b.scope=p.project AND b.spec_id=p.spec_id
        JOIN spec_revisions r ON r.spec_id=p.spec_id AND r.revision=p.revision
        LEFT JOIN spec_authority a ON a.spec_id=p.spec_id AND a.revision=p.revision
        LEFT JOIN spec_contracts c ON c.spec_id=p.spec_id AND c.revision=p.revision
        WHERE p.project=$project AND p.spec_id=$spec AND p.revision=$rev
            AND p.approval IS NOT NULL AND p.instance IS NOT NULL AND p.admission IS NULL")};
    die "No reviewed Project publication for Work. Use the Spec route.\n" unless $row;
    $row->{spec} = "telos:spec:$id:$rev";
    $row->{authority} //= TelosAuthority::serialize(TelosAuthority::empty());
    $row->{contracts} //= TelosContracts::serialize(TelosContracts::empty());
    return $row;
}

sub derive {
    my ($publication,$proposal) = @_;
    die "Expected kind, quote, basis, instructions, criteria and entities in request\n"
        unless ref($proposal) eq 'HASH' && keys(%$proposal)==6;
    for my $field (qw(kind quote basis instructions criteria)) {
        die "Missing Work $field\n" unless TelosObligations::text($proposal->{$field})
            && $json->encode($proposal->{$field}) =~ /^"/;
    }
    die "Use correction or investigation for existing intent\n"
        unless $proposal->{kind} =~ /\A(?:correction|investigation)\z/;
    die "Quote the existing commitment exactly from base_body\n"
        if index($publication->{spec_body},$proposal->{quote}) < 0;
    my $scope = contract_scope($json->decode($publication->{contracts}),$proposal->{entities});
    return {version=>1,spec=>$publication->{spec},approval=>$publication->{approval},%$proposal,%$scope};
}

sub interpret {
    my ($instance,$refs) = @_;
    my $base = $instance->{refs};
    die "Independent Work was already dispatched. Continue the amendment through review.\n"
        if defined $base->{parallel_request};
    my $source = publication(@$base{qw(spec_id base_revision)});
    die "Work differs from the pinned Project specification\n"
        unless ($base->{base_body}//'') eq $source->{spec_body};
    my $request = derive($source,$json->decode($refs->{request}//''));
    # Discard extras, including any executor-supplied publication or grant.
    %$refs = (%$source,request=>$json->encode($request),
        candidate=>'sha256:' . TelosObligations::digest($request));
}

# Validate both halves before either handoff. Only the approved publication
# can supply the Work branch's authority, contract graph and approval.
sub interpret_mixed {
    my ($instance,$refs) = @_;
    mixed($instance,$refs,'deliverables',\&TelosContracts::check_interpretation,qw(authority contracts));
}

sub interpret_mixed_authority {
    my ($instance,$refs) = @_;
    mixed($instance,$refs,'deliverables',\&TelosAuthority::check_interpretation,'authority');
}

sub interpret_work_question {
    my ($instance,$refs) = @_;
    mixed($instance,$refs,'question');
    my $request = $json->decode($refs->{request});
    $refs->{basis} .= "\n\nIndependent Work will continue even if you end this interview.\n\n"
        . $request->{instructions};
}

sub mixed {
    my ($instance,$refs,$field,$check,@extra) = @_;
    my @fields = ('intent','basis',$field);
    my %work = (request=>$refs->{request});
    interpret($instance,\%work);
    for my $name (@fields) {
        die "Missing amendment $name\n" unless TelosObligations::text($refs->{$name});
    }
    $check->($instance,$refs) if $check;
    my %review = map { $_=>$refs->{$_} } (@fields,@extra);
    $review{request} = delete $work{request};
    %$refs = (%review, map { ("work_$_"=>$work{$_}) } keys %work);
}

# Recover by stable effect ID, even after the Project head or Work advances.
# A matching id alone never makes a different request a successful replay.
sub record {
    my ($intent,$apply) = @_;
    my $id = $intent->{operation_id};
    die "Invalid Work operation\n" unless defined $id && $id =~ /\A[0-9a-f]{8}-(?:[0-9a-f]{4}-){3}[0-9a-f]{12}\z/;
    my $raw = $intent->{inputs}{request};
    my $request = $json->decode($raw);
    my ($spec,$rev) = ($request->{spec}//'') =~ /\Atelos:spec:([^:]+):([0-9]+)\z/;
    my $source = publication($spec,$rev);
    my $checked = derive($source,{map { $_=>$request->{$_} } qw(kind quote basis instructions criteria entities)});
    die "Work differs from the pinned proposal\n" unless $json->encode($checked) eq $raw
        && $intent->{candidate} eq 'sha256:' . TelosObligations::digest($checked);
    return persist($intent,$apply,$id,$spec,$rev,$checked);
}

# Both approved and exploratory Work use the same atomic insertion and
# immutable receipt. Only the source and its validation differ.
sub persist {
    my ($intent,$apply,$id,$spec,$rev,$request,$snapshot) = @_;
    my $raw = $json->encode($request);
    my $key = quote($id);
    my $project = TelosObligations::project();
    my $query = "SELECT w.project,q.record FROM telos_work w LEFT JOIN work_requests q ON q.work_id=w.id
        WHERE w.id=$key AND w.revision=1";
    if ($apply) {
        my ($root,$instructions,$criteria,$body) = map { quote($_) } ($spec,@$request{qw(instructions criteria)},$raw);
        my ($setup,$digest) = ('','NULL');
        if (defined $snapshot) {
            $rev = 'NULL';
            $digest = quote(TelosObligations::digest($snapshot));
            my $record = quote($json->encode($snapshot));
            $setup = "INSERT INTO draft_snapshots VALUES($root,$digest,$record)
                ON CONFLICT(spec_id,digest) DO NOTHING;"
                . StateDB::guard('draft_snapshot_conflict',"EXISTS (SELECT 1 FROM draft_snapshots
                    WHERE spec_id=$root AND digest=$digest AND record=$record)");
        }
        TelosObligations::transact($setup . "INSERT INTO work_items(id,spec_id,spec_revision,created_at,current_revision,draft_digest)
            VALUES($key,$root,$rev,unixepoch(),1,$digest) ON CONFLICT(id) DO NOTHING;
            INSERT INTO work_revisions SELECT $key,1,$instructions,$criteria,unixepoch() WHERE changes()=1;
            INSERT INTO work_requests SELECT $key,$body WHERE changes()=1;"
            . StateDB::guard('work_create_conflict',"EXISTS (SELECT 1 FROM ($query) WHERE project=$project AND record=$body)"));
    }
    my ($row) = @{TelosObligations::read_rows($query)};
    return {state=>'absent'} unless $row;
    return {state=>'conflict',detail=>'Work ID belongs to another request'}
        unless ($row->{record}//'') eq $raw && $row->{project} eq ProjectScope::key();
    return {state=>'present',target=>$intent->{target},candidate=>$intent->{candidate},release=>"telos:work:$id:1"};
}

sub is_open {
    my ($ref) = @_;
    my ($id,$rev) = ($ref//'') =~ /\Atelos:work:([^:]+):([1-9][0-9]{0,17})\z/ or return 0;
    my $project = TelosObligations::project();
    my $key = quote($id);
    return !!@{TelosObligations::read_rows("SELECT 1 FROM telos_work WHERE project=$project
        AND id=$key AND revision=$rev AND current_revision=$rev AND state='open'")};
}

sub verify {
    my ($inputs) = @_;
    return unless exists $inputs->{requested_work} || exists $inputs->{work_request};
    my ($id) = ($inputs->{requested_work}//'') =~ /\Atelos:work:([^:]+):1\z/ or die "Missing Work reference\n";
    my $project = TelosObligations::project();
    my $key = quote($id);
    my ($row) = @{TelosObligations::read_rows("SELECT q.record,'telos:spec:'||w.spec_id||':'||w.spec_revision AS spec
        FROM work_requests q JOIN telos_work w ON w.id=q.work_id WHERE w.project=$project AND w.id=$key AND w.revision=1")};
    die "Work request differs from the recorded scope\n" unless $row && defined $row->{spec} && $row->{spec} eq ($inputs->{spec}//'')
        && $row->{record} eq ($inputs->{work_request}//'');
}

1;
