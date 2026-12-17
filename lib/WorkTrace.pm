package WorkTrace;
use strict;
use warnings;
use JSON::PP;
use Digest::SHA qw(sha256_hex);
use Encode qw(decode encode_utf8 FB_CROAK);
use Runs ();
use ServitorRunner ();
use TelosInterview ();
use WorkflowRecovery ();

sub request {
    my $usage = <<'HELP';
Usage: servitor trace (--instance ID | --work telos:work:UUID:REVISION) [--json]
Explain the current visit, outstanding prerequisites, evidence and available
actions. Output is one JSON object. No state is changed.
HELP
    if (@_ == 1 && $_[0] =~ /\A(?:-h|--help)\z/) { print $usage; exit 0 }
    shift if @_ == 3 && $_[0] eq '--json';
    pop if @_ == 3 && $_[-1] eq '--json';
    if (@_ == 2) {
        my ($flag,$value) = @_;
        if ($flag eq '--instance' && length $value) {
            my $id = eval { decode('UTF-8',$value,FB_CROAK) };
            return {instance=>$id} if defined $id;
        }
        if ($flag eq '--work' && $value =~ /\Atelos:work:([^:]+):[1-9][0-9]{0,17}\z/
            && WorkflowRecovery::uuid($1)) {
            return {work=>$value};
        }
    }
    print STDERR $usage; exit 2;
}

sub fields {
    my ($source,@names) = @_;
    return {map { $_=>$source->{$_} } grep { defined $source->{$_} } @names};
}
sub missing { print STDERR "No matching trace subject in this project\n"; exit 44 }
sub changed { print STDERR "Workflow visit changed during inspection\n"; exit 75 }

# Use the last binding up to the pinned visit, as WorkflowDispatch::visit_refs
# does. A later transition can replace the initial Work reference.
sub bindings {
    my ($read,$project) = @_;
    my %work;
    for my $r ($read->('workflow',"SELECT i.id,coalesce(
        (SELECT ref FROM transition_refs t WHERE t.project=i.project AND t.instance=i.id
         AND t.name='work' AND t.sequence<=i.sequence ORDER BY t.sequence DESC LIMIT 1),
        (SELECT ref FROM instance_refs r WHERE r.project=i.project AND r.instance=i.id AND r.name='work'),
        (SELECT ref FROM instance_refs r WHERE r.project=i.project AND r.instance=i.id AND r.name='requested_work')
        ) AS work FROM instances i WHERE i.project=$project")) {
        $work{$r->{id}} = $r->{work} if defined $r->{work};
    }
    return \%work;
}

