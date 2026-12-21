package WorkflowCatalog;
use strict;
use warnings;
use JSON::PP;
use ExecutorProfiles ();
use ProjectWorkflows ();
use Authorization ();
use TelosInterview ();
use Runs ();
use ServitorRunner ();
use TelosObligations ();
use WorkflowCheck ();
use WorkflowStore ();
use WorkflowSuccessor ();

sub digest { TelosObligations::digest($_[0]) }
sub fields { ExecutorProfiles::fields(@_) }

sub grant {
    my ($registry,$selection) = @_;
    my $grants = $registry->{installation} // {};
    die "Invalid installation grants\n" unless ref($grants) eq 'HASH';
    my $grant = $grants->{$selection} // die "Installation is not authorized for '$selection'\n";
    fields("installation grant for '$selection'",$grant,qw(executor_profiles checks));
    my $profiles = $grant->{executor_profiles};
    my %seen;
    die "Expected distinct executor profiles for '$selection'\n" unless ref($profiles) eq 'ARRAY'
        && !grep { !ExecutorProfiles::name($_) || $seen{$_}++ } @$profiles;
    return $grant unless exists $grant->{checks};
    require WorkflowJob;
    my $checks = $grant->{checks};
    die "Expected named checks for '$selection'\n" unless ref($checks) eq 'HASH';
    my %checks;
    for my $name (sort keys %$checks) {
        die "Invalid check name\n" unless ExecutorProfiles::name($name);
        WorkflowJob::validate_command($checks->{$name});
        $checks{$name} = digest($checks->{$name});
    }
    # The designer needs names and stable identities, never raw arguments.
    return {executor_profiles=>$profiles,checks=>\%checks};
}

