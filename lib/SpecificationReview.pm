package SpecificationReview;
use strict;
use warnings;
use Digest::SHA qw(sha256_hex);
use Encode qw(encode_utf8);
use JSON::PP;
use PortableSpecification ();
use ProjectSpecification ();
use Runs ();
use StateDB ();
use TelosAuthority ();
use TelosContracts ();
use TelosObligations ();
use TelosTechnical ();

my $json = JSON::PP->new->canonical;

# Read the original decision and every publication carrying it, in the
# current checkout's scope. A Git identity can never select that scope.
sub history {
    my ($id,$rev) = @_;
    my $project = TelosObligations::project();
    my $spec = TelosObligations::quote($id);
    my $revision = Runs::quote_sql($rev);
    return StateDB::query($TelosObligations::db,"SELECT b.project_id,s.id,s.title,r.revision,r.body,
        a.record AS authority,c.record AS contracts,p.approval,p.instance,p.visit,
        coalesce(p.operation_id,'publication:'||p.sequence) AS publication
        FROM publications p JOIN specs s ON s.id=p.spec_id AND s.project=p.project
        JOIN project_specifications b ON b.scope=p.project AND b.spec_id=p.spec_id
        JOIN spec_revisions r ON r.spec_id=p.spec_id AND r.revision=p.revision
        LEFT JOIN spec_authority a ON a.spec_id=p.spec_id AND a.revision=p.revision
        LEFT JOIN spec_contracts c ON c.spec_id=p.spec_id AND c.revision=p.revision
        WHERE p.project=$project AND p.spec_id=$spec AND p.revision<=$revision
          AND p.instance IS NOT NULL AND p.admission IS NULL
          AND p.approval=(SELECT approval FROM publications WHERE project=$project
              AND spec_id=$spec AND revision=$revision)
        ORDER BY p.revision",1);
}

sub snapshot {
    my ($row) = @_;
    my %copy = %$row;
    ProjectSpecification::decode_spec(\%copy);
    return PortableSpecification::from_publication($row->{project_id},\%copy);
}

sub work_basis {
    my ($row) = @_;
    return {spec=>"telos:spec:$row->{id}:$row->{revision}",spec_body=>$row->{body},
        publisher=>$row->{instance},(map { $_=>$row->{$_} } qw(title publication approval)),
        authority=>$row->{authority} // TelosAuthority::serialize(TelosAuthority::empty()),
        contracts=>$row->{contracts} // TelosContracts::serialize(TelosContracts::empty())};
}

# The decision binds the operator preview. The same visit's immutable
# inputs pin the structured scope, including edges absent from the preview.
sub approved {
    my ($row,$visit,$edge,$refs) = @_;
    return unless defined $visit->{response};
    my $request = $json->decode($visit->{request});
    my $response = eval { $json->decode($visit->{response}) };
    return unless ref($response) eq 'HASH';
    my $subject = $response->{subject} // '';
    return unless length($subject) && $subject eq ($request->{subject}//'') && $subject eq ($edge->{candidate}//'')
        && ($subject eq 'sha256:'.sha256_hex(encode_utf8($row->{body})) || $subject eq $row->{body});
    return unless grep { $_->{id} eq ($response->{choice}//'')
        && $_->{edge} eq $visit->{name} && ($_->{bind_subject}//'') eq 'candidate' } @{$request->{choices}};
    return if defined $refs->{project_id} && $refs->{project_id} ne $row->{project_id};
    return if defined $refs->{draft_id} && ($refs->{draft_id} ne $row->{id} || $row->{revision} != 1);
    return if defined $refs->{spec_id} && ($refs->{spec_id} ne $row->{id}
        || ($refs->{base_revision}//0)+1 != $row->{revision});
    for my $field (qw(authority contracts)) {
        next unless defined $refs->{$field} || defined $row->{$field};
        return unless defined $refs->{$field} && defined $row->{$field};
        my $pinned = eval { $json->decode($refs->{$field}) };
        return unless $pinned && $json->encode($pinned) eq $row->{$field};
    }
    return 1;
}

sub verify {
    my ($rows,$rev) = @_;
    my $db = "$Runs::dir/workflow.sqlite3";
    return unless @$rows && $rows->[-1]{revision} == $rev && -s $db;
    my $project = TelosObligations::project();
    my $decision = TelosObligations::quote($rows->[0]{approval});
    # Take one read snapshot of the workflow ledger for the entire chain.
    my @visits;
    for my $row (@$rows) {
        return unless defined $row->{visit};
        push @visits,'('.join(',',map { TelosObligations::quote($_) } @$row{qw(revision instance visit)}).')';
    }
    my $values = join ',',@visits;
    my $visits = StateDB::query($db,"WITH requested(revision,instance,visit) AS (VALUES $values)
        SELECT d.request,d.response,t.name,
          (SELECT json_group_object(name,ref) FROM instance_refs
              WHERE project=t.project AND instance=t.instance) AS refs,
          (SELECT json_group_object(name,ref) FROM transition_refs
              WHERE project=t.project AND instance=t.instance AND sequence=t.sequence) AS edge
        FROM requested v JOIN transitions t ON t.project=$project
          AND t.instance=v.instance AND t.sequence=v.visit
        LEFT JOIN operator_decisions d ON d.project=t.project
          AND d.instance=t.instance AND d.id=$decision AND d.visit+1=t.sequence
          AND d.operation_id=t.operation_id
        ORDER BY CAST(v.revision AS INTEGER)",1);
    return unless @$visits == @$rows;
    my $prior;
    for my $row (@$rows) {
        my $visit = shift @$visits;
        my $refs = $json->decode($visit->{refs});
        my $edge = $json->decode($visit->{edge});
        if (!$prior) {
            return unless approved($row,$visit,$edge,$refs);
        } else {
            # Replay only the deterministic validation, never a workflow or effect.
            return unless $row->{visit} == 1 && $prior->{revision}+1 == $row->{revision}
                && ($refs->{spec_id}//'') eq $row->{id} && ($refs->{base_revision}//'') eq $prior->{revision};
            my $change = eval { TelosTechnical::change(work_basis($prior),$refs,$edge->{topic}) };
            return unless $change && $change->{candidate} eq ($edge->{candidate}//'')
                && $change->{body} eq $row->{body}
                && $json->encode($change->{authority}) eq ($row->{authority}//'')
                && $json->encode($change->{contracts}) eq ($row->{contracts}//'');
        }
        $prior = $row;
    }
    return {status=>@$rows==1 ? 'approved' : 'delegated',approval=>$rows->[0]{approval},
        reviewed_revision=>$rows->[0]{revision},reviewed_digest=>snapshot($rows->[0])->{digest}};
}

sub review {
    my ($doc,$declared) = @_;
    my $modified = {status=>'modified'};
    return $modified unless defined($declared) && $declared eq $doc->{digest};
    my $unknown = {status=>'unverified'};
    my $binding = ProjectSpecification::local_binding();
    return $unknown unless $binding->{state} eq 'published'
        && $binding->{project_id} eq $doc->{project_id} && $binding->{spec_id} eq $doc->{spec_id};
    my $local = ProjectSpecification::publication(@$doc{qw(spec_id revision)});
    return $unknown unless $local;
    return $modified unless PortableSpecification::from_publication($binding->{project_id},$local)->{digest} eq $doc->{digest};
    my $rows = history(@$doc{qw(spec_id revision)});
    return verify($rows,$doc->{revision}) || $unknown;
}

sub inspect {
    my ($doc) = @_;
    my $declared = delete $doc->{declared_digest};
    return {snapshot=>$doc,declared_digest=>$declared,review=>review($doc,$declared),
        index=>TelosContracts::view({%$doc,id=>$doc->{spec_id}})};
}

1;
