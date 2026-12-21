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

sub enter_selected {
    my ($name) = @_;
    my $dir = directory($name);
    die "Discussion requires the selected Workspace\n"
        unless -d $dir && abs_path($dir) eq Runs::project() && !$ENV{SERVITOR_CONTROL_PROJECT};
    enter($name);
}

# Both submission and revisiting use the terminal draft and its original
# snapshot. No caller-supplied Markdown or mutable Project registration here.
sub saved_change {
    my ($cli,$name,$id) = @_;
    die "Supply --from CONVERSATION\n"
        unless defined $id && !ref($id) && $id =~ /\A[a-zA-Z0-9][a-zA-Z0-9_-]{0,99}\z/;
    require WorkflowCheck;
    my ($status,$out,$err) = WorkflowCheck::command('',$cli,qw(workspace telos --name),$name,'--id',$id,'--show');
    die $err || "Cannot inspect Workspace conversation\n" if $status;
    my $saved = decode_json($out);
    return ($saved,saved_snapshot($saved));
}

sub saved_snapshot {
    my ($saved) = @_;
    die "Save the Workspace brief before using it\n"
        unless $saved->{state} eq 'saved' && $saved->{authorization_id} && TelosObligations::text($saved->{draft});
    my $doc = $saved->{project}{snapshot};
    die "Start a Workspace conversation with --project to save a Project change\n" unless ref($doc) eq 'HASH';
    my %content = %$doc;
    my $digest = delete $content{digest};
    die "Invalid Workspace specification snapshot\n"
        unless ($doc->{revision}//'') =~ /\A[1-9][0-9]{0,17}\z/
            && ($digest//'') eq 'sha256:'.TelosObligations::digest(\%content);
    return $doc;
}

sub revisit {
    my ($brief) = @_;
    ExecutorProfiles::fields('Workspace revisit',$brief,qw(id workspace_project));
    my $request = $brief->{workspace_project};
    ExecutorProfiles::fields('Workspace source',$request,qw(workspace from));
    my ($name,$from) = @$request{qw(workspace from)};
    enter_selected($name);
    my ($saved,$doc) = saved_change("$TelosInterview::root/bin/servitor",$name,$from);
    die "Choose a new conversation ID for the saved brief\n" if $from eq ($brief->{id}//'');
    my $origin = {id=>$from,map { $_=>$doc->{$_} } qw(spec_id revision digest)};
    return {id=>$brief->{id},title=>'Workspace conversation',brief=>$saved->{draft},
        workspace_project=>{workspace=>$name,project_id=>$doc->{project_id},from=>$origin}};
}

sub opened_project {
    my ($name,$id) = @_;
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
    return $opened;
}

# Called under the controller lock only on first intake. The caller supplies
# an ID, never a document, route, or grant. Only the Workspace can supply them.
sub discussion {
    my ($brief,$artifact) = @_;
    ExecutorProfiles::fields('Workspace discussion',$brief,qw(id title brief workspace_project));
    my $request = $brief->{workspace_project};
    ExecutorProfiles::fields('Workspace Project',$request,qw(workspace project_id from));
    my ($name,$id) = @$request{qw(workspace project_id)};
    enter_selected($name);
    my $opened = opened_project($name,$id);
    my $snapshot = $opened->{snapshot};
    if (my $from = $request->{from}) {
        die "The opened specification differs from the saved brief's specification\n"
            unless $snapshot->{spec_id} eq $from->{spec_id};
        die "Reopen a newer revision with servitor project open --workspace $name --id $id before revisiting this brief\n"
            unless $snapshot->{revision} > $from->{revision};
    }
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
    $context->{from} = $request->{from} if $request->{from};
    return (JSON::PP->new->canonical->encode($context),ExecutorProfiles::binding($profile,\@allowed,$blocked));
}

sub pin_discussion {
    my ($policy,$binding,$from) = @_;
    my $stage = $policy->{states}{interpret};
    $stage->{executor_profile} = $binding->{executor_route}{profile};
    $stage->{pinned_executor} = $binding;
    # Existing installations retain their original pre-Project prompt and
    # role. Use the bundled discussion prompt until a local one is supplied.
    my ($defaults,@parts);
    for my $field ('project_prompt', $from ? ('revisit_prompt') : ()) {
        my $part = $stage->{$field};
        unless (defined $part) {
            $defaults //= ResourceConfig::read_object("$TelosInterview::root/workflows/workspace-telos.json")
                ->{policy}{states}{interpret};
            $part = $defaults->{$field};
        }
        die "Expected a Workspace $field\n" unless TelosObligations::text($part);
        push @parts,$part;
    }
    $stage->{prompt} = join "\n",@parts;
}

1;
