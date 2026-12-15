package WorkflowSelection;
use strict;
use warnings;
use JSON::PP;
use ProjectWorkflows ();
use Runs ();
use TelosObligations ();
use WorkflowCatalog ();
use WorkflowCheck ();

# The executor proposes names. Only its recorded catalog observation can
# supply revisions. A selection receipt carries no launch or spending grant.
sub observed {
    my ($incoming,$prior,$request_ref) = @_;
    return unless $prior && $prior->{state} eq 'applied'
        && $prior->{sequence}+1 == $incoming->{sequence}
        && $prior->{id} eq $incoming->{operation_id};
    my $data = $prior->{data};
    return unless defined $incoming->{refs}{$request_ref} && $data->{workflow_catalog}
        && ($data->{result}{refs}{$request_ref} // '') eq $incoming->{refs}{$request_ref};
    my $entries = $data->{workflow_catalog}{workflows};
    return {map { $_=>$entries->{$_}{revision} } keys %$entries};
}

sub check {
    my ($root,$validate,$stage,$raw,$observed) = @_;
    die "Missing catalog observation for proposal\n" unless $observed;
    my $plan = JSON::PP->new->decode($raw);
    WorkflowCatalog::fields('workflow choice',$plan,qw(selections rationale));
    my $names = $plan->{selections};
    die "Expected a nonempty selection list and rationale\n"
        unless ref($names) eq 'ARRAY' && @$names && TelosObligations::text($plan->{rationale});
    my %allowed = map { $_=>1 } @{$stage->{selections}};
    my $registry = ProjectWorkflows::registry();
    my (@selected,%seen);
    for my $name (@$names) {
        die "Unknown, duplicate or out-of-scope workflow choice\n" unless TelosObligations::token($name)
            && $allowed{$name} && !$seen{$name}++;
        my $entry = WorkflowCatalog::selected($registry,$name);
        die "Workflow selection conflict for '$name'. Inspect the current catalog.\n"
            unless $entry && ($observed->{$name} // '') eq $entry->{revision};
        my $artifact = ProjectWorkflows::normalize_artifact($entry->{artifact},Runs::project(),$name);
        my ($checked) = WorkflowCheck::prepare_artifact($root,$entry->{source},$name,$validate,$artifact);
        push @selected,{selection=>$name,revision=>$entry->{revision},definition=>$checked->{policy}{definition}};
    }
    return {ok=>JSON::PP::true,workflows=>\@selected,rationale=>$plan->{rationale}};
}

sub resolve {
    my $answer = eval { check(@_) };
    return $answer if $answer;
    my $error = $@;
    chomp $error;
    return {ok=>JSON::PP::false,error=>$error};
}

1;
