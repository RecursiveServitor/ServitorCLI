package RepositoryEvidence;
use strict;
use warnings;
use Encode qw(encode_utf8);
use ExecutorProfiles ();
use PortableSpecification ();
use ProjectSpecification ();
use Runs ();
use ServitorRunner ();
use SpecificationGit ();
use SpecificationPublication ();
use TelosObligations ();

# Only the Project maps names to local branches. No path, URL, ref or
# executable supplied in an observation or workflow can select a checkout.
sub registry {
    my $file = Runs::project().'/.servitor/repositories.json';
    my $config = ServitorRunner::read_record($file) or die "Missing .servitor/repositories.json\n";
    ExecutorProfiles::fields('repository configuration',$config,qw(version repositories));
    my $members = $config->{repositories};
    die "Expected version 1 repository configuration\n" unless ($config->{version}//'') eq '1'
        && ref($members) eq 'HASH' && keys %$members;
    for my $name (sort keys %$members) {
        die "Invalid repository name '$name'\n" unless ExecutorProfiles::name($name);
        my $entry = $members->{$name};
        ExecutorProfiles::fields("repository '$name'",$entry,qw(path branch repair_paths));
        if (exists $entry->{repair_paths}) {
            my $paths = $entry->{repair_paths};
            die "Expected explicit repair paths for '$name'\n"
                unless ref($paths) eq 'ARRAY' && @$paths && !grep {
                    !ExecutorProfiles::string($_) || !m{\A[\w.-]+(?:/[\w.-]+)*\z}a
                        || m{(?:\A|/)(?:\.{1,2}|\.git|\.servitor)(?:/|\z)}i
                } @$paths;
        }
        die "Expected a relative repository path and local branch for '$name'\n"
            unless ExecutorProfiles::string($entry->{path}) && length $entry->{path}
                && $entry->{path} !~ m{\A/|[\x00\r\n]}
                && ExecutorProfiles::string($entry->{branch}) && length $entry->{branch};
    }
    return $members;
}

# Project membership is independent of every local checkout and grant.
sub portable {
    my $binding = ProjectSpecification::inspect();
    die "Expected a Project specification identity\n" unless defined $binding->{project_id};
    my $members = registry();
    return {version=>1,project_id=>$binding->{project_id},spec_id=>$binding->{spec_id},
        repositories=>[sort keys %$members]};
}

sub names {
    my ($names,$members) = @_;
    my %seen;
    die "Expected distinct repository names\n" unless ref($names) eq 'ARRAY' && @$names
        && !grep { !ExecutorProfiles::name($_) || $seen{$_}++ } @$names;
    die "Unknown repository '$_'\n" for grep { !exists $members->{$_} } @$names;
    return [sort @$names];
}

# Find the commit that introduced the exact published manifest. Walk only
# completed publication history, never an unacknowledged tip or a working tree.
sub specification {
    my ($ref,$pinned) = @_;
    my ($id,$revision) = ($ref//'') =~ /\Atelos:spec:([a-zA-Z0-9_.-]+):([1-9][0-9]{0,17})\z/
        or die "Expected --spec telos:spec:ID:REVISION\n";
    my $binding = ProjectSpecification::local_binding();
    die "Unknown Project specification\n" unless $binding->{state} eq 'published' && $binding->{spec_id} eq $id;
    my $row = ProjectSpecification::publication($id,$revision) or die "Unknown Project revision\n";
    my $doc = PortableSpecification::from_publication($binding->{project_id},$row);
    my $target = SpecificationPublication::tracking();
    die "Repository verification requires a tracked Specification branch\n" unless $target && $target->{head};
    die "Tracked Specification history was replaced\n"
        unless SpecificationGit::contains($target,$target->{head},SpecificationGit::head($target));
    if (defined $pinned) {
        die "Recorded specification commit is no longer retained\n" unless TelosObligations::object_id($pinned)
            && SpecificationGit::contains($target,$pinned,$target->{head});
        SpecificationGit::base_files($target,$pinned,$doc);
        return {ref=>$ref,digest=>$doc->{digest},commit=>$pinned};
    }
    my $path = $target->{prefix}.'specification.json';
    my $manifest = PortableSpecification::files($doc)->{'specification.json'};
    my $oid = SpecificationGit::git($target,$manifest,'hash-object','--stdin');
    my $changes = SpecificationGit::git($target,'','rev-list','--first-parent',$target->{head},'--',$path);
    for my $commit (split /\n/,$changes) {
        next unless SpecificationGit::git($target,'','ls-tree',$commit,'--',$path) eq "100644 blob $oid\t$path";
        SpecificationGit::base_files($target,$commit,$doc);
        return {ref=>$ref,digest=>$doc->{digest},commit=>$commit};
    }
    die "No tracked Git publication for $ref\n";
}

sub target {
    my ($members,$name) = @_;
    my $entry = $members->{$name} or die "Missing repository '$name'\n";
    my $path = Runs::project().'/'.encode_utf8($entry->{path});
    return SpecificationGit::target($path,$entry->{branch},0);
}

sub implementation {
    my ($members,$name,$seen,$grants) = @_;
    my $target = target($members,$name);
    $grants->{$name} = TelosObligations::digest({entry=>$members->{$name},target=>$target})
        if $grants && $members->{$name}{repair_paths};
    return commit($target,$name,$seen);
}

sub commit {
    my ($target,$name,$seen) = @_;
    die "Duplicate repository '$name'\n" if $seen->{$target->{repository}}++;
    my $head = SpecificationGit::head($target,$name);
    die "Missing local commit for '$name'\n" unless length($head)
        && SpecificationGit::git($target,'','cat-file','-t',$head) eq 'commit';
    return $head;
}

sub candidate { 'repositories:'.TelosObligations::digest($_[0]) }

sub capture {
    my ($ref,$selection,$grants) = @_;
    local @ENV{qw(GIT_NO_LAZY_FETCH GIT_ALLOW_PROTOCOL GIT_OPTIONAL_LOCKS)} = (1,'',0);
    my $members = registry();
    my $names = names($selection // [keys %$members],$members);
    my $spec = specification($ref);
    my (%commits,%seen);
    $commits{$_} = implementation($members,$_,\%seen,$grants) for @$names;
    my $snapshot = {specification=>$spec,repositories=>\%commits};
    return {snapshot=>$snapshot,candidate=>candidate($snapshot)};
}

# An omitted observation scope conservatively depends on every member.
# Explicit subsets can preserve a finding when only a sibling advances.
sub scopes {
    my ($snapshot,$observations,$required) = @_;
    my $pins = $snapshot->{repositories};
    my (@links,%covered,%joint);
    for my $observation (@$observations) {
        my $scope = exists $observation->{repositories}
            ? names($observation->{repositories},$pins) : [sort keys %$pins];
        $covered{$_} = 1 for @$scope;
        if (exists $observation->{repositories} && @$scope == keys %$pins) {
            $joint{$_} = 1 for @{$observation->{obligations}};
        }
        push @links,{index=>scalar @links,repositories=>$scope};
    }
    die "Missing observation for repository '$_'\n" for grep { !$covered{$_} } sort keys %$pins;
    die "Missing joint observation for '$_'\n" for grep { !$joint{$_} } @{$required // []};
    return \@links;
}

# Applicability is a projection. Never rewrite a receipt or credit a new
# verification merely because some of its observations still apply.
sub review {
    my ($check) = @_;
    local @ENV{qw(GIT_NO_LAZY_FETCH GIT_ALLOW_PROTOCOL GIT_OPTIONAL_LOCKS)} = (1,'',0);
    my $snapshot = $check->{snapshot};
    my $pins = $snapshot->{repositories};
    my $spec = eval { specification($check->{spec},$snapshot->{specification}{commit}) };
    my $valid = $spec && candidate({specification=>$spec,repositories=>$pins}) eq $check->{candidate}
        && candidate($snapshot) eq $check->{candidate};
    my $members = eval { registry() };
    my (%seen,%changed,@missing);
    for my $name (sort keys %$pins) {
        my $now = $members && eval { implementation($members,$name,\%seen) };
        if (!$now) { push @missing,$name }
        elsif ($now ne $pins->{$name}) { $changed{$name} = $now }
    }
    my %affected = map { $_=>1 } (@missing,keys %changed);
    my @observations;
    for my $link (@{$check->{repository_scope} // []}) {
        my $finding = ($check->{observations} // [])->[$link->{index}];
        # Only successful legacy reports supplied scopes without outcomes.
        my $outcome = $finding ? $finding->{outcome}
            : ($check->{status}//'') eq 'verified' ? 'pass' : 'inconclusive';
        my $stale = !$valid || $outcome ne 'pass' || grep { $affected{$_} } @{$link->{repositories}};
        push @observations,{%$link,outcome=>$outcome,applicability=>$stale ? 'recheck' : 'unchanged'};
    }
    # During assessment only the snapshot is supplied. After assessment a
    # failed delivery still needs review even when no branch has moved.
    my $verified = !exists $check->{status} || $check->{status} eq 'verified';
    return {applicability=>($verified && $valid && !keys %affected ? 'unchanged' : 'recheck'),
        (!$valid ? (specification=>'unavailable') : ()),
        changed=>\%changed,unavailable=>\@missing,observations=>\@observations};
}

1;
