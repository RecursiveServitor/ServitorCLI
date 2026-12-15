package ProfileAdmission;
use strict;
use warnings;
use ExecutorProfiles ();
use ProviderAdapter ();
use ProviderQuota ();

# Called under the same meter lock for a readiness probe and for actual
# admission. Only a selected route can reserve capacity or spend authority.
sub select_route {
    my ($root,$cfg,$plan,$check) = @_;
    my $mapping = $cfg->{providers};
    my @resources = grep { defined } map { $mapping->{$_->{provider}} } @{$plan->{routes}};
    my $quota = ProviderQuota::snapshot($root,time,@resources);
    my (%checked,$grant);
    my $choice = ExecutorProfiles::choose($plan->{routes},sub {
        my ($candidate) = @_;
        my $name = $candidate->{provider};
        return $checked{$name}{reasons} if $checked{$name};
        my $id = $mapping->{$name};
        my $decision = $check->($name,$id);
        $grant = $decision->{grant};
        my $reasons = $decision->{reasons};
        # Preserve unmetered projects. A removed mapping must never turn a
        # previously controlled route into an unmetered one.
        if (!defined($id) && !$grant && !$plan->{require_mapping} && !exists $candidate->{resource}) {
            @$reasons = ();
        }
        my $path = ProviderAdapter::path($root,$name);
        push @$reasons,{code=>'unavailable'} unless $path;
        if (defined $id && ($quota->{$id}{state}//'') eq 'exhausted') {
            push @$reasons,{code=>'quota_exhausted',recheck_at=>$quota->{$id}{valid_until}};
        }
        $checked{$name} = {provider=>$name,resource=>$id,path=>$path,reasons=>$reasons};
        return $reasons;
    });
    if (my $candidate = $choice->{selected}) {
        my %route = (%$candidate,profile=>$plan->{profile});
        delete $route{resource};
        return {%{$checked{$route{provider}}},route=>\%route,grant=>$grant};
    }
    # Keep all causes for mixed waits. A paused Run, an unsupported counter
    # or a busy resource must not be reported as a profile-wide quota outage.
    my @reasons;
    for my $excluded (@{$choice->{excluded}}) {
        my $name = $excluded->{route}{provider};
        push @reasons,map { +{%$_,provider=>$name,resource=>$mapping->{$name}} } @{$excluded->{reasons}};
    }
    my $first = $plan->{routes}[0]{provider};
    return {provider=>$first,resource=>$mapping->{$first},grant=>$grant,reasons=>\@reasons};
}

1;
