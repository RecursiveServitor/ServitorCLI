package Quiescence;
use strict;
use warnings;
use JSON::PP ();
use StateDB ();
use Digest::SHA qw(sha256_hex);
use Encode qw(encode_utf8);
use WorkflowStore ();
use TelosObligations ();

# A single read transaction per observation. Stable tuples keep timestamps,
# run handles, retry deadlines and scheduler bookkeeping out of the digest.
sub observe {
    my ($db,$project) = @_;
    my $workflow = TelosObligations::quote(WorkflowStore::database());
    my $attach = "ATTACH DATABASE $workflow AS wf;";
    my $telos = '';
    my $frontier = '0';
    if (-f $TelosObligations::db) {
        $attach .= 'ATTACH DATABASE ' . TelosObligations::quote($TelosObligations::db) . ' AS t;';
        $frontier = "(SELECT coalesce(max(sequence),0) FROM t.publications WHERE project=$project)";
        $telos = "
        UNION SELECT json_array('spec',id,current_revision) FROM t.specs WHERE project=$project
        UNION SELECT json_array('work',id,current_revision,state) FROM t.telos_work
            WHERE project=$project AND revision=current_revision
        UNION SELECT json_array('evidence',x.work_id,x.work_revision,e.id,e.kind,e.ref)
            FROM t.evidence e JOIN t.executions x ON x.seq=e.execution WHERE x.project=$project
        UNION SELECT json_array('obligation',spec,revision,obligation,fingerprint)
            FROM t.obligations WHERE project=$project
        UNION SELECT json_array('assessment',spec,revision,obligation,fingerprint,source,status,evidence)
            FROM t.assessments WHERE project=$project
        UNION SELECT json_array('delivery',spec_id,revision,target,source,state)
            FROM t.delivery_admissions WHERE project=$project";
    }
    my $rows = StateDB::query($db,"$attach
        WITH RECURSIVE observers(id) AS (
            SELECT r.instance FROM quiescence_bindings b JOIN workflow_subscription_receipts r
              USING(subscription,sequence) WHERE b.project=$project AND r.instance IS NOT NULL
            UNION SELECT instance FROM reflection_followups WHERE project=$project
            UNION SELECT c.child FROM wf.child_requests c JOIN observers o ON c.parent=o.id
              WHERE c.project=$project
        ), facts(value) AS (
            SELECT json_array('visit',id,definition,revision,state,sequence) FROM wf.instances
              WHERE project=$project AND id NOT IN observers
            UNION SELECT json_array('input',instance,name,ref) FROM wf.instance_refs
              WHERE project=$project AND instance NOT IN observers
            UNION SELECT json_array('result',instance,sequence,name,ref) FROM wf.transition_refs
              WHERE project=$project AND instance NOT IN observers
            UNION SELECT json_array('observation',f.subject,f.identity,
                json_extract(a.data,'\$.result.refs.source'),json_extract(a.data,'\$.result.refs.report'),
                json_extract(f.request,'\$.targets'),json_extract(a.data,'\$.result.refs.verdict'))
              FROM reflection_followups f JOIN actions a ON a.project=f.project AND a.instance=f.instance
              WHERE f.project=$project AND f.state='started' AND f.operation='investigate'
                AND a.state='applied' AND json_extract(a.data,'\$.result.outcome')='observed'
            UNION SELECT json_array('alignment',f.subject,d.request,d.response)
              FROM reflection_followups f JOIN wf.operator_decisions d ON d.project=f.project AND d.instance=f.instance
              WHERE f.project=$project AND f.state='started' AND f.operation='ask' AND d.response IS NOT NULL
            UNION SELECT json_array('decision',instance,visit,response) FROM wf.operator_decisions
              WHERE project=$project AND (instance NOT IN observers OR response IS NOT NULL)
                AND instance NOT IN (SELECT instance FROM reflection_followups WHERE project=$project)
            UNION SELECT json_array('recovery',instance,visit,response) FROM wf.workflow_recovery_decisions
              WHERE project=$project AND (instance NOT IN observers OR response IS NOT NULL)
            UNION SELECT json_array('action',instance,sequence,state,json_extract(data,'\$.failure.settled'),
                json_extract(data,'\$.failure.checkpoint'),json_extract(data,'\$.policy_digest'))
              FROM actions WHERE project=$project AND instance NOT IN observers
              AND state NOT IN ('recorded','applied','superseded')
            UNION SELECT json_array('recoverable',instance,sequence,json_extract(data,'\$.provider'),
                coalesce(json_extract(data,'\$.reflection_round'),0),json_extract(data,'\$.policy_digest'),
                json_extract(data,'\$.visit'))
              FROM actions WHERE project=$project AND instance NOT IN observers AND state='failed'
                AND json_extract(data,'\$.failure.settled')=1 AND json_extract(data,'\$.scheduled')=1
                AND json_extract(data,'\$.recovery_policy.reflect')=1
                AND json_extract(data,'\$.recovery_policy.read_only')=1
                AND json_extract(data,'\$.work') IS NULL AND json_extract(data,'\$.source_attempt') IS NULL
                AND coalesce(json_extract(data,'\$.reflection_round'),0)<2
            UNION SELECT json_array('trial',subject,identity,reason) FROM reflection_followups
              WHERE project=$project AND operation='improve' AND state='started' AND reason IS NOT NULL
            UNION SELECT json_array('composer',operation,instance) FROM workflow_composer_starts
              WHERE project=$project AND state='blocked'
            UNION SELECT json_array('subscription',selection,s.subscription,r.sequence,r.state)
              FROM workflow_subscriptions s JOIN workflow_subscription_receipts r ON s.id=r.subscription
              WHERE s.project=$project AND json_extract(s.body,'\$.subscription.event')='telos.spec.published'
              AND r.state IN ('blocked','pending')
            $telos
        )
        SELECT 'material' AS kind,value FROM facts
        UNION ALL SELECT 'active',json_array(i.id,i.sequence) FROM wf.instances i
            JOIN wf.states s ON s.project=i.project AND s.definition=i.definition AND s.revision=i.revision
              AND s.name=i.state WHERE i.project=$project AND s.terminal=0
        UNION ALL SELECT 'writer',task FROM task_workspaces WHERE project=$project AND owner IS NOT NULL
            AND NOT EXISTS (SELECT 1 FROM actions a WHERE a.project=$project
                AND a.id=task_workspaces.owner AND a.state='admission_wait')
        UNION ALL SELECT 'ordinary',operation FROM workflow_composer_starts WHERE project=$project
            AND (state='queued' OR (state='blocked' AND retry_at<=unixepoch()))
        UNION ALL SELECT 'ordinary',id FROM workflow_subscriptions WHERE project=$project
            AND json_extract(body,'\$.subscription.event')='telos.spec.published'
            AND cursor<coalesce(through_sequence,$frontier)
        ORDER BY kind,value",1);
    my $result = {active=>{},snapshot=>{version=>1,facts=>[]}};
    for my $row (@$rows) {
        if ($row->{kind} eq 'material') {
            push @{$result->{snapshot}{facts}}, JSON::PP->new->decode($row->{value});
        } elsif ($row->{kind} eq 'active') {
            my ($id,$sequence) = @{JSON::PP->new->decode($row->{value})};
            $result->{active}{$id} = $sequence;
        } else {
            $result->{$row->{kind}} = 1;
        }
    }
    my %targets;
    for my $fact (@{$result->{snapshot}{facts}}) {
        next unless $fact->[0] eq 'delivery' && $fact->[5] ne 'superseded';
        $targets{$fact->[3]} //= TelosObligations::git_commit($fact->[3]);
    }
    $result->{snapshot}{targets} = \%targets;
    return $result;
}

sub snapshot {
    my ($db,$project,$ref) = @_;
    my ($digest) = ($ref // '') =~ /\Asnapshot:([0-9a-f]{64})\z/ or die "Invalid snapshot reference\n";
    my $body = StateDB::query($db,"SELECT body FROM project_snapshots
        WHERE project=$project AND digest='$digest'",1)->[0]{body};
    die "Snapshot missing or damaged\n" unless defined($body) && sha256_hex(encode_utf8($body)) eq $digest;
    my $snapshot = JSON::PP->new->decode($body);
    die "Unknown snapshot format\n" unless $snapshot->{version} == 1;
    return $snapshot;
}

1;
