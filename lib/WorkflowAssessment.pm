package WorkflowAssessment;
use strict;
use warnings;
use Digest::SHA qw(sha256_hex);
use File::Temp ();
use JSON::PP ();
use StateDB ();
use TelosObligations ();
use WorkflowCheck ();
use WorkflowComparison ();
use WorkflowProposal ();
use WorkflowReplay ();

my $json=JSON::PP->new->canonical->utf8;
sub sql { TelosObligations::quote($_[0]) }

sub records {
    my ($db,$id,$name)=@_;
    die "Supply --id\n" unless TelosObligations::token($id);
    my $where='project='.TelosObligations::project().' AND operation_id='.sql($id);
    my $fields='operation_id,assessment_id,digest,created_at';
    if (defined $name) {
        die "Invalid assessment ID\n" unless TelosObligations::token($name);
        $where.=' AND assessment_id='.sql($name);
        $fields.=',receipt';
    }
    return () unless -f $db && @{StateDB::query($db,"SELECT 1 FROM sqlite_master WHERE name='workflow_assessments'",1)};
    my $rows=StateDB::query($db,"SELECT $fields FROM workflow_assessments WHERE $where ORDER BY rowid",1);
    for my $row (@$rows) {
        next unless defined $name;
        $row->{receipt}=JSON::PP->new->decode($row->{receipt});
        die "Assessment receipt changed\n" unless WorkflowReplay::digest($row->{receipt}) eq $row->{digest};
    }
    return @$rows;
}

# Resolve exactly the cases named by the original proposal. Neither a later
# selection nor a caller-supplied subset can change the evidence set.
sub evidence {
    my ($db,$id,$proposal)=@_;
    my $snapshot=$proposal->{snapshot};
    my $cases=$snapshot->{request}{cases};
    my (%captures,%digests);
    for my $key (sort keys %$cases) {
        my $row=WorkflowComparison::lookup($db,$id,$key) or die "Missing comparison for $key\n";
        my $capture=$row->{capture};
        my $base=$capture->{runs}{base};
        die "Unrelated comparison for $key\n"
            unless $row->{proposal_digest} eq $proposal->{digest}
                && $base->{runner}{proposal_digest} eq $proposal->{digest}
                && $base->{runner}{case} eq $key
                && WorkflowReplay::digest($base->{case}) eq WorkflowReplay::digest($cases->{$key});
        $captures{$key}=$capture;
        $digests{$key}=$capture->{digest};
    }
    my $bytes=$json->encode({version=>1,proposal_digest=>$proposal->{digest},
        request=>$snapshot->{request},work=>$snapshot->{work},captures=>\%captures});
    return ($bytes,\%digests);
}

sub authorize {
    my ($path,$expected)=@_;
    die "Supply --grant PATH\n" unless defined $path && -f $path;
    open my $fh,'<:raw',$path or die "$path: $!";
    my $actual=JSON::PP::decode_json(do { local $/; <$fh> });
    die "Missing or changed assessment grant\n" unless $json->encode($actual) eq $expected;
}

sub execute {
    my ($db,$root,$id,$name,$path)=@_;
    die "Supply --assessment NAME\n" unless TelosObligations::token($name);
    my ($prior)=records($db,$id,$name);
    return $prior if $prior;
    my ($proposal)=WorkflowProposal::records($db,$id);
    my ($bytes,$digests)=evidence($db,$id,$proposal);
    my $grant={proposal_digest=>$proposal->{digest},assessment_id=>$name,captures=>$digests};
    my $expected=$json->encode($grant);
    my $check=sub { authorize($path,$expected) };
    $check->();
    my $evaluator=$proposal->{snapshot}{evaluator};
    my $bwrap=WorkflowCheck::executable('bwrap') or die "Assessment requires Bubblewrap\n";
    my $temp=File::Temp->newdir;
    my $side=WorkflowComparison::prepare("$temp/judge",$evaluator,undef,$bwrap,$bytes);
    my $inputs={evidence=>'/evidence.json',evidence_digest=>sha256_hex($bytes)};
    my $result=WorkflowComparison::run($root,$side,$evaluator,$inputs,$check);
    undef $temp;
    # A terminal workflow may reject, defer, or express its judgment in its
    # own vocabulary. Recording it never changes the selected workflow.
    my $receipt={version=>1,grant=>$grant,evidence_digest=>$inputs->{evidence_digest},
        evaluator_digest=>WorkflowReplay::digest($evaluator),result=>$result};
    my $values=join(',',TelosObligations::project(),map { sql($_) }
        ($id,$name,WorkflowReplay::digest($receipt),$json->encode($receipt)));
    StateDB::transaction($db,"INSERT INTO workflow_assessments VALUES($values,unixepoch());");
    my ($saved)=records($db,$id,$name);
    return $saved;
}

1;
