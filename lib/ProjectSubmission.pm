package ProjectSubmission;
use strict;
use warnings;
use JSON::PP;
use Authorization ();
use PortableSpecification ();
use ProjectSpecification ();
use SpecificationPublication ();
use RunGrants ();
use Runs ();
use StateDB ();
use TelosObligations ();
use WorkflowCheck ();
use Workspace ();

# Read a terminal discussion outside the Project locks. Keep only the saved
# Markdown and its pinned source. In particular, never forward the transcript.
sub load_saved {
    my ($cli,$opt) = @_;
    my $name = $opt->{workspace} // 'default';
    Workspace::check_operator($name);
    die "Run project submit directly in the publishing Project\n"
        if grep { length($ENV{$_}//'') } qw(SERVITOR_CONTROL_PROJECT SERVITOR_PROVIDER_PROJECT SERVITOR_PROVIDER_WORKSPACE SERVITOR_EXECUTOR_SCOPE);
    my $id = $opt->{from};
    die "Supply --from CONVERSATION\n" unless defined $id && $id =~ /\A[a-zA-Z0-9][a-zA-Z0-9_-]{0,99}\z/;
    my $accept = $opt->{'accept-revision'};
    die "Expected one positive --accept-revision N without --preview\n"
        if $accept && ($opt->{preview} || @$accept != 1 || $accept->[0] !~ /\A[1-9][0-9]{0,17}\z/);
    my ($status,$out,$err) = WorkflowCheck::command('',$cli,qw(workspace telos --name),$name,'--id',$id,'--show');
    die $err || "Cannot inspect Workspace conversation\n" if $status;
    my $saved = decode_json($out);
    die "Save the Workspace brief before submitting it\n"
        unless $saved->{state} eq 'saved' && $saved->{authorization_id} && TelosObligations::text($saved->{draft});
    my $doc = $saved->{project}{snapshot};
    die "Start a Workspace conversation with --project before submitting a change\n" unless ref($doc) eq 'HASH';
    my %content = %$doc;
    my $digest = delete $content{digest};
    die "Invalid Workspace specification snapshot\n"
        unless ($doc->{revision}//'') =~ /\A[1-9][0-9]{0,17}\z/
            && ($digest//'') eq 'sha256:'.TelosObligations::digest(\%content);
    my $key = TelosObligations::digest([$name,$id,$saved->{authorization_id}]);
    return {id=>"workspace-$key",source=>$doc,brief=>$saved->{draft},accept=>$accept ? $accept->[0] : undef};
}

sub check_tracking {
    my ($binding) = @_;
    my $version = StateDB::query($TelosObligations::db,'PRAGMA user_version;',1)->[0]{user_version};
    SpecificationPublication::check_migration() if $version >= 14;
    return if $version < 13;
    my $target = SpecificationPublication::tracking() or return;
    die "Complete the pending specification publication before submitting a change\n" if $target->{pending};
    require SpecificationGit;
    SpecificationPublication::base($target,$binding);
}

# Writes run under the controller lock. Serialize the revision check and Run
# creation with publication. Approval still does its own expected-revision check.
sub submit {
    my ($request,$start) = @_;
    my $checkout = ProjectSpecification::publication_guard();
    my $lock = SpecificationPublication::lock();
    my $source = $request->{source};
    my $binding = ProjectSpecification::check_binding($source);
    die "Submit from the publishing Project\n" unless $binding->{state} eq 'published';
    my ($project,$spec,$current) = @$binding{qw(project_id spec_id current_revision)};
    my ($id,$accept) = @$request{qw(id accept)};
    my $prior = Authorization::submission_source('brief',$id);
    my $target = $current;
    if ($prior) {
        die "Conflicting Project Run for this discussion\n"
            unless $prior->{submission} && ($prior->{spec}//'') =~ /\Atelos:spec:\Q$spec\E:([1-9][0-9]*)\z/;
        $target = 0+$1;
        die "Already submitted against revision $target\n" if defined $accept && $accept ne "$target";
    } else {
        check_tracking($binding);
    }
    my $changed = defined $accept ? $accept ne "$current" : $source->{revision} != $current;
    my $result = {project_id=>$project,spec_id=>$spec,brief_id=>$id,
        discussion_revision=>$source->{revision},discussion_digest=>$source->{digest},
        current_revision=>$current,target_revision=>$target,
        status=>$prior ? 'recorded' : $changed ? 'revision_changed' : 'ready'};
    if (!$start || $result->{status} eq 'revision_changed') {
        my $row = ProjectSpecification::publication($spec,$current);
        $result->{current} = PortableSpecification::from_publication($project,$row);
        $result->{discussion} = $source;
        $result->{brief} = $request->{brief};
        return $result;
    }
    unless ($prior) {
        my $defaults = RunGrants::resolve(Runs::project(),{});
        die "Configure Project Run grants before submitting a Workspace brief\n"
            unless $defaults && keys %{$defaults->{grants}};
    }
    my $brief = {id=>$id,brief=>$request->{brief},spec_id=>$spec,expected_revision=>$target,
        discussion_digest=>$source->{digest}};
    my $instance = $start->($brief,$source);
    return {%$result,status=>'submitted',authorization_id=>$brief->{authorization_id},node=>$instance->{node}};
}

1;
