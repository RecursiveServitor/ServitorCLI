package RunAccounting;
use strict;
use warnings;
use JSON::PP;
use Fcntl qw(LOCK_EX F_SETFD);
use File::Path qw(make_path);
use Runs ();
use StateDB ();

my $json = JSON::PP->new->canonical;

# All meter and lifecycle writers share this lock. The sqlite3 child
# must retain it if the parent dies before the transaction commits.
# Resolve external paths first. Only run database helpers in this scope.
sub usage_lock {
    make_path($Runs::dir);
    open my $lock,'>>',"$Runs::dir/usage.lock" or die $!;
    flock $lock,LOCK_EX or die $!;
    fcntl($lock,F_SETFD,0) or die "Cannot protect usage transaction: $!";
    return $lock;
}

# Preserve command-line diagnostics. API callers distinguish invalid input
# and absent records from failures to read or commit the ledger.
sub request_error {
    my ($message,$code) = @_;
    if ($ENV{SERVITOR_API_ERRORS}) {
        print STDERR $message;
        exit($code // 64);
    }
    die $message;
}

# Parse the same resource names and counter units as the project meter.
# Routes may change independently. No current configuration is required
# to describe a grant or to account for a historical attempt.
sub allocations {
    my ($items) = @_;
    request_error("Expected nonempty allocations array\n") unless ref($items) eq 'ARRAY' && @$items;
    my %seen;
    for my $item (@$items) {
        request_error("Expected resource, unit and amount\n") unless ref($item) eq 'HASH' && keys(%$item)==3
            && $json->encode($item->{resource}) =~ /\A"[a-z0-9][a-z0-9_.-]*"\z/
            && $json->encode($item->{unit}) =~ /\A"[a-z][a-z0-9_]{0,63}"\z/
            && $json->encode($item->{amount}) =~ /\A[1-9][0-9]{0,14}\z/;
        request_error("Duplicate allocation\n") if $seen{$item->{resource}}{$item->{unit}}++;
    }
    return $items;
}

sub apply_mode {
    my ($row,$mode) = @_;
    $row->{mode} = $mode;
    $row->{spending_enabled} = $mode eq 'measured' && $row->{state} eq 'active'
        ? JSON::PP::true : JSON::PP::false;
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
    my $sql = "SELECT revision,state,$delta AS data,NULL AS resource,NULL AS attempt,
            json_extract(source,'\$.grants') AS grants
        FROM authorization_events WHERE project=$project AND authorization_id=$key";
    if ($schema->{launches}) {
        my $filter = "l.authorization_id=$key";
        if ($schema->{usage}) {
            $sql .= " UNION ALL SELECT NULL,u.state,u.metrics,u.resource,u.attempt,NULL
                FROM launch_attribution l JOIN resource_usage u ON u.run=l.run_id WHERE $filter";
            $filter .= " AND NOT EXISTS (SELECT 1 FROM resource_usage u
                WHERE u.attempt=a.attempt_id AND u.run=l.run_id)";
        }
        $sql .= " UNION ALL SELECT NULL,NULL,NULL,NULL,a.attempt_id,NULL
            FROM launch_attribution l JOIN provider_attempts a ON a.run_id=l.run_id WHERE $filter";
    }
    # The scheduler and meter initialize their tables lazily. Retry if
    # discovery raced the first launch, report or R1 upgrade.
    $sql .= " UNION ALL SELECT NULL,NULL,NULL,NULL,NULL,NULL FROM pragma_schema_version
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
            if (defined $row->{grants}) {
                my $grants = decode_json($row->{grants});
                $pools{$_}{grant} = $grants->{$_} for keys %$grants;
            }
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
    request_error("Unknown authorization\n",44) unless $revision;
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
            if ($pool->{grant} && !$counter->{allocated}) {
                # Observed counters without a Run ceiling are informational.
                $counter->{remaining} = undef;
                $counter->{overrun} = 0;
            }
        }
    }
    return {revision=>$revision,state=>$state,resources=>\%pools,
        unmetered_attempts=>[sort @unmetered]};
}