sub intersection {
    my ($pinned,$current) = @_;
    my %permitted = map { $_=>1 } @{$pinned->{executor_profiles}};
    my $scope = {executor_profiles=>[grep { $permitted{$_} } @{$current->{executor_profiles}}]};
    for my $name (keys %{$pinned->{checks} // {}}) {
        my $digest = $pinned->{checks}{$name};
        $scope->{checks}{$name} = $digest if (($current->{checks}//{})->{$name}//'') eq $digest;
    }
    return $scope;
}

sub pin_stage {
    my ($stage) = @_;
    if (exists $stage->{workflow_select}) {
        fields('selection stage',$stage,'workflow_select');
        my $select = $stage->{workflow_select};
        fields('workflow_select',$select,qw(request_ref selections selected rejected handoff));
        if (exists $select->{handoff}) {
            fields('selection handoff',$select->{handoff},qw(inputs optional_inputs));
            WorkflowSuccessor::validate_inputs($select->{handoff});
        }
        WorkflowStore::name($select->{$_}) for qw(request_ref selected rejected);
        die "Selection requires distinct result transitions\n" if $select->{selected} eq $select->{rejected};
        my $names = $select->{selections};
        my %seen;
        die "Expected distinct selectable workflows\n" unless ref($names) eq 'ARRAY' && @$names
            && !grep { !TelosObligations::token($_) || $seen{$_}++ } @$names;
        return;
    }
    fields('installation stage',$stage,'workflow_install');
    my $install = $stage->{workflow_install};
    fields('workflow_install',$install,qw(request_ref selections installed rejected));
    WorkflowStore::name($install->{$_}) for qw(request_ref installed rejected);
    die "Installation requires distinct result transitions\n" if $install->{installed} eq $install->{rejected};
    my $names = delete $install->{selections};
    my $registry = ProjectWorkflows::registry();
    die "Expected a list of writable selections\n" unless ref($names) eq 'ARRAY' && @$names;
    for my $name (@$names) {
        die "Invalid or duplicate installation selection\n"
            unless TelosObligations::token($name) && !exists $install->{scope}{$name};
        $install->{scope}{$name} = grant($registry,$name);
    }
}

sub has_stage {
    my ($artifact,$matches) = @_;
    return 1 if grep { ref($_) eq 'HASH' && $matches->($_) } values %{$artifact->{policy}{states}};
    return scalar grep { has_stage($_,$matches) } values %{$artifact->{children} // {}};
}

sub selected {
    my ($registry,$name) = @_;
    my $source = $registry->{workflows}{$name};
    return unless exists $registry->{workflows}{$name};
    die "Invalid selection '$name'\n" unless TelosObligations::text($source);
    my $artifact = ProjectWorkflows::read_artifact($source);
    # A replacement followed by restoration is still a new selection.
    my $head = ($registry->{installation_heads} // {})->{$name};
    my @revision = ($source,$artifact,$head);
    my %checks;
    for my $stage (values %{$artifact->{policy}{states}}) {
        next unless ref($stage) eq 'HASH' && exists $stage->{check};
        my $check = $stage->{check};
        die "Invalid named check in '$name'\n" unless ExecutorProfiles::name($check);
        $checks{$check} = ProjectWorkflows::checks($registry,$name)->{$check};
    }
    push @revision,\%checks if keys %checks;
    push @revision,$registry->{verification} if $registry->{verification} && has_stage($artifact,sub { $_[0]{delivery_check} });
    push @revision,{read_only=>$registry->{read_only}}
        if $registry->{read_only} && has_stage($artifact,\&ExecutorProfiles::read_only_stage);
    return {source=>$source,artifact=>$artifact,revision=>digest(\@revision)};
}

sub catalog {
    my $registry = ProjectWorkflows::registry();
    my $examples = $registry->{examples} // ServitorRunner::read_record("$TelosInterview::root/bundles/examples.json");
    die "Invalid workflow examples\n" unless ref($examples) eq 'HASH';
    my $catalog = {version=>1,workflows=>{},examples=>{},installation=>{}};
    $catalog->{verification} = $registry->{verification} if $registry->{verification};
    $catalog->{read_only} = $registry->{read_only} if $registry->{read_only};
    for my $name (sort keys %{$registry->{workflows}}) {
        $catalog->{workflows}{$name} = selected($registry,$name);
    }
    for my $name (sort keys %$examples) {
        my $source = $examples->{$name};
        die "Invalid example '$name'\n" unless TelosObligations::token($name) && TelosObligations::text($source);
        $catalog->{examples}{$name} = {source=>$source,artifact=>ProjectWorkflows::read_artifact($source)};
    }
    for my $name (sort keys %{$registry->{installation} // {}}) {
        die "Invalid installation selection\n" unless TelosObligations::token($name);
        $catalog->{installation}{$name} = grant($registry,$name);
    }
    return $catalog;
}

sub context {
    my ($policy,$instance) = @_;
    my $view = catalog();
    my (%selectable,%writable);
    for my $stage (values %{$policy->{states}}) {
        if (my $select = $stage->{workflow_select}) {
            $selectable{$_}=1 for @{$select->{selections}};
        }
        if (my $install = $stage->{workflow_install}) {
            for my $name (keys %{$install->{scope}}) {
                my $current = $view->{installation}{$name} or next;
                $writable{$name} = intersection($install->{scope}{$name},$current);
            }
        }
    }
    $view->{selectable} = [sort keys %selectable];
    $view->{writable} = \%writable;
    my $id = Authorization::binding_id($instance);
    $view->{run} = Authorization::balance($id)->[0] if $id;
    if (-f Runs::project().'/.servitor/executors.json') {
        my $profiles = ExecutorProfiles::catalog();
        for my $name (sort keys %{$profiles->{profiles}}) {
            my ($routes,$blocked) = ExecutorProfiles::inspect($profiles,$name,1);
            $view->{profiles}{$name} = {routes=>$routes,blocked=>$blocked};
        }
    }
    my $root = Runs::project();
    opendir my $dir,$root or die "Inspect project: $!\n";
    my @entries = sort grep { !/^\./ } readdir($dir);
    $view->{project} = {root=>$root,entries=>[splice(@entries,0,100)],remaining=>scalar @entries};
    # Other executions are context, never sources of inputs or Run authority.
    my @active;
    for my $visit (TelosInterview::rows('workflow','instance','list','--active')) {
        next if $visit->{id} eq $instance->{id};
        my %brief = map { $_=>$visit->{$_} } qw(id definition revision state sequence);
        $brief{spec} = $visit->{refs}{spec} if defined $visit->{refs}{spec};
        push @active,\%brief;
    }
    $view->{active} = \@active;
    return $view;
}

sub decision {
    my ($s) = @_;
    fields('decision stage',$s,'decision');
    my $d = $s->{decision};
    fields('decision',$d,qw(prompt prompt_ref subject subject_ref preview preview_ref preview_refs text_label choices));
    die "Expected a decision prompt\n" unless TelosObligations::text($d->{prompt}) || TelosObligations::token($d->{prompt_ref});
    for my $field (qw(prompt preview subject text_label)) {
        die "Invalid decision $field\n" if exists $d->{$field} && !TelosObligations::text($d->{$field});
        WorkflowStore::name($d->{"${field}_ref"}) if exists $d->{"${field}_ref"};
    }
    my %choices;
    for my $choice (@{$d->{choices} // []}) {
        fields('decision choice',$choice,qw(id label edge text text_ref bind_subject bind_preview));
        my $id = WorkflowStore::name($choice->{id});
        die "Invalid decision choice '$id'\n" if $choices{$id}++ || !TelosObligations::text($choice->{label})
            || ($choice->{text}//'none') !~ /\A(?:none|required|optional)\z/;
        my %bound;
        $bound{WorkflowStore::name($choice->{text_ref})}=1 if ($choice->{text}//'none') ne 'none';
        for my $key (qw(subject preview)) {
            next unless exists $choice->{"bind_$key"};
            die "Missing decision $key\n" unless grep { exists $d->{$_} }
                ($key,$key.'_ref',($key eq 'preview' ? 'preview_refs' : ()));
            die "Duplicate decision binding\n" if $bound{WorkflowStore::name($choice->{"bind_$key"})}++;
        }
    }
}

# Project-owned workflows can have privileged stages. Generated workflows
# get a closed set of declarations. Check before path resolution or pinning.
sub permitted {
    my ($artifact,$prior,$grant) = @_;
    fields('candidate',$artifact,qw(version id definition policy triggers subscriptions));
    for my $field (qw(triggers subscriptions)) {
        my $original = $prior ? $prior->{artifact}{$field} : undef;
        die "Installation cannot change $field\n"
            unless digest($artifact->{$field} // []) eq digest($original // []);
    }
    die "Installation cannot assume a subscription preparer\n"
        if grep { exists $_->{prepare} } @{$artifact->{subscriptions} // []};
    fields('candidate policy',$artifact->{policy},qw(states presentation));
    my $stages = $artifact->{policy}{states};
    die "Expected candidate stages\n" unless ref($stages) eq 'HASH' && keys %$stages;
    # Retention is safe only when every start is scoped to one delivery.
    # An ordinary designer might otherwise be rewired to skip its gates.
    my @subscriptions = @{$artifact->{subscriptions} // []};
    my $scoped = @subscriptions && !@{$artifact->{triggers} // []}
        && !grep { ($_->{scope}//'') ne 'stalled_delivery' } @subscriptions;
    my %allowed = map { $_=>1 } @{$grant->{executor_profiles}};
    for my $name (sort keys %$stages) {
        my $s = $stages->{$name};
        # A replacement may retain an existing catalog capability in its
        # original slot. Never let a generated workflow mint or expand one.
        my $old = $prior && $scoped ? $prior->{artifact}{policy}{states}{$name} : undef;
        if ($old && ($old->{workflow_install} || $old->{workflow_select})
            && digest($old) eq digest($s)) {
            next;
        }
        if (ref($s) eq 'HASH' && exists $s->{check}) {
            fields("stage '$name'",$s,qw(check outcomes));
            die "Unauthorized check at '$name'\n" unless ExecutorProfiles::name($s->{check})
                && $grant->{checks} && exists $grant->{checks}{$s->{check}};
            next;
        }
        fields("stage '$name'",$s,qw(executor_profile prompt outcomes include_history recovery decision delivery_check workflow_catalog requires_capabilities));
        if (exists $s->{workflow_catalog}) {
            die "Installation cannot add catalog access\n"
                unless $old && $old->{workflow_catalog} && $s->{recovery}{read_only};
        }
        if (exists $s->{decision}) {
            decision($s);
            next;
        }
        my $profile = $s->{executor_profile};
        die "Unauthorized executor profile at '$name'\n" unless ExecutorProfiles::name($profile) && $allowed{$profile};
        die "Expected outcomes at '$name'\n" unless ref($s->{outcomes}) eq 'HASH' && keys %{$s->{outcomes}}
            && !grep { !defined } values %{$s->{outcomes}};
        die "Invalid outcome at '$name'\n" if grep { $_ eq 'executor_error' || !/\A[a-zA-Z0-9_-]+\z/ } keys %{$s->{outcomes}};
        die "Invalid stage prompt\n" if exists $s->{prompt} && !TelosObligations::text($s->{prompt});
        die "Expected boolean include_history\n" if exists $s->{include_history} && !JSON::PP::is_bool($s->{include_history});
        if (exists $s->{recovery}) {
            fields('recovery',$s->{recovery},qw(read_only attempt_timeout_seconds timeout_retries));
            die "Recovery must be read-only\n" unless $s->{recovery}{read_only};
        }
    }
}

sub check {
    my ($root,$validate,$registry,$selection,$artifact,$prior,$scope) = @_;
    die "Invalid installation selection\n" unless TelosObligations::token($selection);
    my $grant = grant($registry,$selection);
    if ($scope) {
        die "Selection outside pinned installation scope\n" unless exists $scope->{$selection};
        $grant = intersection($scope->{$selection},$grant);
    }
    permitted($artifact,$prior,$grant);
    # Normalization resolves local paths and annotates the policy. Keep
    # those details out of the portable artifact and its digest.
    my $copy = ProjectWorkflows::normalize_artifact(decode_json(encode_json($artifact)),Runs::project(),$selection,
        ProjectWorkflows::bindings($registry,$selection));
    my ($prepared,$stages) = WorkflowCheck::prepare_artifact($root,'candidate',$selection,$validate,$copy);
    my %terminal = map { $_=>1 } @{$copy->{definition}{terminal} // []};
    for my $state (@{$copy->{definition}{states}}) {
        die "No candidate stage for '$state'\n" unless $terminal{$state} || $copy->{policy}{states}{$state};
    }
    return {ok=>JSON::PP::true,selection=>$selection,expected=>($prior ? $prior->{revision} : undef),
        digest=>digest($artifact),definition=>$prepared->{policy}{definition},stages=>$stages};
}

1;
