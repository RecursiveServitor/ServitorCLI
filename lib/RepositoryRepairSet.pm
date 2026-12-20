package RepositoryRepairSet;
use strict;
use warnings;
use JSON::PP ();
use RepositoryEvidence ();
use RepositoryRepair ();
use SpecificationGit ();
use TelosObligations ();

sub validate {
    my ($effect) = @_;
    my $members = RepositoryEvidence::registry();
    my $names = RepositoryEvidence::names($effect->{repositories},$members);
    die "Repository repair set requires edit input and explicit Project grants\n"
        unless ($effect->{inputs}{edit}//'') eq 'edit'
            && !grep { !$members->{$_}{repair_paths} } @$names;
}

sub edits {
    my ($intent) = @_;
    my $edits = JSON::PP->new->decode($intent->{inputs}{edit}//'');
    die "Expected edits by repository\n" unless ref($edits) eq 'HASH' && keys %$edits;
    my %allowed = map { $_=>1 } @{$intent->{repositories}};
    for my $name (keys %$edits) {
        die "Repository outside repair policy\n" unless $allowed{$name};
        die "Expected a nonempty edit list for '$name'\n"
            unless ref($edits->{$name}) eq 'ARRAY' && @{$edits->{$name}};
    }
    return $edits;
}

sub bind {
    my ($data,@args) = @_;
    my $intent = $data->{effect};
    my $edits = edits($intent);
    RepositoryRepair::bind($data,@args,[sort keys %$edits]);
    # Freeze commit metadata before the first Git operation. Rebuilding
    # a pruned, unreferenced object must yield the recorded OID.
    $intent->{repair}{timestamp} = time;
    delete $intent->{plan};
}

sub files {
    my ($target,$entry,$parent,$edits) = @_;
    my (%paths,%files);
    for my $edit (@$edits) {
        RepositoryRepair::validate_edit($entry,$edit);
        push @{$paths{$edit->{path}}},$edit;
    }
    for my $path (sort keys %paths) {
        $files{$path} = [RepositoryRepair::prepare($target,$parent,@{$paths{$path}})];
    }
    return \%files;
}

sub stage {
    my ($intent,$name,$target,$parent,$files) = @_;
    my %body = %$intent;
    delete $body{plan};
    my $work = $intent->{repair}{initial}{requested_work};
    my $message = "Repair $name for $work\n\nServitor-Intent: ".TelosObligations::digest(\%body);
    local $ENV{GIT_AUTHOR_DATE} = local $ENV{GIT_COMMITTER_DATE} = "\@$intent->{repair}{timestamp} +0000";
    return RepositoryRepair::stage_commit($target,$parent,$files,$message);
}

# All branch updates for a set use the original operation ID. A marker
# proves that this operation moved the branch, even after a lost reply.
sub execute {
    my ($intent,$op) = @_;
    local @ENV{qw(GIT_NO_LAZY_FETCH GIT_ALLOW_PROTOCOL GIT_OPTIONAL_LOCKS)} = (1,'',0);
    my ($id,$repair,$plan) = @$intent{qw(operation_id repair plan)};
    die "Expected bound repair set\n" unless $repair && TelosObligations::token($id);
    my ($initial,$snapshot) = @$repair{qw(initial snapshot)};
    die "Invalid repair candidate\n" unless RepositoryEvidence::candidate($snapshot) eq $intent->{candidate};
    my $edits = edits($intent);
    my @names = sort keys %$edits;
    die "Repair set differs from pinned grants\n"
        unless RepositoryRepair::same(\@names,[sort keys %{$repair->{grants}}]);
    die "Invalid repair plan\n" if ($op eq 'advance' && !$plan) || ($op eq 'prepare' && $plan)
        || ($plan && !RepositoryRepair::same(\@names,[sort keys %$plan]));
    my $members = RepositoryEvidence::registry();
    my $marker = 'refs/servitor/repairs/'.TelosObligations::digest([$id]);
    my %expected = %{$snapshot->{repositories}};
    my (%targets,%files,%landed,@pending);
    for my $name (@names) {
        my $target = $targets{$name} = RepositoryEvidence::target($members,$name);
        my $entry = $members->{$name};
        die "Project repair grant changed for '$name'\n" unless $entry->{repair_paths}
            && TelosObligations::digest({entry=>$entry,target=>$target}) eq $repair->{grants}{$name};
        my $parent = $expected{$name} or die "Unreviewed repair target '$name'\n";
        my $oid = SpecificationGit::git($target,'','for-each-ref','--format=%(objectname)',$marker);
        if ($oid) {
            die "Conflicting repair receipt for '$name'\n"
                unless $plan && TelosObligations::object_id($oid) && $oid eq $plan->{$name}{commit}
                    && $parent eq $plan->{$name}{parent};
            $landed{$name} = $expected{$name} = $oid;
        } else {
            SpecificationGit::writable($target);
            $files{$name} = files($target,$entry,$parent,$edits->{$name});
            push @pending,$name;
        }
    }
    if (!@pending) {
        my $result = {%$snapshot,repositories=>\%expected};
        return {state=>'present',target=>$intent->{target},candidate=>$intent->{candidate},
            release=>RepositoryEvidence::candidate($result),snapshot=>$result,commits=>$plan,
            review=>$repair->{review},proposal=>$repair->{proposal}};
    }
    RepositoryRepair::authorize($initial,[values %targets]);
    my $current = RepositoryEvidence::capture($initial->{spec},[keys %expected]);
    die "Repair inputs changed during coordinated publication\n"
        unless RepositoryRepair::same($current->{snapshot},{%$snapshot,repositories=>\%expected});

    if ($op eq 'prepare') {
        # Only unreferenced objects until the controller persists the plan.
        my %commits;
        for my $name (@names) {
            my $parent = $expected{$name};
            my $commit = stage($intent,$name,$targets{$name},$parent,$files{$name});
            $commits{$name} = {parent=>$parent,commit=>$commit,paths=>[sort keys %{$files{$name}}]};
        }
        return {state=>'prepared',plan=>\%commits};
    }
    return {state=>'absent'} unless $plan;
    if ($op eq 'advance') {
        my $name = shift @pending;
        my $target = $targets{$name};
        my $parent = $expected{$name};
        my $commit = stage($intent,$name,$target,$parent,$files{$name});
        die "Prepared repair changed for '$name'\n"
            unless $plan->{$name}{parent} eq $parent && $plan->{$name}{commit} eq $commit;
        RepositoryRepair::publish($target,$parent,$commit,$marker);
        $landed{$name} = $commit;
    }
    return {state=>'pending',landed=>\%landed,pending=>\@pending};
}

1;
