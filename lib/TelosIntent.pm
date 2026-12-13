package TelosIntent;
use strict;
use warnings;
use JSON::PP ();
use TelosObligations ();
use WorkflowStore ();

# Resolve immutable admissions only. Never read the current spec head,
# latest interview, or mutable delivery status when replaying a snapshot.
sub approved {
    my ($project,$deliveries) = @_;
    return {} unless keys %$deliveries;
    my $keys = TelosObligations::quote(JSON::PP->new->utf8->encode($deliveries));
    my $workflow = TelosObligations::quote(WorkflowStore::database());
    my $rows = TelosObligations::read_rows(qq{
        ATTACH DATABASE $workflow AS wf;
        WITH approved AS (
            SELECT p.key,a.project,a.id,a.interview,a.approval,a.proposal,t.sequence AS boundary,
                   i.definition,i.revision
            FROM json_each($keys) p
            JOIN delivery_admissions a ON a.project=$project
              AND a.spec_id=json_extract(p.value,'\$[1]') AND a.revision=json_extract(p.value,'\$[2]')
              AND a.target=json_extract(p.value,'\$[3]')
            JOIN wf.instances i ON i.project=a.project AND i.id=a.interview
            JOIN wf.transitions t ON t.project=a.project AND t.instance=a.interview
              AND t.operation_id=a.approval
            JOIN wf.transition_refs r ON r.project=t.project AND r.instance=t.instance
              AND r.sequence=t.sequence AND r.name='candidate' AND r.ref=a.proposal
        )
        SELECT a.*,0 AS sequence,'brief' AS kind,b.ref AS text,'operator' AS author
        FROM approved a LEFT JOIN wf.instance_refs b ON b.project=a.project
          AND b.instance=a.interview AND b.name='brief'
        UNION ALL
        SELECT a.*,t.sequence,r.name,r.ref,
          CASE WHEN r.name IN ('questions','draft') THEN 'interpreter' ELSE 'operator' END
        FROM approved a JOIN wf.transitions t ON t.project=a.project
          AND t.instance=a.interview AND t.sequence<a.boundary
        JOIN wf.transition_refs r ON r.project=t.project AND r.instance=t.instance AND r.sequence=t.sequence
        LEFT JOIN wf.operator_decisions d ON d.project=t.project AND d.instance=t.instance
          AND d.operation_id=t.operation_id AND d.visit=t.sequence-1
        WHERE (t.name='ask' AND r.name='questions') OR (t.name='propose' AND r.name='draft')
           OR (r.name IN ('answer','changes') AND (
                (a.definition='telos-interview' AND a.revision=2 AND
                  ((t.name='answer' AND r.name='answer') OR (t.name='request-changes' AND r.name='changes')))
                OR json_extract(d.response,'\$.text')=r.ref))
        ORDER BY key,sequence,kind
    });
    my %result;
    for my $row (@$rows) {
        my $entry = $result{$row->{key}} //= {
            admission=>$row->{id}, interview=>$row->{interview}, approval=>$row->{approval},
            proposal=>$row->{proposal}, boundary=>$row->{boundary}, turns=>[],
            status=>defined($row->{text}) ? 'available' : 'unavailable'
        };
        next unless defined $row->{text};
        push @{$entry->{turns}}, {map { $_=>$row->{$_} } qw(sequence kind author text)};
    }
    return \%result;
}

1;