# Called under usage.lock at both readiness and actual entry. Resolve the
# recorded launch, never a provider's environment or its result references.
sub admission {
    my ($launch,$root,$resource,$reports,$provider) = @_;
    my $run = Runs::quote_sql($launch);
    return unless @{Runs::query(1,"SELECT 1 FROM sqlite_master WHERE name='launch_attribution'")};
    my $link = Runs::query(1,"SELECT authorization_id FROM launch_attribution WHERE run_id=$run")->[0];
    return unless $link;
    my $id = Runs::quote_sql($link->{authorization_id});
    my $creation = Runs::query(1,"SELECT project,provider_root,source FROM authorization_events
        WHERE authorization_id=$id AND revision=1");
    die "Missing or ambiguous Run binding\n" unless @$creation == 1;
    my $first = $creation->[0];
    return unless (decode_json($first->{source})->{mode}//'shadow') eq 'measured';
    my $project = Runs::quote_sql($first->{project});
    my $balance = balance($project,$id);
    my @blocked;
    push @blocked,{code=>'run_'.$balance->{state}} unless $balance->{state} eq 'active';
    push @blocked,{code=>'wrong_provider_root'} if $first->{provider_root} ne $root;
    push @blocked,{code=>'unmetered_history'} if @{$balance->{unmetered_attempts}};
    my @units;
    if (defined $resource && length $resource) {
        my $pool = $balance->{resources}{$resource} // {};
        my $counters = $pool->{units} // {};
        @units = sort grep { $counters->{$_}{allocated} } keys %$counters;
        my $grant = $pool->{grant};
        push @blocked,{code=>'unallocated'} unless @units || ($grant && $grant->{access} eq 'subscription');
        push @blocked,{code=>'provider_not_granted'} if $grant && !grep { $_ eq $provider } @{$grant->{providers}};
        my %supported = map { $_=>1 } @$reports;
        for my $unit (@units) {
            my $c = $counters->{$unit};
            push @blocked,{code=>'unsupported',unit=>$unit} unless $supported{$unit};
            push @blocked,{code=>'run_unknown',unit=>$unit} if $c->{unknown};
            push @blocked,{code=>'exhausted',unit=>$unit} if $c->{reported} >= $c->{allocated};
        }
        # Live, pending invocations have no estimated debit in measured
        # mode. Once an attempt ends, a missing settlement is uncertain
        # even while its scheduler is still alive to try a fallback.
        if ($pool->{pending}) {
            my $pending = Runs::query(1,"SELECT u.pid,u.identity,a.ended_at FROM resource_usage u
                LEFT JOIN provider_attempts a ON a.attempt_id=u.attempt AND a.run_id=u.run
                JOIN launch_attribution l ON l.run_id=u.run WHERE l.authorization_id=$id
                AND u.state='pending' AND u.resource=".Runs::quote_sql($resource));
            push @blocked,{code=>'run_interrupted'} if grep {
                defined($_->{ended_at}) || !length($_->{identity}//'') || Runs::identity($_->{pid}) ne $_->{identity}
            } @$pending;
        }
    }
    # The admitted view precedes this attempt's own pending debit.
    apply_mode($balance,'measured');
    $balance->{authorization_id} = $link->{authorization_id};
    return {authorization_id=>$link->{authorization_id},revision=>$balance->{revision},
        units=>\@units,reasons=>\@blocked,balance=>$balance};
}

# The revision and units are part of the same commit as the pending debit.
# Check the revision again inside SQLite even if the lock owner is killed
# while its sqlite3 subprocess is still running.
sub admission_sql {
    my ($decision,$attempt,$launch) = @_;
    my ($id,$rev,$entry,$run,$units) = map { Runs::quote_sql($_) }
        (@$decision{qw(authorization_id revision)},$attempt,$launch,$json->encode($decision->{units}));
    return "INSERT INTO measured_entries(attempt,authorization_id,revision,units)
        SELECT $entry,$id,$rev,$units FROM launch_attribution l
        JOIN authorization_events e ON e.authorization_id=l.authorization_id
        WHERE l.run_id=$run AND e.authorization_id=$id AND e.revision=$rev AND e.state='active'
          AND NOT EXISTS(SELECT 1 FROM authorization_events WHERE authorization_id=$id AND revision>$rev);
        INSERT INTO ownership VALUES(changes());";
}
1;
