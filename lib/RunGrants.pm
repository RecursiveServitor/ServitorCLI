package RunGrants;
use strict;
use warnings;
use JSON::PP;
use ResourceConfig ();

# Project policy is an input to creation only. A Run override replaces one
# whole resource grant, so dropping a counter requires an explicit choice.
sub parse {
    my ($input,$overrides) = @_;
    ResourceConfig::invalid("Expected resource grants object\n") unless ref($input) eq 'HASH';
    for my $resource (sort keys %$input) {
        ResourceConfig::invalid("Invalid grant resource\n") unless $resource =~ /\A[a-z0-9][a-z0-9_.-]*\z/;
        my $grant = $input->{$resource};
        next if $overrides && !defined $grant;
        ResourceConfig::invalid("Expected subscription or metered access for $resource\n")
            unless ref($grant) eq 'HASH' && ($grant->{access}//'') =~ /\A(?:subscription|metered)\z/
                && !grep { $_ ne 'access' && $_ ne 'limits' } keys %$grant;
        my $limits = exists $grant->{limits} ? $grant->{limits} : {};
        ResourceConfig::counters($limits);
        ResourceConfig::invalid("Expected positive limits for $resource\n") if grep { !$_ } values %$limits;
        ResourceConfig::invalid("Metered access requires limits for $resource\n")
            if $grant->{access} eq 'metered' && !keys %$limits;
    }
    return $input;
}

sub resolve {
    my ($root,$request) = @_;
    my $path = "$root/.servitor/run-defaults.json";
    my $defaults = {};
    if (-e $path || -l $path) {
        my $file = ResourceConfig::read_object($path);
        ResourceConfig::invalid("Expected run-defaults.json version 1 with grants\n")
            unless encode_json($file->{version}) eq '1' && keys(%$file)==2 && exists $file->{grants};
        $defaults = parse($file->{grants},0);
    } elsif (!exists $request->{run_overrides}) {
        return;
    }
    my $overrides = exists $request->{run_overrides} ? parse($request->{run_overrides},1) : {};
    my %effective = (%$defaults,%$overrides);
    my $config = ResourceConfig::config("$root/.servitor/resources.json");
    my (%grants,@allocations);
    for my $id (sort keys %effective) {
        my $grant = $effective{$id} // next;
        my @providers = sort grep { $config->{providers}{$_} eq $id } keys %{$config->{providers}};
        ResourceConfig::invalid("No provider mapped to grant resource $id\n") unless @providers;
        $grants{$id} = {%$grant,origin=>exists($overrides->{$id}) ? 'run' : 'project',providers=>\@providers};
        my $limits = $grant->{limits} // {};
        push @allocations,map { +{resource=>$id,unit=>$_,amount=>$limits->{$_}} } sort keys %$limits;
    }
    return {grants=>\%grants,allocations=>\@allocations};
}

1;
