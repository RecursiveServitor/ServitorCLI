package ProviderQuota;
use strict;
use warnings;
use JSON::PP;
use ResourceConfig ();
use Runs ();

my $json = JSON::PP->new->canonical->ascii;
sub quote { Runs::quote_sql($_[0]) }

# The meter owns project, resource, provider and attempt identity. An external
# observation has no attempt and cannot assert a failed invocation.
sub parse {
    my ($input,$now,$exit) = @_;
    die "Invalid quota report\n" unless ref($input) eq 'HASH' && $json->encode($input->{version}) eq '1';
    for (keys %$input) {
        die "Unknown quota field\n" unless /\A(?:version|state|observed_at|reset_at|valid_until|outcome|reason|not_started)\z/;
    }
    my %report = %$input;
    if (exists $report{outcome}) {
        die "Invalid quota outcome\n" unless defined($exit) && $exit != 0
            && ($report{outcome}//'') =~ /\A(?:quota_exhausted|authentication_failed|temporary_error)\z/;
        my $state = $report{outcome} eq 'quota_exhausted' ? 'exhausted' : 'unknown';
        die "Contradictory quota outcome\n" if exists $report{state} && ($report{state}//'') ne $state;
        $report{state} = $state;
    }
    if (exists $report{not_started}) {
        die "Invalid no-work assertion\n" unless ($report{outcome}//'') eq 'quota_exhausted'
            && JSON::PP::is_bool($report{not_started});
    }
    die "Invalid quota state\n" unless ($report{state}//'') =~ /\A(?:available|exhausted|unknown)\z/;
    if (exists $report{reason}) {
        die "Invalid quota diagnostic\n" unless $report{state} eq 'unknown' && !exists $report{outcome}
            && ($report{reason}//'') =~ /\A(?:authentication_failed|temporary_error|malformed|unsupported|spend_control)\z/;
    }
    $report{observed_at} = $now if defined $exit && !exists $report{observed_at};
    for my $field (qw(observed_at reset_at valid_until)) {
        next unless $field eq 'observed_at' || exists $report{$field};
        die "Invalid quota timestamp\n" unless $json->encode($report{$field}) =~ /\A[1-9][0-9]{0,11}\z/;
    }
    die "Future quota observation\n" if $report{observed_at} > $now;
    return \%report;
}

sub invocation {
    my ($path,$exit,$now) = @_;
    return unless defined $path && (-e $path || -l $path);
    my $report = eval { parse(ResourceConfig::read_object($path),$now,$exit) };
    return $report // {version=>1,state=>'unknown',reason=>'malformed',observed_at=>$now};
}

sub schema {
    return "CREATE TABLE IF NOT EXISTS quota_reports(
        project TEXT NOT NULL, resource TEXT NOT NULL, provider TEXT NOT NULL,
        attempt TEXT UNIQUE, observed_at INTEGER NOT NULL, state TEXT NOT NULL, report TEXT NOT NULL);
        CREATE INDEX IF NOT EXISTS quota_by_resource ON quota_reports(project,resource,observed_at);
        CREATE INDEX IF NOT EXISTS quota_known ON quota_reports(project,resource,observed_at) WHERE state<>'unknown';";
}

# Called in the same transaction as settlement. Use the original reservation
# even if the project remapped the provider while it was running.
sub settlement_sql {
    my ($project,$attempt,$report) = @_;
    return '' unless $report;
    my $data = quote($json->encode($report));
    return "INSERT INTO quota_reports SELECT project,resource,provider,attempt,
        $report->{observed_at},'$report->{state}',$data FROM resource_usage
        WHERE project=$project AND attempt=$attempt AND changes()=1;";
}

sub observe {
    my ($root,$provider,$resource,$input,$now) = @_;
    my $report = parse($input,$now);
    my $values = join ',',map { quote($_) } ($root,$resource,$provider,undef,
        @$report{qw(observed_at state)},$json->encode($report));
    Runs::query(0,schema()."INSERT INTO quota_reports VALUES($values);");
    return {%$report,source=>'observer',provider=>$provider,resource=>$resource};
}

# Expiry means recheck. Neither a reset hint nor the passage of time proves
# availability. An inconclusive sample cannot clear a known shared refusal.
sub view {
    my ($latest,$known,$now) = @_;
    return {state=>'unknown',reason=>'missing'} unless $latest;
    my $view = {latest=>$latest,state=>'unknown'};
    unless ($known) {
        $view->{reason} = $latest->{reason} // $latest->{outcome} // 'unknown';
        return $view;
    }
    my $until = $known->{valid_until} // $known->{observed_at} + 300;
    $until = $known->{reset_at} if defined $known->{reset_at} && $known->{reset_at} < $until;
    $view->{valid_until} = $until;
    $view->{observation} = $known if $known != $latest;
    if ($now >= $until || $now < $known->{observed_at}) {
        $view->{reason} = 'stale';
    } else {
        $view->{state} = $known->{state};
    }
    return $view;
}

sub snapshot {
    my ($root,$now,@resources) = @_;
    return {} unless @resources && -f $Runs::db && @{Runs::query(1,
        "SELECT 1 FROM sqlite_master WHERE type='table' AND name='quota_reports'")};
    my $project = quote($root);
    # Two indexed reads per requested scope, independent of history length.
    # Row order breaks ties between observations from the same second.
    my $ids = quote($json->encode(\@resources));
    my $rows = Runs::query(1,"WITH scopes(id) AS (SELECT value FROM json_each($ids))
        SELECT resource,provider,attempt,report FROM quota_reports WHERE rowid IN (
            SELECT (SELECT rowid FROM quota_reports WHERE project=$project AND resource=id
                    ORDER BY observed_at DESC,rowid DESC LIMIT 1) FROM scopes
            UNION
            SELECT (SELECT rowid FROM quota_reports WHERE project=$project AND resource=id AND state<>'unknown'
                    ORDER BY observed_at DESC,rowid DESC LIMIT 1) FROM scopes
        ) ORDER BY observed_at DESC,rowid DESC");
    my (%latest,%known);
    for my $row (@$rows) {
        my $id = $row->{resource};
        my $report = decode_json(delete $row->{report});
        my $source = defined $row->{attempt} ? 'invocation' : 'observer';
        delete $row->{attempt} unless defined $row->{attempt};
        my $item = {%$report,%$row,source=>$source};
        $latest{$id} //= $item;
        $known{$id} = $item if $item->{state} ne 'unknown';
    }
    return {map { $_=>view($latest{$_},$known{$_},$now) } keys %latest};
}

1;
