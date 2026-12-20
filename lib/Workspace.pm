package Workspace;
use strict;
use warnings;
use Cwd qw(abs_path);
use File::Path qw(make_path);
use ExecutorProfiles ();
use ProjectInit ();
use ResourceConfig ();
use Runs ();
use RunGrants ();
use TelosObligations ();
use TelosInterview ();
use JSON::PP;
use PortableSpecification ();
use SpecificationRoot ();

sub check_operator {
    my ($name) = @_;
    die "Invalid Workspace name\n" unless ExecutorProfiles::name($name);
    die "Workspace commands require an operator context\n"
        if $ENV{SERVITOR_EXECUTOR_REQUEST} || $ENV{SERVITOR_RUN_ID};
}

sub directory {
    my ($name) = @_;
    check_operator($name);
    my $base = $ENV{XDG_CONFIG_HOME} || "$ENV{HOME}/.config";
    die "Expected absolute configuration directory\n" unless $base =~ m{\A/};
    return "$base/servitor/workspaces/$name";
}

sub enter {
    my ($name,$initialize) = @_;
    my $dir = directory($name);
    if ($initialize) {
        make_path($dir,{mode=>0700});
    }
    die "Run servitor workspace init --name $name first\n" unless -d $dir;
    die "Expected a private Workspace directory\n" if -l $dir || !-o $dir || ((stat $dir)[2] & 0077);
    chdir $dir or die "Enter Workspace: $!\n";
    die "The Workspace configuration directory must be outside Git checkouts\n"
        if Runs::project() ne abs_path('.') || -e '.git';
    die "Unexpected Workspace configuration link\n" if -l '.servitor';
    delete @ENV{qw(SERVITOR_PROVIDER_PROJECT SERVITOR_PROVIDER_WORKSPACE SERVITOR_CONTROL_PROJECT SERVITOR_EXECUTOR_SCOPE)};
    if (!$initialize) {
        my $file = ProjectInit::path('.servitor','init.json');
        die "Run servitor workspace init --name $name first\n"
            unless -f $file && (ResourceConfig::read_object($file)->{bundle}//'') eq 'workspace-v1';
    }
}

# project open replaces the whole index with one rename. Readers see the
# document and profile from the same observation, even during a refresh.
sub projects {
    my $path = '.servitor/projects.json';
    my $data = SpecificationRoot::present($path) ? JSON::PP->new->decode(PortableSpecification::load_file($path))
        : {version=>1,projects=>{}};
    die "Invalid Workspace Projects\n" unless ref($data) eq 'HASH' && encode_json($data->{version}) eq '1'
        && ref($data->{projects}) eq 'HASH';
    return $data;
}

# Called under the controller lock only on first intake. The caller supplies
# an ID, never a document, route, or grant. Only the Workspace can supply them.
sub discussion {
    my ($brief,$artifact) = @_;
    ExecutorProfiles::fields('Workspace discussion',$brief,qw(id title brief workspace_project));
    my $request = $brief->{workspace_project};
    ExecutorProfiles::fields('Workspace Project',$request,qw(workspace project_id));
    my ($name,$id) = @$request{qw(workspace project_id)};
    my $dir = directory($name);
    die "Discussion requires the selected Workspace\n"
        unless -d $dir && abs_path($dir) eq Runs::project() && !$ENV{SERVITOR_CONTROL_PROJECT};
    enter($name);
    die "Expected a Project ID\n" unless ExecutorProfiles::string($id) && length $id;
    my $opened = projects()->{projects}{$id} or die "Unknown Workspace Project '$id'\n";
    my $snapshot = $opened->{snapshot};
    die "Reopen the Project with servitor project open --workspace $name --id $id to cache its specification\n"
        unless ref($snapshot) eq 'HASH';
    my %content = %$snapshot;
    my $digest = delete $content{digest};
    die "Opened Project snapshot mismatch. Reopen the Project before starting Telos.\n"
        unless ($content{project_id}//'') eq $id && ($digest//'') eq 'sha256:'.TelosObligations::digest(\%content)
            && !grep { ($snapshot->{$_}//'') ne ($opened->{$_}//'') } qw(spec_id revision digest title);
    my $states = $artifact && $artifact->{policy}{states};
    die "Expected the read-only Workspace Telos workflow\n"
        unless $states && $artifact->{id} eq 'workspace-telos' && !$artifact->{project_specification}
            && ExecutorProfiles::read_only_stage($states->{interpret}) && $states->{interpret}{include_history}
            && !grep { $_ ne 'interpret' && !$states->{$_}{decision} } keys %$states;
    my $profile = $opened->{profile};
    my ($routes,$blocked) = ExecutorProfiles::inspect(ExecutorProfiles::catalog(),$profile);
    my $defaults = RunGrants::resolve(Runs::project(),{});
    my @allowed = grep { $defaults && exists $defaults->{grants}{$_->{resource}//''} } @$routes;
    die "Configure Workspace Run grants for profile '$profile' before starting Telos\n" unless @allowed;
    die "No available Workspace provider for profile '$profile'\n"
        unless ExecutorProfiles::resolve(\@allowed,$blocked)->{selected};
    my $context = {snapshot=>$snapshot,profile=>$profile,approval=>'unverified'};
    return (JSON::PP->new->canonical->encode($context),ExecutorProfiles::binding($profile,\@allowed,$blocked));
}

sub pin_discussion {
    my ($policy,$binding) = @_;
    my $stage = $policy->{states}{interpret};
    $stage->{executor_profile} = $binding->{executor_route}{profile};
    $stage->{pinned_executor} = $binding;
    # Existing installations retain their original pre-Project prompt and
    # role. Use the bundled discussion prompt until a local one is supplied.
    $stage->{prompt} = $stage->{project_prompt} //
        ResourceConfig::read_object("$TelosInterview::root/workflows/workspace-telos.json")
            ->{policy}{states}{interpret}{project_prompt};
    die "Expected a Workspace project_prompt\n" unless TelosObligations::text($stage->{prompt});
}

1;