# Read only the pinned execution's evidence references. A new revision of
# the same Work must never inherit earlier evidence as a result of a join.
sub executions {
    my ($read,$project,$work) = @_;
    my $ref = Runs::quote_sql($work->{key});
    return [$read->('telos',"SELECT e.id,e.status,e.queue_id,e.run_id,
        (SELECT json_group_array(json_object('id',v.id,'kind',v.kind,'ref',v.ref))
            FROM evidence v WHERE v.execution=e.seq) evidence
        FROM executions e JOIN telos_work w ON w.project=e.project
            AND w.id=e.work_id AND w.revision=e.work_revision
        WHERE w.project=$project AND w.ref=$ref ORDER BY e.seq")];
}

# The request explains why the Work was opened. Acceptance belongs only
# to the exact revision and only cites the evidence selected at decision time.
sub work_record {
    my ($read,$project,$work,$version) = @_;
    my $ref = $work->{key};
    my $record = {ref=>$ref,%{fields($work,qw(id revision spec_ref state contract_scope))}};
    return $record if $version < 10;
    my $key = Runs::quote_sql($ref);
    my ($row) = $read->('telos',"SELECT
        CASE WHEN w.current_revision=w.revision THEN w.state ELSE 'superseded' END AS state,
        q.record,a.decided_at,u.authority,
        (SELECT json_group_array(evidence_id) FROM
            (SELECT evidence_id FROM acceptance_evidence WHERE work_id=a.work_id ORDER BY evidence_id)) AS evidence_ids
        FROM telos_work w LEFT JOIN work_requests q ON q.work_id=w.id
        LEFT JOIN acceptances a ON a.work_id=w.id AND a.work_revision=w.revision
        LEFT JOIN acceptance_authorities u ON u.work_id=a.work_id
        WHERE w.project=$project AND w.ref=$key");
    changed() unless $row && $row->{state} eq $work->{state};
    if (defined $row->{record}) {
        my $request = JSON::PP->new->decode($row->{record});
        $record->{origin} = fields($request,qw(kind approval quote basis mode interview visit));
    }
    if (defined $row->{decided_at}) {
        $record->{acceptance} = { %{fields($row,qw(decided_at authority))},
            evidence_ids=>JSON::PP->new->decode($row->{evidence_ids}) };
    }
    return $record;
}

# Only follow unsatisfied edges. UNION bounds traversal even if the same
# prerequisite is reachable by several paths. Never select claim tokens.
sub queue {
    my ($read,$project,$ids,$work) = @_;
    return [] unless @$ids || $work;
    my $keys = Runs::quote_sql(encode_json($ids));
    my $match = $work ? ' OR ref=' . Runs::quote_sql($work->{key}) : '';
    my @queue = $read->('queue',"WITH RECURSIVE needed(id) AS (
        SELECT id FROM work_items WHERE project=$project AND (id IN (SELECT value FROM json_each($keys))$match)
        UNION
        SELECT p.id FROM needed n JOIN work_items w ON w.id=n.id
        JOIN work_dependencies d ON d.item=n.id JOIN work_items p ON p.id=d.prerequisite
        WHERE w.state='pending' AND p.project=$project AND p.state!='completed'
    ) SELECT w.id,w.ref,w.state,w.ready,w.result,w.reason,
        (SELECT json_group_array(json_object('id',p.id,'state',p.state))
         FROM work_dependencies d JOIN work_items p ON p.id=d.prerequisite
         WHERE d.item=w.id AND w.state='pending' AND p.project=$project AND p.state!='completed') prerequisites
        FROM needed n JOIN work_status w ON w.id=n.id WHERE w.project=$project ORDER BY w.seq");
    # Queue submissions can only depend on earlier items. Propagate failed
    # roots in submission order, retaining the direct edges as well.
    my %failed;
    for my $q (@queue) {
        $q->{ready} = $q->{ready} ? JSON::PP::true : JSON::PP::false;
        $q->{prerequisites} = JSON::PP->new->decode($q->{prerequisites});
        $failed{$q->{id}} = [$q->{id}] if $q->{state} eq 'failed';
        next unless @{$q->{prerequisites}};
        my %roots = map { $_=>1 } map { @{$failed{$_->{id}} // []} } @{$q->{prerequisites}};
        $q->{next} = {actor=>'servitor',kind=>%roots ? 'failed_prerequisite' : 'prerequisites'};
        $q->{blockers} = $failed{$q->{id}} = [sort keys %roots] if %roots;
    }
    return \@queue;
}

sub interview {
    my ($read,$project,$n) = @_;
    my $id = Runs::quote_sql(encode_utf8($n->{id}));
    my %refs = map { $_->{name}=>$_->{ref} } $read->('workflow',
        "SELECT name,ref FROM transition_refs WHERE project=$project AND instance=$id
         AND sequence=$n->{sequence} AND name IN ('questions','draft','obligations')");
    return {actor=>'operator',kind=>'interview',prompt=>$refs{questions},actions=>['answer']}
        if $n->{workflow_status}{state} eq 'awaiting_answer';
    my ($target) = $read->('workflow',"SELECT ref FROM instance_refs WHERE project=$project
        AND instance=$id AND name='delivery_target'");
    my $proposal = eval { TelosInterview::proposal({revision=>$n->{revision},
        refs=>{delivery_target=>$target->{ref}}},\%refs) };
    return {actor=>'operator',kind=>'review',actions=>['request-changes',($proposal ? 'approve' : ())],
        ($proposal ? (draft_revision=>$proposal->{draft_revision}) : ())};
}

sub visit {
    my ($ctx,$n,$queue) = @_;
    my $status = $n->{workflow_status};
    my $v = fields($n,qw(id definition revision sequence spec_ref authorization_id shadow_authorization_id));
    $v->{state} = $status->{state};
    $v->{lifecycle} = $status->{lifecycle};
    $v->{work_ref} = $ctx->{bindings}{$n->{id}} if exists $ctx->{bindings}{$n->{id}};
    if ($n->{terminal}) {
        $v->{outcome} = $status->{outcome};
        return $v;
    }
    my $a = $ctx->{actions}{$n->{id}};
    if ($a) {
        $v->{action} = fields($a,qw(id state blocker retry_at queue_id execution_id launch_id run_id
            attempt_id provider recovery_id checkpoint result_path));
        if ($a->{has_job} && WorkflowRecovery::uuid($a->{launch_id})) {
            my $receipt = ServitorRunner::read_record("$ctx->{dir}/$a->{launch_id}/job.json");
            if ($receipt && $receipt->{id} eq $a->{launch_id}
                && $receipt->{instance} eq $n->{id} && $receipt->{sequence} == $n->{sequence}) {
                $v->{action}{job} = fields($receipt,qw(id source_action candidate resource check state exit_status output_sha256));
            }
        }
        for my $field (qw(run_id recovery_id)) {
            next unless $a->{$field};
            my $run = $ctx->{nodes}{"run:$a->{$field}"} or next;
            push @{$v->{runs}}, fields($run,qw(id state));
        }
    }
    $v->{retry} = $n->{retry} if $n->{retry};
    my $wait = $n->{wait} // {};
    for my $type (qw(prerequisites blockers)) {
        next unless $wait->{$type};
        $v->{$type} = [map { fields($ctx->{nodes}{$_->{key}},qw(id state sequence)) } @{$wait->{$type}}];
    }
    my @ids = $a ? ($a->{queue_id} // ()) : @{$ctx->{handoffs}{$n->{id}} // []};
    $v->{queue_ids} = \@ids if @ids;
    my ($q) = grep { $_ && $_->{next} } map { $queue->{$_} } @ids;
    if (my $d = $ctx->{decisions}{$n->{key}}) {
        changed() unless $d->{visit} == $n->{sequence};
        $v->{next} = {kind=>'decision',actor=>'operator',decision_id=>$d->{id},
            %{fields($d->{request},qw(prompt subject choices text_label))}};
    } elsif ($n->{kind} eq 'interview' && $v->{state} =~ /\Aawaiting_(?:answer|review)\z/) {
        $v->{next} = interview($ctx->{read},$ctx->{project},$n);
    } elsif ($n->{archived}) {
        $v->{archived} = JSON::PP::true;
    } elsif ($v->{prerequisites}) {
        $v->{next} = {kind=>'workflow_prerequisites',actor=>'servitor'};
    } elsif ($q) {
        $v->{next} = {%{$q->{next}},queue_id=>$q->{id}};
    } elsif ($a && $a->{state} eq 'preparation_blocked') {
        $v->{next} = {kind=>'preparation',actor=>'servitor',reason=>$a->{blocker}};
    } elsif ($v->{retry} && $v->{retry}{available}) {
        $v->{next} = {kind=>'retry',actor=>'servitor',reason=>$v->{retry}{reason}};
    } elsif ($a && ($a->{blocker} || $a->{state} eq 'linked' || $v->{action}{job})) {
        $v->{next} = {kind=>$v->{action}{job} ? 'job' : $a->{state},actor=>'servitor',
            (defined $a->{blocker} ? (reason=>$a->{blocker}) : ())};
    } elsif ($status->{obstruction}) {
        $v->{next} = {kind=>$status->{obstruction},actor=>'servitor'};
    }
    return $v;
}

sub report {
    my ($ctx,$nodes,$instances,$decisions,$read,$scope,$controller) = @_;
    my $project = Runs::quote_sql($scope);
    my $bindings = bindings($read,$project);
    my ($ref,@subjects);
    if (defined $ctx->{instance}) {
        my $id = $ctx->{instance};
        missing() unless exists $instances->{$id};
        @subjects = ($instances->{$id});
        $ref = $bindings->{$id};
    } else {
        $ref = $ctx->{work};
        missing() unless exists $nodes->{$ref};
        @subjects = map { $instances->{$_} } sort grep { ($bindings->{$_} // '') eq $ref } keys %$instances;
    }
    my $work = defined $ref ? $nodes->{$ref} : undef;
    my $out = {controller=>$controller,visits=>[],upstream=>[],executions=>[]};
    my @ids;
    if ($work && $work->{kind} eq 'work') {
        $out->{executions} = executions($read,$project,$work);
        $out->{work} = work_record($read,$project,$work,$ctx->{telos_version});
        for my $e (@{$out->{executions}}) {
            $e->{evidence} = JSON::PP->new->decode($e->{evidence});
            push @ids,$e->{queue_id} if defined $e->{queue_id};
        }
    }
    # A workflow can register and attach handoffs without a controller.
    # When a controller is present, its action pins the current attempt.
    for my $h ($read->('workflow',"SELECT h.instance,h.queue_id FROM handoffs h
        JOIN instances i ON i.project=h.project AND i.id=h.instance AND i.sequence=h.sequence
        WHERE h.project=$project AND h.queue_id IS NOT NULL ORDER BY h.name")) {
        push @{$ctx->{handoffs}{$h->{instance}}},$h->{queue_id};
    }
    my %subject = map { $_=>1 } @subjects;
    my %seen = %subject;
    my @keys = @subjects;
    for my $key (@keys) {
        my $n = $nodes->{$key};
        my $a = $ctx->{actions}{$n->{id}};
        push @ids,$a ? ($a->{queue_id} // ()) : @{$ctx->{handoffs}{$n->{id}} // []};
        next unless $n->{wait};
        for my $link (@{$n->{wait}{prerequisites} // []}) {
            push @keys,$link->{key} unless $seen{$link->{key}}++;
        }
    }
    $out->{queue} = queue($read,$project,\@ids,$ctx->{work} ? $work : undef);
    my %queue = map { $_->{id}=>$_ } @{$out->{queue}};
    @$ctx{qw(nodes decisions read project bindings)} = ($nodes,$decisions,$read,$project,$bindings);
    $ctx->{dir} = "$Runs::dir/servitor/" . sha256_hex($scope) . '/launches';
    for my $key (@keys) {
        push @{$out->{$subject{$key} ? 'visits' : 'upstream'}}, visit($ctx,$nodes->{$key},\%queue);
    }
    # Don't present a decision or retry from a visit that advanced while
    # joining the workflow, controller and queue databases.
    if (@keys) {
        my $heads = Runs::quote_sql(encode_json([map { fields($nodes->{$_},qw(id sequence)) } @keys]));
        changed() if $read->('workflow',"SELECT 1 FROM json_each($heads) h
            WHERE NOT EXISTS (SELECT 1 FROM instances i WHERE i.project=$project
                AND i.id=json_extract(h.value,'\$.id') AND i.sequence=json_extract(h.value,'\$.sequence')) LIMIT 1");
    }
    return $out;
}
1;
