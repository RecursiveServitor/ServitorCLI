package ProjectInit;
use strict;
use warnings;
use Cwd qw(abs_path getcwd);
use Encode qw(decode FB_CROAK);
use Fcntl qw(LOCK_EX);
use File::Basename qw(dirname);
use File::Copy qw(copy);
use File::Path qw(make_path);
use File::Temp qw(tempdir);
use File::Compare qw(compare);
use JSON::PP;
use ExecutorProfiles ();
use ProjectWorkflows ();
use ProviderAdapter ();
use ResourceConfig ();
use RunGrants ();
use Runs ();
use WorkflowCheck ();
use WorkflowCatalog ();

my $json = JSON::PP->new->canonical->ascii->pretty;

sub object {
    my ($path) = @_;
    my $value = eval { ResourceConfig::read_object($path) };
    die "$path: $@" if $@;
    return $value;
}

# Only relative file names inside the bundle and project configuration.
# Refuse symlinks even when their targets happen to have identical bytes.
sub path {
    my ($base,$name) = @_;
    die "Invalid bundle path\n" unless defined($name) && !ref($name)
        && $name =~ m{\A[a-zA-Z0-9_][a-zA-Z0-9_.-]*(?:/[a-zA-Z0-9_][a-zA-Z0-9_.-]*)*\z};
    my $file = $base;
    for my $part (split m{/},$name) {
        die "Expected directory $file\n" if -l $file || (-e $file && !-d _);
        $file .= "/$part";
    }
    die "Expected regular file $file\n" if -l $file || (-e $file && !-f _);
    return $file;
}

sub add_source {
    my ($plan,$name,$file) = @_;
    die "Missing bundle file $file\n" unless -f $file;
    die "Duplicate or reserved bundle file $name\n"
        if exists $plan->{$name} || $name eq 'init.json' || $name eq 'executors.json';
    $plan->{$name} = {source=>$file,executable=>-x $file};
}

sub sources {
    my ($source,$files,$plan) = @_;
    die "Expected bundle file list\n" unless ref($files) eq 'ARRAY';
    for my $name (@$files) {
        add_source($plan,$name,path($source,$name));
    }
}

# Normalize CLI values before computing the immutable Project creation request.
# Omitted settings must stay absent, including on replay of older requests.
sub project_route_options {
    my ($options) = @_;
    for my $field (qw(model effort)) {
        next unless exists $options->{$field};
        my $values = $options->{$field};
        die "Specify --$field only once\n" unless @$values == 1;
        my $value = decode('UTF-8',$values->[0],FB_CROAK);
        die "Invalid --$field\n" if $value =~ /^-/ || $value !~ /\S/ || $value =~ /[\x00-\x1f\x7f]/;
        $options->{$field} = $value;
    }
    my $yes = delete $options->{'git-write'} // 0;
    my $no = delete $options->{'no-git-write'} // 0;
    die "Specify --git-write or --no-git-write only once\n" if $yes + $no > 1;
    $options->{git_write} = $yes ? JSON::PP::true : JSON::PP::false if $yes || $no;
}

# Options configure the shipped read-only design visit only. Do not grant
# retries to other workflows or expand the scope of a Project ceiling.
sub setup_options {
    my ($options) = @_;
    my ($seconds,$retries) = @$options{qw(setup-timeout-seconds setup-timeout-retries)};
    return unless defined $seconds || defined $retries;
    die "Expected --setup-timeout-seconds with a positive integer of up to nine digits\n"
        unless defined $seconds && $seconds =~ /\A[1-9][0-9]{0,8}\z/;
    $retries //= 0;
    die "Expected --setup-timeout-retries with a nonnegative integer of up to nine digits\n"
        unless $retries =~ /\A(?:0|[1-9][0-9]{0,8})\z/;
    return {attempt_timeout_seconds=>0+$seconds,timeout_retries=>0+$retries};
}

sub verification_options {
    my ($options) = @_;
    my ($seconds,$retries) = @$options{qw(verification-timeout-seconds verification-timeout-retries)};
    return unless defined $seconds || defined $retries;
    die "Expected --verification-timeout-seconds with a positive integer of up to nine digits\n"
        unless defined $seconds && $seconds =~ /\A[1-9][0-9]{0,8}\z/;
    die "Expected --verification-timeout-retries with a nonnegative integer of up to nine digits\n"
        if defined $retries && $retries !~ /\A(?:0|[1-9][0-9]{0,8})\z/;
    return {attempt_timeout_seconds=>0+$seconds,
        (defined $retries ? (timeout_retries=>0+$retries) : ())};
}

