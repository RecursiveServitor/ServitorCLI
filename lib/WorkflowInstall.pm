package WorkflowInstall;
use strict;
use warnings;
use Fcntl qw(:flock O_RDONLY O_DIRECTORY O_NOFOLLOW);
use File::Temp ();
use IO::Handle;
use JSON::PP;
use ProjectWorkflows ();
use Runs ();
use TelosObligations ();
use WorkflowCatalog ();

my $json = JSON::PP->new->canonical->utf8;
my $pretty = JSON::PP->new->canonical->pretty->utf8;

sub directory {
    my ($path) = @_;
    sysopen my $dir,$path,O_RDONLY|O_DIRECTORY|O_NOFOLLOW or die "Open $path: $!\n";
    return $dir;
}

sub staged {
    my ($dir,$body) = @_;
    my $tmp = File::Temp->new(DIR=>$dir,TEMPLATE=>'.workflow-XXXXXXXX');
    print {$tmp} $pretty->encode($body) or die "Write workflow: $!\n";
    $tmp->sync or die "Sync workflow: $!\n";
    close $tmp or die "Close workflow: $!\n";
    return $tmp;
}

sub archive {
    my ($base,$artifact) = @_;
    my $digest = WorkflowCatalog::digest($artifact);
    my $source = ".servitor/installed/$digest.json";
    my $tmp = staged("$base/installed",$artifact);
    unless (link($tmp->filename,"$base/installed/$digest.json")) {
        die "Create workflow artifact: $!\n" unless $!{EEXIST};
        my $path = "$base/installed/$digest.json";
        die "Invalid existing workflow archive\n" if -l $path || !-f $path;
        # A previous attempt can have finished the immutable write.
        ProjectWorkflows::read_artifact($source);
    }
    return $source;
}

sub revision {
    my ($entry) = @_;
    return $entry ? $entry->{revision} : '';
}

sub validate_request {
    my ($request) = @_;
    WorkflowCatalog::fields('workflow installation',$request,qw(operation_id selection expected artifact));
    die "Invalid installation operation or selection\n" unless TelosObligations::token($request->{operation_id})
        && TelosObligations::token($request->{selection});
    my $expected = $request->{expected};
    die "Expected a prior revision or explicit null\n" unless exists $request->{expected}
        && (!defined($expected) || (!ref($expected) && $expected =~ /\A[a-f0-9]{64}\z/));
    die "Expected candidate artifact\n" unless ref($request->{artifact}) eq 'HASH';
}

# Validation failures are ordinary results for the designing workflow.
# Storage errors propagate so the controller retries the same operation.
sub apply {
    my ($root,$validate,$request,$scope,$obstruction) = @_;
    my $base = Runs::project().'/.servitor';
    my $dir = directory($base);
    flock($dir,LOCK_EX) or die "Lock workflow registry: $!\n";
    my $path = "$base/workflows.json";
    die "Expected a regular workflow registry\n" if -l $path || !-f $path;
    my $registry = ProjectWorkflows::registry();
    my $before = WorkflowCatalog::digest($registry);
    my ($operation,$name,$digest,$prior,$check,$receipt);
    my $ok = eval {
        validate_request($request);
        ($operation,$name) = @$request{qw(operation_id selection)};
        die "Selection outside pinned installation scope\n" if $scope && !exists $scope->{$name};
        $digest = WorkflowCatalog::digest($request);
        $receipt = $registry->{installations}{$operation};
        if ($receipt) {
            die "Conflicting installation operation\n" unless $receipt->{request_digest} eq $digest;
        } else {
            die "$obstruction\n" if $obstruction;
            $prior = WorkflowCatalog::selected($registry,$name);
            die "Workflow selection conflict for '$name'\n" unless revision($prior) eq ($request->{expected}//'');
            $check = WorkflowCatalog::check($root,$validate,$registry,$name,$request->{artifact},$prior,$scope);
        }
        1;
    };
    unless ($ok) {
        my $error = $@;
        chomp $error;
        return {ok=>JSON::PP::false,error=>$error};
    }
    return $receipt if $receipt;

    my $store = "$base/installed";
    mkdir($store,0700) or die "Create workflow archive: $!\n" unless -d $store;
    my $artifacts = directory($store);
    my $previous = $prior ? archive($base,$prior->{artifact}) : undef;
    my $source = archive($base,$request->{artifact});
    $artifacts->sync or die "Sync workflow archive: $!\n";
    $dir->sync or die "Sync installation directory: $!\n";

    # The pointer, previous snapshot and replay receipt commit together.
    $registry->{workflows}{$name} = $source;
    $registry->{installation_heads}{$name} = $operation;
    my $selected = WorkflowCatalog::selected($registry,$name);
    $receipt = $registry->{installations}{$operation} = {
        ok=>JSON::PP::true,operation_id=>$operation,selection=>$name,expected=>$request->{expected},
        previous=>$previous,source=>$source,revision=>$selected->{revision},definition=>$check->{definition},
        digest=>$check->{digest},request_digest=>$digest,
    };
    my $tmp = staged($base,$registry);
    # Also detect hand edits to the registry or a mutable prior artifact
    # during compilation. Other installers hold the same directory lock.
    my $current = ProjectWorkflows::registry();
    my $entry = WorkflowCatalog::selected($current,$name);
    return {ok=>JSON::PP::false,error=>"Workflow selection conflict for '$name'"}
        unless WorkflowCatalog::digest($current) eq $before && revision($entry) eq revision($prior);
    rename($tmp->filename,$path) or die "Commit workflow selection: $!\n";
    $dir->sync or die "Sync workflow registry: $!\n";
    return $receipt;
}

sub from_visit {
    my ($root,$validate,$id,$install,$raw,$obstruction) = @_;
    my $request = eval { JSON::PP->new->decode($raw // '') };
    return {ok=>JSON::PP::false,error=>'Expected an installation proposal without operation_id'}
        unless ref($request) eq 'HASH' && !exists $request->{operation_id};
    $request->{operation_id} = $id;
    return apply($root,$validate,$request,$install->{scope},$obstruction);
}

1;
