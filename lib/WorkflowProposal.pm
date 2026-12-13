package WorkflowProposal;
use strict;
use warnings;
use JSON::PP ();
use ProjectWorkflows ();
use StateDB ();
use TelosObligations ();
use WorkflowCheck ();

my $json=JSON::PP->new->canonical->utf8;
sub sql { TelosObligations::quote($_[0]) }

sub records {
    my ($db,$id)=@_;
    my $where='project='.TelosObligations::project();
    my $columns='operation_id,work_ref,digest,created_at';
    if (defined $id) {
        die "Invalid operation ID\n" unless TelosObligations::token($id);
        $where.=' AND operation_id='.sql($id);
        $columns.=',snapshot';
    }
    my $rows=[];
    if (-f $db && @{StateDB::query($db,"SELECT 1 FROM sqlite_master WHERE name='workflow_proposals'",1)}) {
        $rows=StateDB::query($db,"SELECT $columns FROM workflow_proposals WHERE $where ORDER BY rowid",1);
    }
    if (defined $id) {
        die "Unknown workflow proposal\n" unless @$rows;
        $rows->[0]{snapshot}=JSON::PP->new->decode($rows->[0]{snapshot});
        die "Workflow proposal snapshot changed\n"
            unless TelosObligations::digest($rows->[0]{snapshot}) eq $rows->[0]{digest};
    }
    return @$rows;
}

sub validate_request {
    my ($request)=@_;
    my %fields=map { $_=>1 } qw(operation_id work selection proposed evaluator failure benefit cases);
    die "Invalid workflow proposal\n" unless ref($request) eq 'HASH'
        && !grep { !$fields{$_} } keys %$request;
    for my $field (qw(operation_id selection)) {
        die "Invalid $field\n" unless TelosObligations::token($request->{$field});
    }
    for my $field (qw(work proposed evaluator failure benefit)) {
        die "Invalid $field\n" unless TelosObligations::text($request->{$field});
    }
    my $cases=$request->{cases};
    die "Supply evaluation cases\n" unless ref($cases) eq 'HASH' && keys %$cases;
    for my $name (keys %$cases) {
        my $case=$cases->{$name};
        die "Invalid evaluation case\n" unless TelosObligations::token($name) && ref($case) eq 'HASH'
            && ref($case->{inputs}) eq 'HASH' && ref($case->{grants}) eq 'HASH';
    }
}

sub submit {
    my ($db,$root,$request,$validate,$resolve)=@_;
    validate_request($request);
    my $id=$request->{operation_id};
    my $project=TelosObligations::project();
    my $operation=sql($id);
    my $where="project=$project AND operation_id=$operation";
    my $digest=TelosObligations::digest($request);
    # Resolve retries before opening any mutable project source. A concurrent
    # first submission is arbitrated again inside the write transaction.
    my ($prior)=@{StateDB::query($db,"SELECT request_digest FROM workflow_proposals WHERE $where",1)};
    if ($prior) {
        die "Conflicting workflow proposal\n" unless $prior->{request_digest} eq $digest;
    } else {
        my $work=$resolve->($request->{work});
        die "Unknown Work revision\n" unless $work && $work->{ref} eq $request->{work};
        my $selection=$request->{selection};
        my $source=ProjectWorkflows::registry()->{workflows}{$selection};
        die "Unknown workflow selection '$selection'\n" unless TelosObligations::text($source);
        my $snapshot={version=>1,request=>$request,work=>$work};
        my %sources=(current=>$source,proposed=>$request->{proposed},evaluator=>$request->{evaluator});
        for my $name (qw(current proposed evaluator)) {
            my ($pinned)=WorkflowCheck::prepare($root,$sources{$name},$name,$validate);
            $snapshot->{$name}=$pinned;
        }
        my $values=join(',',map { sql($_) } ($work->{ref},$digest,TelosObligations::digest($snapshot),$json->encode($snapshot)));
        StateDB::transaction($db,"INSERT INTO workflow_proposals VALUES($project,$operation,$values,unixepoch())
            ON CONFLICT(project,operation_id) DO NOTHING;\n".
            StateDB::guard('proposal_request_conflict',
                "EXISTS(SELECT 1 FROM workflow_proposals WHERE $where AND request_digest=".sql($digest).")"));
    }
    my ($receipt)=records($db,$id);
    return $receipt;
}

1;
