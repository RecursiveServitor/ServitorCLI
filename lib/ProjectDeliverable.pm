package ProjectDeliverable;
use strict;
use warnings;
use Cwd qw(abs_path);
use Encode qw(encode_utf8);
use Digest::SHA ();
use File::Basename qw(dirname basename);
use File::Copy qw(copy);
use File::Temp ();
use ExecutorArtifact ();
use ProjectDeliveries ();
use RepositoryEvidence ();
use Runs ();
use SpecificationRoot ();
use SpecificationGit ();
use TelosObligations ();

# A containing ref can keep an older result alive without representing
# its contents. Offer Workspace arguments only for matching direct heads.
sub location {
    my ($path,$name,$commit) = @_;
    die "Invalid verified Git object\n" unless TelosObligations::object_id($commit);
    local @ENV{qw(GIT_NO_LAZY_FETCH GIT_ALLOW_PROTOCOL GIT_OPTIONAL_LOCKS)} = (1,'',0);
    my $refs = SpecificationGit::git({},'','-C',$path,'for-each-ref',"--contains=$commit",
        '--format=%(objectname) %(refname) %(symref)','refs/heads','refs/tags');
    my (@retained,@mappings);
    for my $line (split /\n/,$refs) {
        my ($tip,$ref,$symbolic) = split / /,$line,3;
        my $label = eval { SpecificationRoot::path_text($ref) };
        next unless defined $label;
        push @retained,$label;
        next unless $tip eq $commit && !$symbolic && $label =~ m{\Arefs/heads/([A-Za-z0-9_][A-Za-z0-9_./-]*)\z};
        my $branch = $1;
        push @mappings,{branch=>$branch,options=>['--repository',"$name=".SpecificationRoot::path_text($path),
            '--branch',"$name=$branch",'--expect-commit',"$name=$commit"]};
    }
    return {commit=>$commit,retained_by=>\@retained,workspace_mappings=>\@mappings};
}

# Enrich the operator view only. Ref movement must never change a receipt,
# the controller's scheduling decisions or the recorded verification basis.
sub describe {
    my ($item) = @_;
    my $output = $item->{deliverable} or return;
    if ($output->{kind} eq 'git_commit') {
        $output->{git} = eval { location(Runs::project(),'app',$output->{ref}) }
            // {commit=>$output->{ref},error=>'Cannot inspect local Git refs.'};
    } elsif ($output->{kind} eq 'git_repositories') {
        my $pins = $item->{checks}[-1]{snapshot}{repositories};
        my $members = eval { RepositoryEvidence::registry() };
        for my $name (sort keys %$pins) {
            $output->{repositories}{$name} = eval {
                my $entry = $members->{$name} or die "Missing repository\n";
                my $path = abs_path(Runs::project().'/'.encode_utf8($entry->{path})) or die "Missing root\n";
                location($path,$name,$pins->{$name});
            } // {commit=>$pins->{$name},error=>'Cannot inspect local Git refs.'};
        }
    }
}

