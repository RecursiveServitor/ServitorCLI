package ExecutorProfiles;
use strict;
use warnings;
use JSON::PP;
use ProviderAdapter ();
use ResourceConfig ();

my $json = JSON::PP->new->canonical->ascii;

sub fields {
    my ($where,$record,@names) = @_;
    die "Expected object for $where\n" unless ref($record) eq 'HASH';
    my %allowed = map { $_=>1 } @names;
    for my $field (sort keys %$record) {
        die "Unknown field '$field' in $where\n" unless $allowed{$field};
    }
}

# Check the JSON type before any operation can stringify a numeric scalar.
sub string {
    my ($value) = @_;
    return defined($value) && !ref($value) && $json->encode($value) =~ /\A"/;
}

sub name {
    my ($value) = @_;
    return string($value) && $value =~ /\A[a-z0-9]+(?:[-_][a-z0-9]+)*\z/;
}

sub validate_stage {
    my ($stage) = @_;
    die "Expected executor_profile name\n" unless name($stage->{executor_profile});
    for my $other (qw(provider provider_ref executor decision effect publish_ref publish_ref_input pinned_executor)) {
        die "Cannot combine executor_profile with $other\n" if exists $stage->{$other};
    }
}

sub validate_settings {
    my ($where,$route) = @_;
    fields($where,$route,qw(provider model effort git_write));
    if (exists $route->{git_write}) {
        die "git_write requires a boolean on a Codex, agy or Verda route in $where\n"
            unless ($route->{provider}//'') =~ /\A(?:codex|agy|verda)\z/ && JSON::PP::is_bool($route->{git_write});
    }
    die "Invalid provider in $where\n" unless name($route->{provider});
    for my $key (qw(model effort)) {
        next unless exists $route->{$key};
        my $value = $route->{$key};
        die "Invalid $key in $where\n" unless string($value)
            && $value =~ /\S/ && $value !~ /[\x00-\x1f\x7f]/;
    }
}

# Only invocation settings belong here. Resources remain an independent
# provider mapping, so different profiles cannot redefine a shared pool.
sub parse {
    my ($record) = @_;
    fields('executors.json',$record,qw(version executors));
    die "Expected executors.json version 1\n" unless $json->encode($record->{version}) eq '1';
    my $profiles = $record->{executors};
    die "Expected executors object in executors.json\n" unless ref($profiles) eq 'HASH';
    my %parsed;
    for my $id (sort keys %$profiles) {
        die "Invalid executor profile '$id'\n" unless name($id);
        my $profile = $profiles->{$id};
        fields("executor profile '$id'",$profile,qw(providers planning_profile repetition_profile));
        if (exists $profile->{repetition_profile}) {
            my $to=$profile->{repetition_profile};
            die "Invalid repetition profile for '$id'\n"
                unless name($to) && $to ne $id && ref($profiles->{$to}) eq 'HASH';
        }
        if (exists $profile->{planning_profile}) {
            my $target=$profile->{planning_profile};
            die "Invalid planning profile for '$id'\n"
                unless name($target) && ref($profiles->{$target}) eq 'HASH'
                    && !exists $profiles->{$target}{planning_profile};
        }
        my $routes = $profile->{providers};
        die "Expected ordered providers for executor profile '$id'\n"
            unless ref($routes) eq 'ARRAY' && @$routes;
        for my $i (0..$#$routes) {
            my $route = $routes->[$i];
            my $where = "executors.$id.providers[$i]";
            die "Expected object for $where\n" unless ref($route) eq 'HASH';
            my %settings = %$route;
            if (exists $settings{capabilities}) {
                require ExecutionCapabilities;
                ExecutionCapabilities::validate(delete $settings{capabilities});
                die "Bundled executors use a local Git probe and named browser checks\n"
                    if ($settings{provider}//'') =~ /\A(?:codex|agy|verda)\z/;
            }
            validate_settings($where,\%settings);
            push @{$parsed{$id}}, {%$route};
        }
    }
    return \%parsed;
}

# Pure policy. The caller supplies blockers observed for this snapshot.
# A provider-specific refusal does not exclude other users of its resource.
sub resolve {
    my ($routes,$blocked) = @_;
    my $providers = $blocked->{providers} // {};
    my $resources = $blocked->{resources} // {};
    return choose($routes,sub {
        my ($route) = @_;
        my @reasons = @{$providers->{$route->{provider}} // []};
        push @reasons, @{$resources->{$route->{resource}} // []}
            if defined $route->{resource};
        return \@reasons;
    });
}

# Admission supplies live checks lazily. Preview uses the same ordering
# without consulting the ledger or exercising a provider.
sub choose {
    my ($routes,$check) = @_;
    my @excluded;
    for my $route (@$routes) {
        my $reasons = $check->($route);
        return {selected=>$route,excluded=>\@excluded} unless @$reasons;
        push @excluded, {route=>$route,reasons=>$reasons};
    }
    return {selected=>undef,excluded=>\@excluded};
}

# Read a single configuration snapshot per check, including child workflows.
sub catalog {
    my $root = ProviderAdapter::project_root();
    my $path = "$root/.servitor/executors.json";
    die "Missing .servitor/executors.json\n" unless -f $path;
    my $record = ResourceConfig::read_object($path);
    my $profiles = parse($record);
    my $config = ResourceConfig::config("$root/.servitor/resources.json");
    return {root=>$root,profiles=>$profiles,settings=>$record->{executors},config=>$config,installed=>{}};
}

sub inspect {
    my ($catalog,$id,$capabilities) = @_;
    die "Expected executor_profile name\n" unless name($id);
    my $profile = $catalog->{profiles}{$id} or die "Unknown executor profile '$id'\n";
    my $config = $catalog->{config};
    my (@routes,%providers,%resources);
    for my $route (@$profile) {
        my $provider = $route->{provider};
        my $resource = $config->{providers}{$provider};
        my $installed = $catalog->{installed}{$provider} //= ProviderAdapter::available($provider);
        $providers{$provider} = [{code=>'unavailable'}] unless $installed;
        $resources{$resource} = [{code=>'paused'}]
            if defined($resource) && $config->{resources}{$resource}{paused};
        my %candidate = %$route;
        delete @candidate{qw(git_write capabilities)} unless $capabilities;
        push @routes, { %candidate, (defined($resource) ? (resource=>$resource) : ()) };
    }
    return (\@routes,{providers=>\%providers,resources=>\%resources});
}

# Pin settings and order once. Queue metadata needs a preferred provider
# before admission, even when every route is temporarily blocked.
# A pinned workflow can share one profile between planning and delivery
# checks. Only the Project can split those routes before a visit is bound.
sub stage_profile {
    my ($catalog,$stage) = @_;
    my $id = $stage->{executor_profile};
    return $id unless read_only_stage($stage) && !$stage->{requires_capabilities};
    return $catalog->{settings}{$id}{planning_profile} // $id;
}

sub bind_stage {
    my ($stage) = @_;
    my $catalog = catalog();
    my $id = stage_profile($catalog,$stage);
    return binding($id,inspect($catalog,$id));
}

sub bind {
    my ($id) = @_;
    my ($routes,$blocked) = inspect(catalog(),$id);
    return binding($id,$routes,$blocked);
}

sub binding {
    my ($id,$routes,$blocked) = @_;
    my $first = resolve($routes,$blocked)->{selected} // $routes->[0];
    my $route = {profile=>$id, map { $_=>$first->{$_} } grep { exists $first->{$_} } qw(provider model effort git_write)};
    return {provider=>$route->{provider},executor_route=>$route,executor_plan=>$routes};
}

sub same_route {
    my ($left,$right) = @_;
    return 1 unless $left || $right;
    return $left && $right && $json->encode($left) eq $json->encode($right);
}

sub check_timeout {
    my ($seconds) = @_;
    die "Expected a positive integer attempt_timeout_seconds\n"
        unless $json->encode($seconds) =~ /\A[1-9][0-9]{0,8}\z/;
    return $seconds;
}

sub check_retries {
    my ($retries) = @_;
    die "Expected a nonnegative integer timeout_retries\n"
        unless $json->encode($retries) =~ /\A(?:0|[1-9][0-9]{0,8})\z/;
    return $retries;
}

# Delivery checks own their own incomplete/follow-up transitions. Other
# read-only visits can retry the same pinned action after a proven timeout.
sub read_only_stage {
    my ($stage) = @_;
    return ref($stage) eq 'HASH' && $stage->{executor_profile}
        && ref($stage->{recovery}) eq 'HASH' && $stage->{recovery}{read_only}
        && !$stage->{recovery}{verify} && !$stage->{delivery_check}
        && !grep { exists $stage->{$_} } qw(executor effect decision publish_ref publish_ref_input job);
}

sub read_only_deadline {
    my ($stage,$work) = @_;
    my $rule = $stage->{recovery} // {};
    my $explicit = exists $rule->{attempt_timeout_seconds} || exists $rule->{timeout_retries};
    unless (read_only_stage($stage) && !$work) {
        die "Timeout recovery requires a read-only executor profile without a workspace, delivery check or recovery verifier\n"
            if $explicit;
        return;
    }
    my $seconds = $stage->{project_attempt_timeout_seconds};
    if (exists $rule->{attempt_timeout_seconds}) {
        my $local = check_timeout($rule->{attempt_timeout_seconds});
        $seconds = $local if !defined($seconds) || $local < $seconds;
    }
    die "timeout_retries requires an attempt deadline\n" if $explicit && !defined $seconds;
    return unless defined $seconds;
    my $retries = exists $rule->{timeout_retries} ? $rule->{timeout_retries} : 0;
    return {attempt_timeout_seconds=>check_timeout($seconds),timeout_retries=>check_retries($retries)};
}

# Only allowlisted scheduling settings cross this boundary. The deadline
# belongs to launch replay and admission, independent of session identity.
sub request_route {
    my ($path,$launch,$provider,$wait) = @_;
    open my $fh,'<:raw',$path or die "Cannot open workflow request: $!\n";
    my $request = decode_json(do { local $/; <$fh> });
    die "Workflow launch mismatch\n" unless ($request->{launch_id}//'') eq $launch;
    die "Missing executor route\n" if exists $request->{executor_plan} && !exists $request->{executor_route};
    die "Conflicting attempt deadlines\n" if $request->{delivery_check} && $request->{read_only_deadline};
    my $check = $request->{delivery_check} // $request->{read_only_deadline};
    die "Timed execution requires a dispatch plan\n"
        if $check && exists $check->{attempt_timeout_seconds} && !exists $request->{executor_plan};
    return '' unless exists $request->{executor_route};
    my $route = $request->{executor_route};
    fields('executor route',$route,qw(profile provider model effort git_write));
    my %settings = %$route;
    my $name = delete $settings{profile};
    die "Invalid executor profile\n" unless name($name);
    validate_settings('executor route',\%settings);
    die "Executor route provider mismatch\n" unless $settings{provider} eq $provider;
    return $json->encode($route) unless exists $request->{executor_plan};
    my $plan = $request->{executor_plan};
    die "Invalid executor plan\n" unless ref($plan) eq 'ARRAY' && @$plan;
    my $matched;
    for my $candidate (@$plan) {
        fields('executor alternative',$candidate,qw(provider model effort resource git_write));
        my %settings = %$candidate;
        if (exists $settings{resource}) {
            my $resource = delete $settings{resource};
            die "Invalid resource\n" unless string($resource) && $resource =~ /\A[a-z0-9][a-z0-9_.-]*\z/;
        }
        validate_settings('executor alternative',\%settings);
        $matched = 1 if same_route($route,{profile=>$name,%settings});
    }
    die "Selected route outside executor plan\n" unless $matched;
    my $policy = {profile=>$name,routes=>$plan,require_mapping=>0+$wait};
    if ($check && exists $check->{attempt_timeout_seconds}) {
        die "Only a read-only attempt can have a deadline\n"
            unless ($ENV{SERVITOR_READ_ONLY}//'') eq '1' && !$request->{task} && !$ENV{SERVITOR_RECOVERY};
        $policy->{attempt_timeout_seconds} = check_timeout($check->{attempt_timeout_seconds});
    }
    return $json->encode($route)."\n".$json->encode($policy);
}

1;
