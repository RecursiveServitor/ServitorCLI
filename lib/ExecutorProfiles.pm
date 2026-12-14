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
    for my $other (qw(provider provider_ref executor decision effect publish_ref publish_ref_input)) {
        die "Cannot combine executor_profile with $other\n" if exists $stage->{$other};
    }
}

sub validate_settings {
    my ($where,$route) = @_;
    fields($where,$route,qw(provider model effort));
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
        fields("executor profile '$id'",$profile,'providers');
        my $routes = $profile->{providers};
        die "Expected ordered providers for executor profile '$id'\n"
            unless ref($routes) eq 'ARRAY' && @$routes;
        for my $i (0..$#$routes) {
            my $route = $routes->[$i];
            my $where = "executors.$id.providers[$i]";
            validate_settings($where,$route);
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
    my @excluded;
    for my $route (@$routes) {
        my @reasons = @{$providers->{$route->{provider}} // []};
        push @reasons, @{$resources->{$route->{resource}} // []}
            if defined $route->{resource};
        return {selected=>$route,excluded=>\@excluded} unless @reasons;
        push @excluded, {route=>$route,reasons=>\@reasons};
    }
    return {selected=>undef,excluded=>\@excluded};
}

# Read a single configuration snapshot per check, including child workflows.
sub catalog {
    my $root = ProviderAdapter::project_root();
    my $path = "$root/.servitor/executors.json";
    die "Missing .servitor/executors.json\n" unless -f $path;
    my $profiles = parse(ResourceConfig::read_object($path));
    my $config = ResourceConfig::config("$root/.servitor/resources.json");
    return {root=>$root,profiles=>$profiles,config=>$config,installed=>{}};
}

sub inspect {
    my ($catalog,$id) = @_;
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
        push @routes, {%$route, (defined($resource) ? (resource=>$resource) : ())};
    }
    return (\@routes,{providers=>\%providers,resources=>\%resources});
}

# Pin invocation identity at visit preparation. Resource mappings and grants
# are deliberately read again at admission, never taken from these settings.
sub bind {
    my ($id) = @_;
    my ($routes,$blocked) = inspect(catalog(),$id);
    my $resolution = resolve($routes,$blocked);
    my $route = $resolution->{selected};
    unless ($route) {
        my $detail = join ', ', map {
            $_->{route}{provider} . ' (' . join(', ',map { $_->{code} } @{$_->{reasons}}) . ')'
        } @{$resolution->{excluded}};
        die "No available route for executor profile '$id': $detail\n";
    }
    return {profile=>$id, map { $_=>$route->{$_} } grep { exists $route->{$_} } qw(provider model effort)};
}

sub same_route {
    my ($left,$right) = @_;
    return 1 unless $left || $right;
    return $left && $right && $json->encode($left) eq $json->encode($right);
}

# Only this allowlisted record crosses into the scheduler. It is also the
# canonical identity used by launch replay and session compatibility checks.
sub request_route {
    my ($path,$launch,$provider) = @_;
    open my $fh,'<:raw',$path or die "Cannot open workflow request: $!\n";
    my $request = decode_json(do { local $/; <$fh> });
    die "Workflow launch mismatch\n" unless ($request->{launch_id}//'') eq $launch;
    return '' unless exists $request->{executor_route};
    my $route = $request->{executor_route};
    fields('executor route',$route,qw(profile provider model effort));
    my %settings = %$route;
    my $name = delete $settings{profile};
    die "Invalid executor profile\n" unless name($name);
    validate_settings('executor route',\%settings);
    die "Executor route provider mismatch\n" unless $settings{provider} eq $provider;
    return $json->encode($route);
}

1;
