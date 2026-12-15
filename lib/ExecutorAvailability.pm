package ExecutorAvailability;
use strict;
use warnings;
use JSON::PP;
use Runs ();
use ProviderQuota ();
use ResourceConfig ();

my $json = JSON::PP->new->canonical->ascii;
sub quote { Runs::quote_sql($_[0]) }

# The journal belongs to the provider project, just like quota evidence.
# Active rows point into the same immutable log consumed by external readers.
sub schema {
    return "CREATE TABLE IF NOT EXISTS executor_events(
        sequence INTEGER PRIMARY KEY, project TEXT NOT NULL, executor TEXT NOT NULL,
        event TEXT NOT NULL, at INTEGER NOT NULL, detail TEXT NOT NULL);
        CREATE INDEX IF NOT EXISTS executor_cursor ON executor_events(project,sequence);
        CREATE TABLE IF NOT EXISTS executor_outages(
        project TEXT NOT NULL, executor TEXT NOT NULL, sequence INTEGER NOT NULL,
        PRIMARY KEY(project,executor));";
}

sub exists_table {
    my ($table) = @_;
    return -f $Runs::db && @{Runs::query(1,"SELECT 1 FROM sqlite_master WHERE name=".quote($table))};
}

sub read_events {
    my ($root,$after) = @_;
    return [] unless exists_table('executor_events');
    my $project = quote($root);
    my $filter = defined $after ? "AND sequence > ".quote($after)." ORDER BY sequence LIMIT 100"
        : "AND sequence IN (SELECT sequence FROM executor_outages WHERE project=$project) ORDER BY sequence";
    my $rows = Runs::query(1,"SELECT * FROM executor_events WHERE project=$project $filter");
    return [map { my $detail = decode_json(delete $_->{detail}); +{%$_,%$detail} } @$rows];
}

# Only a definitive refusal on EVERY alternative constitutes exhaustion.
# A missing mapping, an unknown balance or a capacity refusal on its own
# cannot establish it. Different pinned versions can share a profile name.
sub affected {
    my ($waits,$mapping,$snapshot) = @_;
    my %result;
    WAIT: for my $wait (@$waits) {
        my $plan = decode_json($wait->{plan});
        my %scopes;
        for my $route (@{$plan->{routes}}) {
            my $id = $mapping->{$route->{provider}} // next WAIT;
            my $view = $snapshot->{$id};
            next WAIT unless $view && $view->{state} eq 'exhausted';
            $scopes{$id} = $view->{valid_until};
        }
        my $group = $result{$plan->{profile}} //= {cause=>'quota_exhausted',affected=>[],resources=>[]};
        push @{$group->{affected}}, {map { $_=>$wait->{$_} }
            grep { defined $wait->{$_} } qw(launch_id instance authorization_id)};
        my %ids = map { $_=>1 } (@{$group->{resources}},keys %scopes);
        $group->{resources} = [sort keys %ids];
        for my $until (values %scopes) {
            $group->{recheck_at} = $until if !defined($group->{recheck_at}) || $until < $group->{recheck_at};
        }
    }
    return \%result;
}

# All writers hold the meter lock. Rebuild from durable checkpoints so a
# lost receipt or a restarted controller never needs an in-memory cursor.
# Metering and controller progress must survive a notification failure.
# The next controller pass can reconstruct the projection from the ledger.
sub reconcile {
    eval { refresh(@_) };
    warn "Executor availability: $@" if $@;
}

sub refresh {
    my ($root,$cfg) = @_;
    return unless exists_table('admission_checkpoints');
    my $project = quote($root);
    my $waits = Runs::query(1,"SELECT c.run AS launch_id,json_extract(c.payload,'\$.plan') AS plan,
        json_extract(c.payload,'\$.instance') AS instance,
        json_extract(c.payload,'\$.env.SERVITOR_AUTHORIZATION_ID') AS authorization_id
        FROM admission_checkpoints c JOIN runs r ON r.id=c.run
        WHERE c.project=$project AND r.state='admission_wait' AND plan IS NOT NULL ORDER BY c.run");
    my %old = map { $_->{executor}=>$_ } @{read_events($root)};
    return unless @$waits || keys %old;
    $cfg //= ResourceConfig::config("$root/.servitor/resources.json");
    my $now = time;
    my %ids = map { $_=>1 } (values %{$cfg->{providers}},map { @{$_->{resources}} } values %old);
    my $snapshot = ProviderQuota::snapshot($root,$now,keys %ids);
    my $current = affected($waits,$cfg->{providers},$snapshot);
    my %names = (%old,%$current);
    my @changes;
    for my $name (sort keys %names) {
        my ($before,$detail) = ($old{$name},$current->{$name});
        my $event = 'exhausted';
        if ($before) {
            delete @$before{qw(sequence project executor event at)};
            next if $detail && $json->encode($before) eq $json->encode($detail);
            if ($detail) {
                $event = 'updated';
            } else {
                my %states = map { ($snapshot->{$_}{state}//'unknown')=>1 } @{$before->{resources}};
                my $cause = $states{available} ? 'quota_available' : $states{unknown} ? 'evidence_expired' : 'wait_ended';
                $event = $cause eq 'quota_available' ? 'recovered' : 'cleared';
                $detail = {%$before,cause=>$cause};
                delete $detail->{recheck_at};
            }
        }
        my $key = quote($name);
        my $data = quote($json->encode($detail));
        push @changes,"INSERT INTO executor_events(project,executor,event,at,detail)
            VALUES($project,$key,'$event',$now,$data);";
        push @changes,$current->{$name}
            ? "INSERT OR REPLACE INTO executor_outages VALUES($project,$key,last_insert_rowid());"
            : "DELETE FROM executor_outages WHERE project=$project AND executor=$key;";
    }
    Runs::query(0,"BEGIN IMMEDIATE;".schema().join('',@changes)."COMMIT;") if @changes;
}

1;
