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
    my $continuation = $stage->{continuation};
    die "Continue exactly one outstanding delivery\n" if $continuation && @$names != 1;
    my $registry = ProjectWorkflows::registry();
    my (@selected,%seen,%policies,%definitions);
    for my $name (@$names) {
        die "Unknown, duplicate or out-of-scope workflow choice\n" unless TelosObligations::token($name)
            && $allowed{$name} && !$seen{$name}++;
        my $entry = WorkflowCatalog::selected($registry,$name);
        die "Workflow selection conflict for '$name'. Inspect the current catalog.\n"
            unless $entry && ($observed->{$name} // '') eq $entry->{revision};
        my $digest = WorkflowCatalog::digest($entry->{artifact});
        if ($continuation) {
            die "Choose a changed strategy for the outstanding delivery\n"
                if $entry->{revision} eq $continuation->{revision}
                    || $digest eq ($continuation->{artifact_digest}//'');
            # A continuation can produce and verify new work. It cannot
            # inherit project-defined effects or start another designer.
            WorkflowCatalog::permitted($entry->{artifact},undef,WorkflowCatalog::grant($registry,$name));
        }
        my $artifact = ProjectWorkflows::normalize_artifact($entry->{artifact},Runs::project(),$name,
            ProjectWorkflows::bindings($registry,$name));
        ProjectWorkflows::validate_instructions({%{$registry->{workflows}},$name=>$artifact});
        my %checked_definitions;
        my ($checked) = WorkflowCheck::prepare_artifact($root,$entry->{source},$name,$validate,
            $artifact,undef,\%checked_definitions);
        if ($stage->{handoff}) {
            my $initial = $checked->{policy}{states}{$artifact->{definition}{initial}};
            die "Selected workflow '$name' has no runnable initial stage\n" unless $initial;
            die "Select a workflow that does not require subscription preparation\n"
                if grep { $_->{prepare} } @{$artifact->{subscriptions} // []};
            $policies{$name} = $checked->{policy};
            $definitions{$_} = $checked_definitions{$_} for keys %checked_definitions;
        }
        push @selected,{selection=>$name,revision=>$entry->{revision},artifact_digest=>$digest,definition=>$checked->{policy}{definition}};
    }
    my $receipt = {ok=>JSON::PP::true,workflows=>\@selected,rationale=>$plan->{rationale}};
    return ($receipt, $stage->{handoff} ? {policies=>\%policies,definitions=>\%definitions} : undef);
}

sub resolve {
    my @answer = eval { check(@_) };
    return @answer if @answer;
    my $error = $@;
    chomp $error;
    return {ok=>JSON::PP::false,error=>$error};
}

1;
