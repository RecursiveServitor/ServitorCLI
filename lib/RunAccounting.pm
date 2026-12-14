package RunAccounting;
use strict;
use warnings;
use JSON::PP;
use Runs ();
use StateDB ();

my $json = JSON::PP->new->canonical;

# Parse the same resource names and counter units as the project meter.
# Routes may change independently. No current configuration is required
# to describe a grant or to account for a historical attempt.
sub allocations {
    my ($items) = @_;
    die "Expected nonempty allocations array\n" unless ref($items) eq 'ARRAY' && @$items;
    my %seen;
    for my $item (@$items) {
        die "Expected resource, unit and amount\n" unless ref($item) eq 'HASH' && keys(%$item)==3
            && $json->encode($item->{resource}) =~ /\A"[a-z0-9][a-z0-9_.-]*"\z/
            && $json->encode($item->{unit}) =~ /\A"[a-z][a-z0-9_]{0,63}"\z/
            && $json->encode($item->{amount}) =~ /\A[1-9][0-9]{0,14}\z/;
        die "Duplicate allocation\n" if $seen{$item->{resource}}{$item->{unit}}++;
    }
    return $items;
}

# Read grants and usage together. The attempt primary key makes settlement
# idempotent, including reports reconciled after a Run has closed.
sub snapshot {
    my ($project,$key) = @_;
    my $schema = StateDB::query($Runs::db,
        "SELECT schema_version,
            EXISTS(SELECT 1 FROM pragma_table_info('authorization_events') WHERE name='allocations') AS current_ledger,
            EXISTS(SELECT 1 FROM sqlite_master WHERE name='launch_attribution') AS launches,
            EXISTS(SELECT 1 FROM sqlite_master WHERE name='resource_usage') AS usage
         FROM pragma_schema_version",1)->[0];
    my $delta = $schema->{current_ledger} ? 'allocations' : "'[]'";
    my $sql = "SELECT revision,state,$delta AS data,NULL AS resource,NULL AS attempt
        FROM authorization_events WHERE project=$project AND authorization_id=$key";
    if ($schema->{launches}) {
        my $filter = "l.authorization_id=$key";
        if ($schema->{usage}) {
            $sql .= " UNION ALL SELECT NULL,u.state,u.metrics,u.resource,u.attempt
                FROM launch_attribution l JOIN resource_usage u ON u.run=l.run_id WHERE $filter";
            $filter .= " AND NOT EXISTS (SELECT 1 FROM resource_usage u
                WHERE u.attempt=a.attempt_id AND u.run=l.run_id)";
        }
        $sql .= " UNION ALL SELECT NULL,NULL,NULL,NULL,a.attempt_id
            FROM launch_attribution l JOIN provider_attempts a ON a.run_id=l.run_id WHERE $filter";
    }
    # The scheduler and meter initialize their tables lazily. Retry if
    # discovery raced the first launch, report or R1 upgrade.
    $sql .= " UNION ALL SELECT NULL,NULL,NULL,NULL,NULL FROM pragma_schema_version
              WHERE schema_version<>$schema->{schema_version}";
    my $rows = StateDB::query($Runs::db,$sql,1);
    return if grep { !defined $_->{revision} && !defined $_->{attempt} } @$rows;
    return $rows;
}

sub balance {
    my $rows = snapshot(@_) // snapshot(@_) // die "Scheduler schema changing, retry balance\n";
    my (%pools,@unmetered,$state,$revision);
    for my $row (@$rows) {
        if (defined $row->{revision}) {
            ($revision,$state) = @$row{qw(revision state)} if $row->{revision} > ($revision // 0);
            for my $grant (@{decode_json($row->{data})}) {
                $pools{$grant->{resource}}{units}{$grant->{unit}}{allocated} += $grant->{amount};
            }
        } elsif (defined $row->{resource}) {
            my $pool = $pools{$row->{resource}} //= {};
            ++$pool->{attempts};
            ++$pool->{pending} if $row->{state} eq 'pending';
            ++$pool->{reconciled} if $row->{state} eq 'reconciled';
            my $metrics = decode_json($row->{data});
            for my $unit (keys %$metrics) {
                my $counter = $pool->{units}{$unit} //= {};
                $counter->{reported} += $metrics->{$unit};
                ++$counter->{reports};
            }
        } else {
            push @unmetered,$row->{attempt};
        }
    }
    die "Unknown authorization\n" unless $revision;
    for my $pool (values %pools) {
        $pool->{$_} //= 0 for qw(attempts pending reconciled);
        $pool->{units} //= {};
        for my $counter (values %{$pool->{units}}) {
            $counter->{$_} //= 0 for qw(allocated reported reports);
            my $unknown = $pool->{attempts} - $pool->{pending} - $counter->{reports};
            my $net = $counter->{allocated} - $counter->{reported};
            $counter->{unknown} = $unknown;
            $counter->{remaining} = $unknown || $pool->{pending} ? undef : $net > 0 ? $net : 0;
            $counter->{overrun} = $net < 0 ? -$net : 0;
        }
    }
    return {revision=>$revision,state=>$state,resources=>\%pools,
        unmetered_attempts=>[sort @unmetered],spending_enabled=>JSON::PP::false};
}
1;