sub plan {
    my ($root,$bundle,$dir,$options) = @_;
    my $file = path($dir,'init.json');
    my $old = -e $file ? object($file) : undef;
    # A receipt is project data. Never use it as an arbitrary bundle path.
    $bundle //= $old && ($old->{bundle}//'') eq 'starter-v1'
        ? "$root/bundles/starter-v1" : "$root/bundles/starter-v2";
    my $manifest = object(path($bundle,'manifest.json'));
    my ($id,$profile,$presets) = @$manifest{qw(id profile presets)};
    die "Invalid bundle manifest.json (expected version 1)\n"
        unless encode_json($manifest->{version}) eq '1' && ExecutorProfiles::name($id)
        && ExecutorProfiles::name($profile) && ref($presets) eq 'HASH';
    if ($old) {
        die "Conflicting installation in $file\n"
            unless ($old->{version}//0) eq '1' && ($old->{bundle}//'') eq $id &&
                ExecutorProfiles::name($old->{provider}) && ref($old->{files}) eq 'ARRAY';
    }
    my $preset = $options->{preset} // ($old && $old->{preset});
    $preset //= $manifest->{default_preset} unless $old || defined $options->{provider};
    my $provider = $options->{provider} // ($old && $old->{provider}) // $manifest->{provider};
    my %plan;
    sources("$bundle/files",$manifest->{files},\%plan);
    # Map shipped content to editable files without maintaining duplicate
    # workflow definitions or role texts in each starter.
    my $assets = $manifest->{assets} // {};
    die "Expected bundle assets map\n" unless ref($assets) eq 'HASH';
    for my $name (sort keys %$assets) {
        path($dir,$name);
        add_source(\%plan,$name,path("$root/workflows",$assets->{$name}));
    }
    die "Bundle must supply workflows.json\n" unless exists $plan{'workflows.json'};
    my $verification = verification_options($options);
    unless ($old && -e path($dir,'workflows.json')) {
        # The receipt is published before the registry. Recover its policy
        # even if the acknowledgement was lost and the flags are omitted.
        $verification = $old->{verification} if $old && exists $old->{verification};
        if ($verification) {
            my $registry = object($plan{'workflows.json'}{source});
            $registry->{verification} = $verification;
            $plan{'workflows.json'} = {data=>$registry};
        }
    }
    if (defined $preset) {
        die "Unknown preset '$preset' in $bundle/manifest.json\n"
            unless ExecutorProfiles::name($preset) && ref($presets->{$preset}) eq 'HASH';
        my $config = $presets->{$preset};
        $provider = $config->{provider};
        die "Invalid prerequisites for preset $preset\n" unless ref($config->{requires}) eq 'ARRAY';
        for my $command (@{$config->{requires}}) {
            die "Preset '$preset' requires '$command' on PATH. Install it or select --provider NAME.\n"
                unless ExecutorProfiles::name($command) && WorkflowCheck::executable($command);
        }
        sources("$bundle/presets/$preset",$config->{files},\%plan);
    }
    die "Expected a provider name\n" unless ExecutorProfiles::name($provider);
    die "Provider selection conflicts with $file. Edit .servitor/executors.json to change routes.\n"
        if ($old && ($provider ne $old->{provider} || ($preset//'') ne ($old->{preset}//'')))
            || (defined $options->{provider} && defined $preset);
    my $subscription = $options->{subscription} || ($old && $old->{subscription});
    if ($subscription) {
        die "Subscription selection conflicts with $file\n" if defined $preset || ($old && !$old->{subscription});
        die "Bundle already supplies resource policy\n" if exists $plan{'resources.json'} || exists $plan{'run-defaults.json'};
        $plan{'resources.json'} = {data=>{version=>1,providers=>{$provider=>'subscription'},resources=>{subscription=>{}}}};
        $plan{'run-defaults.json'} = {data=>{version=>1,grants=>{subscription=>{access=>'subscription'}}}};
    }
    my $adapter = "providers/$provider";
    if (defined $preset && !$old && (-e "$dir/$adapter" || -l "$dir/$adapter")) {
        die "Preset '$preset' would be shadowed by $dir/$adapter. Select the project adapter with --provider $provider.\n";
    }
    if (defined $options->{executable}) {
        my $source = abs_path($options->{executable});
        die "Expected an executable file at $options->{executable}\n" unless $source && -f $source && -x _;
        die "Duplicate bundle file $adapter\n" if exists $plan{$adapter};
        $plan{$adapter} = {source=>$source,executable=>1};
    } elsif ($old && grep { $_ eq $adapter } @{$old->{files}}) {
        my $source = path($dir,$adapter);
        die "Missing $source. Supply --provider $provider --executable PATH to restore it.\n" unless -f $source;
        $plan{$adapter} = {source=>$source,executable=>1};
    }
    my $deadline = setup_options($options);
    if ($deadline) {
        my $name = 'workflows/setup.json';
        die "Bundle does not supply the read-only Setup design stage\n" unless $plan{$name};
        unless ($old) {
            my $artifact = object($plan{$name}{source});
            my $design = $artifact->{policy}{states}{design};
            die "Expected a read-only Setup design stage\n" unless ExecutorProfiles::read_only_stage($design);
            $design->{recovery} = {%{$design->{recovery}},%$deadline};
            $plan{$name} = {data=>$artifact};
        }
    }
    die "--git-write and --no-git-write require the bundled Codex, agy or Verda adapter\n"
        if exists $options->{git_write} && ($provider !~ /\A(?:codex|agy|verda)\z/ || exists $plan{$adapter} || -e "$dir/$adapter");
    my @explicit = grep { exists $options->{$_} } qw(model effort git_write);
    my $route = {provider=>$provider, map { $_=>$options->{$_} } @explicit};
    if (defined $preset && defined $presets->{$preset}{model}) {
        $route->{model} //= $presets->{$preset}{model};
        ExecutorProfiles::validate_settings("preset $preset",$route);
    }
    if ($old && @explicit) {
        my $record = object(path($dir,'executors.json'));
        my $current = ExecutorProfiles::parse($record)->{$profile}[0];
        for my $field ('provider',@explicit) {
            my $value = $current->{$field};
            $value //= JSON::PP::false if $field eq 'git_write';
            die "Conflicting $field. Edit $dir/executors.json to change the route.\n"
                unless $json->encode($value) eq $json->encode($route->{$field});
        }
    }
    $plan{'executors.json'} = {data=>{version=>1,executors=>{$profile=>{providers=>[$route]}}}};
    my $receipt = {version=>1,bundle=>$id,provider=>$provider,files=>[sort keys %plan]};
    $receipt->{preset} = $preset if defined $preset;
    $receipt->{subscription} = JSON::PP::true if $subscription;
    $receipt->{verification} = $verification if $verification;
    $plan{'init.json'} = {data=>$receipt};
    return (\%plan,$old,$receipt,$deadline,$route);
}

# Make the staged files visible to the ordinary project readers alongside
# existing files. Unrelated paths are referenced only in the scratch view.
sub overlay {
    my ($from,$to) = @_;
    opendir my $dh,$from or die "Inspect $from: $!\n";
    for my $name (readdir $dh) {
        next if $name eq '.' || $name eq '..' || $name eq '.git';
        my ($src,$dst) = ("$from/$name","$to/$name");
        if (!-e $dst && !-l $dst) {
            symlink $src,$dst or die "Stage $src: $!\n";
        } elsif (-d $dst && !-l $dst && -d $src && !-l $src) {
            overlay($src,$dst);
        }
    }
}

sub validate {
    my ($root,$project,$stage,$names) = @_;
    # Keep both the checkout and all project databases out of static checks.
    my $tmp = tempdir('servitor-check-XXXXXXXX',DIR=>'/tmp',CLEANUP=>1);
    my $view = "$tmp/project";
    make_path("$view/.servitor");
    for my $name (@$names) {
        my $file = "$view/.servitor/$name";
        make_path(dirname($file));
        symlink "$stage/$name",$file or die "Stage $name: $!\n";
    }
    overlay($project,$view);
    local %ENV = (%ENV,XDG_STATE_HOME=>"$tmp/state",TMPDIR=>$tmp);
    delete @ENV{qw(SERVITOR_CONTROL_PROJECT SERVITOR_PROVIDER_PROJECT SERVITOR_PROVIDER_WORKSPACE)};
    my $cwd = getcwd();
    chdir $view or die "Enter validation project: $!\n";
    my ($setup,$verification);
    my $ok = eval {
        my %instructions;
        my $registry = ProjectWorkflows::configuration(\%instructions);
        $verification = $registry->{verification};
        if (my $artifact = $registry->{workflows}{setup}) {
            my $design = $artifact->{policy}{states}{design};
            $setup = ExecutorProfiles::read_only_deadline($design)
                if ExecutorProfiles::read_only_stage($design);
        }
        ProjectWorkflows::composer_configuration($registry);
        ProjectWorkflows::delivery_selection($registry);
        ProjectWorkflows::exclusive_routes($registry);
        WorkflowCatalog::catalog() if exists $registry->{examples};
        for my $entry (values %instructions) {
            my $path = $entry->{path};
            die "Missing $entry->{kind} file $path\n" unless -f $path && -r _;
        }
        my $catalog = ExecutorProfiles::catalog();
        RunGrants::resolve($view,{});
        if (my $recovery = $registry->{recovery}) {
            if (defined(my $name = $recovery->{executor_profile})) {
                my (undef,$blocked) = ExecutorProfiles::inspect($catalog,$name);
                die "Recovery provider '$_' is unavailable\n" for keys %{$blocked->{providers}};
            } elsif (!ProviderAdapter::available($recovery->{provider})) {
                die "Recovery provider '$recovery->{provider}' is unavailable\n";
            }
        }
        for my $name (sort keys %{$registry->{workflows}}) {
            my ($status,$out,$err) = WorkflowCheck::command('',"$root/servitor",'workflow','check',$name);
            die "Workflow '$name': ".((eval { decode_json($out)->{error} }) || $err || 'validation failed')."\n"
                if $status;
        }
        1;
    };
    my $error = $@;
    chdir $cwd or die "Restore directory: $!\n";
    if (!$ok) {
        $error =~ s/\Q$view\E/$project/g;
        die "Staged project validation failed: $error";
    }
    return ($setup,$verification);
}

sub materialize {
    my ($path,$entry) = @_;
    make_path(dirname($path));
    if ($entry->{source}) {
        copy($entry->{source},$path) or die "Copy $entry->{source}: $!\n";
    } else {
        open my $fh,'>:raw',$path or die "$path: $!\n";
        print {$fh} $json->encode($entry->{data}) or die "$path: $!\n";
        close $fh or die "$path: $!\n";
    }
    chmod($entry->{executable} ? 0700 : 0600,$path) or die "Set mode on $path: $!\n";
}

# Publish complete files only. A retry recognizes matching bytes from an
# interrupted copy before the receipt exists. The registry goes live last.
sub publish {
    my ($dir,$stage,$pending) = @_;
    unless (-e $dir || -l $dir) {
        rename($stage,$dir) or die "Install $dir: $!\n";
        return;
    }
    for my $name (@$pending) {
        my $file = path($dir,$name);
        make_path(dirname($file));
        link("$stage/$name",$file) or die "Cannot install $file without replacing an existing file: $!\n";
    }
}

sub install {
    my ($root,$bundle,$options) = @_;
    my $requested_verification = verification_options($options);
    my $project = Runs::project();
    my $dir = "$project/.servitor";
    die "Expected directory $dir\n" if -l $dir || (-e $dir && !-d _);
    die "Missing sqlite3 on PATH for workflow validation\n" unless WorkflowCheck::executable('sqlite3');
    die "Missing git on PATH for this checkout\n" if -e "$project/.git" && !WorkflowCheck::executable('git');
    open my $lock,'<',$project or die "Open project $project: $!\n";
    flock($lock,LOCK_EX) or die "Lock project $project: $!\n";
    my ($plan,$old,$receipt,$requested,$route) = plan($root,$bundle,$dir,$options);
    my %managed = $old ? (map { $_=>1 } (@{$old->{files}},'init.json')) : ();
    my $stage = tempdir('.servitor-init-XXXXXXXX',DIR=>$project,CLEANUP=>1);
    my @names = (sort(grep { $_ ne 'init.json' && $_ ne 'workflows.json' } keys %$plan),
        'init.json','workflows.json');
    my (@pending,@kept,@warnings);
    for my $name (@names) {
        my $file = path($dir,$name);
        my $entry = $plan->{$name};
        if ($managed{$name}) {
            if (-e $file) {
                push @kept,$name;
                next;
            }
            # The receipt follows all assets. Only the registry may still
            # be pending. Never silently reinstate a deleted grant file.
            unless ($name eq 'workflows.json' || (defined $options->{executable}
                    && $name eq "providers/$receipt->{provider}")) {
                push @warnings,"Previously installed $file was removed. Leaving it absent.";
                next;
            }
        }
        materialize("$stage/$name",$entry);
        if (-e $file) {
            die "Conflict at $file. Existing files are never replaced.\n"
                if compare($file,"$stage/$name") || ($entry->{executable} && !-x $file);
            push @kept,$name;
        } else {
            push @pending,$name;
        }
    }
    my ($setup,$verification) = validate($root,$project,$stage,\@pending);
    if ($requested) {
        die "Conflicting Setup recovery. Check $dir/workflows/setup.json and the workflows.json ceiling.\n"
            unless $json->encode($requested) eq $json->encode($setup);
    }
    if ($requested_verification) {
        die "Conflicting verification policy. Check $dir/workflows.json.\n"
            unless $json->encode($requested_verification) eq $json->encode($verification);
    }
    publish($dir,$stage,\@pending) if @pending;
    push @warnings,'Install at and start atd before scheduling provider calls.'
        unless WorkflowCheck::executable('at');
    push @warnings,'Install Node.js 22 or later to use servitor web.'
        unless WorkflowCheck::executable('node');
    return {project=>$project,bundle=>$receipt->{bundle},provider=>$receipt->{provider},
        (defined $receipt->{preset} ? (preset=>$receipt->{preset}) : ()),installed=>\@pending,
        (!$old ? (initial_route=>$route) : ()),
        preserved=>\@kept,warnings=>\@warnings,($setup ? (setup_recovery=>$setup) : ()),
        ($verification ? (verification=>$verification) : ())};
}

1;