# Select by evidence, never by a user-supplied commit or the current HEAD.
# An explicit workflow can be verified while a sibling is incomplete.
sub select_result {
    my ($db,$project,$opts) = @_;
    my @reports = ProjectDeliveries::reports($db,$project,$opts->{spec});
    die "No matching approved delivery. Inspect servitor project deliveries.\n" unless @reports;
    if (defined $opts->{instance}) {
        for my $report (@reports) {
            for my $item (@{$report->{workflows}}) {
                next unless $item->{instance} eq $opts->{instance};
                die "Selected workflow has no verified deliverable.\n" unless $item->{deliverable};
                return ($report,$item);
            }
        }
        die "No matching selected workflow. Inspect servitor project deliveries.\n";
    }
    my %specs = map { ($_->{spec} =~ s/:[0-9]+\z//r)=>1 } @reports;
    die "Several specifications. Select a revision with --spec REF.\n" if keys(%specs)>1;
    my $report = $reports[-1];
    my @verified = grep { $_->{deliverable} } @{$report->{workflows}};
    die "Expected one verified result on a complete delivery. Choose --instance ID from servitor project deliveries.\n"
        unless $report->{status} eq 'verified' && @verified == 1;
    return ($report,$verified[0]);
}

sub destination {
    my ($path) = @_;
    $path =~ s{/+\z}{};
    die "Expected a new destination path\n" unless length $path;
    my $parent = abs_path(dirname($path));
    die "Destination parent must exist\n" unless defined $parent && -d $parent;
    my $dest = "$parent/".basename($path);
    die "Choose a destination outside Git and Servitor metadata\n"
        if $dest =~ m{/(?:\.git|\.servitor)(?:/|\z)}i;
    for (my $dir = $parent; $dir ne '/'; $dir = dirname($dir)) {
        die "Choose a destination outside the repository database\n"
            if -f "$dir/HEAD" && -d "$dir/objects" && -d "$dir/refs";
    }
    die "Destination already exists\n" if -e $dest || -l $dest;
    return $dest;
}

sub resolve {
    my ($db,$project,$opts) = @_;
    die "Choose --open or --export\n" if defined $opts->{open} && defined $opts->{export};
    my $path = $opts->{open} // $opts->{export};
    die "Copying a delivery requires an operator context\n"
        if defined $path && ($ENV{SERVITOR_EXECUTOR_REQUEST} || $ENV{SERVITOR_RUN_ID});
    local @ENV{qw(GIT_NO_LAZY_FETCH GIT_ALLOW_PROTOCOL GIT_OPTIONAL_LOCKS GIT_NO_REPLACE_OBJECTS)} = (1,'',0,1);
    my ($report,$item) = select_result($db,$project,$opts);
    describe($item);
    my $output = $item->{deliverable};
    my $receipt = {spec=>$report->{spec},delivery_status=>$report->{status},status=>$item->{status},
        instance=>$item->{instance},
        selection=>$item->{selection},verification_action=>$item->{checks}[-1]{action},%$output};
    my $run = $item->{checks}[-1]{test_run};
    $receipt->{test_run} = $run if $run;
    my $name = $opts->{repository};
    my ($root,$commit);
    if ($output->{kind} eq 'git_repositories') {
        return $receipt unless defined $name || defined $path;
        die "Choose one verified --repository NAME\n" unless defined $name && exists $output->{repositories}{$name};
        $receipt->{repository} = $name;
        $receipt->{git} = $output->{repositories}{$name};
        $commit = $receipt->{git}{commit};
        my $target = RepositoryEvidence::target(RepositoryEvidence::registry(),$name);
        die "Repository changed since verification\n" unless SpecificationGit::head($target,$name) eq $commit;
        $root = encode_utf8($target->{repository});
    } else {
        die "--repository requires a verified repository set\n" if defined $name;
        if ($output->{kind} eq 'git_commit') {
            $commit = $output->{ref};
            $root = SpecificationGit::git({},'','-C',Runs::project(),qw(rev-parse --path-format=absolute --git-common-dir));
        }
    }
    return $receipt unless defined $path;
    my $dest = destination($path);
    my $label = SpecificationRoot::path_text($dest);
    my $stage = File::Temp->newdir('.servitor-output-XXXXXXXX',DIR=>dirname($dest));
    my $payload = "$stage/result";
    if ($output->{kind} eq 'artifact') {
        die "Use --export FILE for a verified artifact\n" if defined $opts->{open};
        my ($digest) = $output->{ref} =~ /\Asha256:([a-f0-9]{64})\z/ or die "Invalid artifact\n";
        my $fh = ExecutorArtifact::artifact($digest);
        copy($fh,$payload) or die "Cannot copy artifact: $!\n";
        die "Exported artifact differs from verification\n"
            unless Digest::SHA->new(256)->addfile($payload,'b')->hexdigest eq $digest;
    } else {
        require GitSnapshot;
        $receipt->{files} = GitSnapshot::write_tree($root,$commit,$payload,defined $opts->{open});
        if ($output->{kind} eq 'git_repositories') {
            my $review = RepositoryEvidence::review($item->{checks}[-1]);
            die "Repository set changed while copying\n" unless $review->{applicability} eq 'unchanged';
        }
    }
    # Linux RENAME_NOREPLACE prevents a concurrent creator losing an empty
    # directory, a symlink or a file between validation and publication.
    require 'syscall.ph';
    die "Cannot install delivery at $dest: $!\n"
        if syscall(&SYS_renameat2,-100,$payload,-100,$dest,1) != 0;
    $receipt->{defined $opts->{open} ? 'opened' : 'exported'} = $label;
    return $receipt;
}

1;
