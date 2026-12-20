package Workspace;
use strict;
use warnings;
use Cwd qw(abs_path);
use File::Path qw(make_path);
use ExecutorProfiles ();
use ProjectInit ();
use ResourceConfig ();
use Runs ();

sub check_operator {
    my ($name) = @_;
    die "Invalid Workspace name\n" unless ExecutorProfiles::name($name);
    die "Workspace commands require an operator context\n"
        if $ENV{SERVITOR_EXECUTOR_REQUEST} || $ENV{SERVITOR_RUN_ID};
}

sub enter {
    my ($name,$initialize) = @_;
    check_operator($name);
    my $base = $ENV{XDG_CONFIG_HOME} || "$ENV{HOME}/.config";
    die "Expected absolute configuration directory\n" unless $base =~ m{\A/};
    my $dir = "$base/servitor/workspaces/$name";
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

1;
