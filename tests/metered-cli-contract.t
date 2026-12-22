#!/usr/bin/env perl
use strict;
use warnings;
use Test::More;
use Cwd qw(abs_path);
use File::Path qw(make_path);
use File::Temp qw(tempdir);
use FindBin;
use JSON::PP qw(decode_json encode_json);
use POSIX ();
use Time::HiRes qw(time);

my $cli = abs_path("$FindBin::Bin/../bin/servitor");
my $tmp = tempdir('metered-cli-contract.XXXXXXXX', DIR => ($ENV{TMPDIR} || '/tmp'), CLEANUP => 1);
END { chdir '/' }

my $home = "$tmp/home";
my $state_home = "$tmp/state";
my $config_home = "$tmp/config";
my $cache_home = "$tmp/cache";
my $stub_bin = "$tmp/stub-bin";
my $repo = "$tmp/project";
make_path($home, $state_home, $config_home, $cache_home, $stub_bin, $repo);

# Scrub inherited Servitor state and block real provider/at binaries.
delete @ENV{grep { /\ASERVITOR_/ } keys %ENV};
$ENV{HOME} = $home;
$ENV{XDG_STATE_HOME} = $state_home;
$ENV{XDG_CONFIG_HOME} = $config_home;
$ENV{XDG_CACHE_HOME} = $cache_home;
for my $cmd (qw(at agy codex)) {
    open my $fh, '>', "$stub_bin/$cmd" or die "$stub_bin/$cmd: $!";
    print {$fh} "#!/bin/sh\nexit 125\n";
    close $fh or die $!;
    chmod 0755, "$stub_bin/$cmd" or die $!;
}
$ENV{PATH} = "$stub_bin:/usr/bin:/bin";

sub run_cmd {
    system(@_) == 0 or die "Command failed: @_\n";
}

run_cmd('git', 'init', '-q', $repo);
chdir $repo or die "chdir $repo: $!";
run_cmd('git', '-c', 'user.name=P2 Fixture', '-c', 'user.email=p2@example.invalid',
    'commit', '-qm', 'base', '--allow-empty');
make_path("$repo/.servitor/providers");

my $state_dir = "$state_home/servitor";
my $db = "$state_dir/runs.sqlite3";
my $missing_uuid = '11111111-1111-4111-8111-111111111111';
my $missing_spec = "telos:spec:$missing_uuid:1";

sub write_raw {
    my ($path, $bytes) = @_;
    open my $fh, '>:raw', $path or die "$path: $!";
    print {$fh} $bytes;
    close $fh or die $!;
    return $path;
}

sub write_json {
    my ($path, $data) = @_;
    return write_raw($path, encode_json($data));
}

sub proc_identity {
    my ($pid) = @_;
    open my $boot, '<', '/proc/sys/kernel/random/boot_id' or die "boot_id: $!";
    chomp(my $boot_id = <$boot>);
    open my $stat, '<', "/proc/$pid/stat" or die "stat $pid: $!";
    local $/;
    my $line = <$stat> // '';
    $line =~ s/^.*\) //s or die "Unexpected /proc/$pid/stat format";
    my @fields = split ' ', $line;
    die "Missing starttime for pid $pid" unless $fields[19];
    return "$boot_id/$fields[19]";
}

# Execute public bin/servitor with closed stdin by default (or explicit stdin bytes).
sub run_cli {
    my ($opts, @args) = ref($_[0]) eq 'HASH' ? @_ : ({}, @_);
    pipe(my $out_r, my $out_w) or die "stdout pipe: $!";
    pipe(my $err_r, my $err_w) or die "stderr pipe: $!";
    my ($in_r, $in_w);
    if (exists $opts->{stdin}) {
        pipe($in_r, $in_w) or die "stdin pipe: $!";
    }
    my $started = time();
    my $pid = fork();
    die "fork: $!" unless defined $pid;
    if ($pid == 0) {
        close $out_r;
        close $err_r;
        if (exists $opts->{stdin}) {
            close $in_w;
            open STDIN, '<&', $in_r or POSIX::_exit(126);
            close $in_r;
        } else {
            POSIX::close(0);
        }
        open STDOUT, '>&', $out_w or POSIX::_exit(126);
        open STDERR, '>&', $err_w or POSIX::_exit(126);
        close $out_w;
        close $err_w;
        if ($opts->{env}) {
            for my $k (keys %{$opts->{env}}) {
                if (defined $opts->{env}{$k}) { $ENV{$k} = $opts->{env}{$k} }
                else { delete $ENV{$k} }
            }
        }
        exec $cli, @args or POSIX::_exit(127);
    }
    close $out_w;
    close $err_w;
    if (exists $opts->{stdin}) {
        close $in_r;
        local $SIG{PIPE} = 'IGNORE';
        print {$in_w} $opts->{stdin} if length $opts->{stdin};
        close $in_w;
    }
    local $/;
    my $stdout = <$out_r> // '';
    my $stderr = <$err_r> // '';
    close $out_r;
    close $err_r;
    waitpid($pid, 0);
    my $raw = $?;
    my $elapsed = time() - $started;
    my $exit = ($raw & 127) ? (128 + ($raw & 127)) : ($raw >> 8);
    return {
        args    => \@args,
        exit    => $exit,
        raw     => $raw,
        stdout  => $stdout,
        stderr  => $stderr,
        elapsed => $elapsed,
    };
}

sub assert_fail {
    my ($res, $expected_exit, $label) = @_;
    my $ok = is($res->{exit}, $expected_exit, "$label: exits $expected_exit");
    is($res->{stdout}, '', "$label: stdout empty on failure");
    like($res->{stderr}, qr/\S/, "$label: stderr non-empty on failure");
    diag("cmd: @{$res->{args}}\nstderr: $res->{stderr}\nstdout: $res->{stdout}") unless $ok;
    return $res;
}

sub assert_api_fail {
    my ($res, $expected_exit, $label) = @_;
    my $ok = is($res->{exit}, $expected_exit, "$label: exits $expected_exit");
    is($res->{stdout}, '', "$label: stdout empty on failure");
    diag("cmd: @{$res->{args}}\nstderr: $res->{stderr}\nstdout: $res->{stdout}") unless $ok;
    return $res;
}

sub assert_ok_jsonl {
    my ($res, $label) = @_;
    my $ok = is($res->{exit}, 0, "$label: exits 0");
    is($res->{stderr}, '', "$label: stderr empty on success");
    diag("cmd: @{$res->{args}}\nstderr: $res->{stderr}") unless $ok;
    return [] if $res->{stdout} eq '';
    my @lines = split /\n/, $res->{stdout}, -1;
    my $trailing = pop @lines;
    is($trailing, '', "$label: stdout ends with newline");
    my @rows;
    my $valid = 1;
    for my $i (0 .. $#lines) {
        my $row = eval { decode_json($lines[$i]) };
        if ($@) {
            $valid = 0;
            diag("$label line $i invalid JSON: $@\nline: $lines[$i]");
            last;
        }
        push @rows, $row;
    }
    ok($valid, "$label: stdout is pure valid JSONL");
    return \@rows;
}

sub assert_ok_one_json {
    my ($res, $label) = @_;
    my $rows = assert_ok_jsonl($res, $label);
    is(scalar(@$rows), 1, "$label: exactly one JSON object");
    return $rows->[0];
}

sub sqlite_exec {
    my ($sql) = @_;
    open my $pipe, '|-', 'sqlite3', '-batch', '-bail', $db or die "sqlite3: $!";
    print {$pipe} $sql;
    close $pipe or die "sqlite3 exec failed ($?)";
}

sub sqlite_quote {
    my ($s) = @_;
    return 'NULL' unless defined $s;
    $s =~ s/'/''/g;
    return "'$s'";
}

# ---------------------------------------------------------------------------
# 1. Family and subcommand -h / --help succeed with closed stdin & no state
# ---------------------------------------------------------------------------
subtest 'help succeeds without touching state' => sub {
    ok(!-e $state_dir, 'state directory absent before help');

    for my $flag (qw(-h --help)) {
        my $auth_help = run_cli('authorization', $flag);
        is($auth_help->{exit}, 0, "authorization $flag exits 0");
        like($auth_help->{stdout}, qr/Usage:\s+servitor authorization/i, "authorization $flag prints usage");
        is($auth_help->{stderr}, '', "authorization $flag leaves stderr empty");

        my $res_help = run_cli('resource', $flag);
        is($res_help->{exit}, 0, "resource $flag exits 0");
        like($res_help->{stdout}, qr/Usage:\s+servitor resource/i, "resource $flag prints usage");
        is($res_help->{stderr}, '', "resource $flag leaves stderr empty");
    }

    for my $sub (qw(create list show history launches balance increase pause resume close)) {
        for my $flag (qw(-h --help)) {
            my $r = run_cli('authorization', $sub, $flag);
            is($r->{exit}, 0, "authorization $sub $flag exits 0");
            like($r->{stdout}, qr/Usage:/i, "authorization $sub $flag prints usage");
            is($r->{stderr}, '', "authorization $sub $flag leaves stderr empty");
        }
    }

    for my $sub (qw(catalog defaults list quota observe usage reconcile resume)) {
        for my $flag (qw(-h --help)) {
            my $r = run_cli('resource', $sub, $flag);
            is($r->{exit}, 0, "resource $sub $flag exits 0");
            like($r->{stdout}, qr/Usage:/i, "resource $sub $flag prints usage");
            is($r->{stderr}, '', "resource $sub $flag leaves stderr empty");
        }
    }

    ok(!-e $db, 'help did not initialize runs.sqlite3');
    ok(!-e $state_dir, 'help did not create state directory');
};

# ---------------------------------------------------------------------------
# 2. Successful empty queries on uninitialized state (closed stdin)
# ---------------------------------------------------------------------------
subtest 'empty queries succeed with intact JSON/JSONL shapes' => sub {
    my $fresh_state = "$tmp/empty-query-state";
    make_path($fresh_state);
    local $ENV{XDG_STATE_HOME} = $fresh_state;
    my $fresh_db = "$fresh_state/servitor/runs.sqlite3";

    is_deeply(assert_ok_jsonl(run_cli(qw(authorization list)), 'authorization list empty'),
        [], 'authorization list returns empty JSONL');
    is_deeply(assert_ok_jsonl(run_cli(qw(resource catalog)), 'resource catalog empty'),
        [], 'resource catalog returns empty JSONL');
    is_deeply(assert_ok_one_json(run_cli(qw(resource defaults)), 'resource defaults empty'),
        {}, 'resource defaults returns empty JSON object');
    is_deeply(assert_ok_jsonl(run_cli(qw(resource quota)), 'resource quota empty'),
        [], 'resource quota returns empty JSONL');
    ok(!-e $fresh_db, 'read-only empty discovery queries did not initialize runs.sqlite3');

    is_deeply(assert_ok_jsonl(run_cli(qw(resource list)), 'resource list empty'),
        [], 'resource list returns empty JSONL');
    is_deeply(assert_ok_one_json(run_cli(qw(resource usage)), 'resource usage empty'),
        { entries => [], refusals => [] }, 'resource usage returns empty collections');
    is_deeply(assert_ok_one_json(run_cli(qw(resource usage --run), $missing_uuid), 'resource usage --run empty'),
        { run => $missing_uuid, entries => [], refusals => [], resources => {} },
        'resource usage --run returns empty collections for unknown run');
};

# ---------------------------------------------------------------------------
# 3. Valid missing targets exit 44 with empty stdout and useful stderr
# ---------------------------------------------------------------------------
subtest 'valid missing targets exit 44' => sub {
    for my $sub (qw(show history launches balance)) {
        assert_fail(run_cli('authorization', $sub, '--id', $missing_uuid),
            44, "authorization $sub missing id");
    }
    for my $sub (qw(pause resume close)) {
        assert_fail(run_cli('authorization', $sub, '--id', $missing_uuid,
            '--expected', '1', '--operation-id', "miss-$sub"),
            44, "authorization $sub missing id");
    }
    assert_fail(run_cli(qw(authorization increase --id), $missing_uuid,
        qw(--expected 1 --operation-id miss-increase --resource pool --unit credits --amount 5)),
        44, 'authorization increase missing id');

    my $missing_spec_req = write_json("$tmp/missing-spec.json", {
        operation_id => 'missing-spec-op',
        spec => $missing_spec,
    });
    assert_fail(run_cli(qw(authorization create --file), $missing_spec_req),
        44, 'authorization create with missing spec revision');

    my $valid_metrics = write_json("$tmp/valid-metrics.json", { credits => 2 });
    assert_fail(run_cli(qw(resource reconcile), $missing_uuid, '--file', $valid_metrics),
        44, 'resource reconcile missing attempt');
    assert_fail(run_cli(qw(resource resume), $missing_uuid),
        44, 'resource resume missing checkpoint');
};

# ---------------------------------------------------------------------------
# 4. Bad syntax and invalid requests exit 2 without unintended writes
# ---------------------------------------------------------------------------
subtest 'bad syntax and invalid requests exit 2' => sub {
    # Authorization syntax & request validation
    assert_fail(run_cli('authorization'), 2, 'authorization missing subcommand');
    assert_fail(run_cli('authorization', 'bogus'), 2, 'authorization unknown subcommand');
    assert_fail(run_cli('authorization', 'list', '--extra'), 2, 'authorization list unexpected flag');
    assert_fail(run_cli('authorization', 'show', '--id', 'not-a-uuid'), 2, 'authorization show bad uuid');
    assert_fail(run_cli('authorization', 'balance', '--id', 'not-a-uuid'), 2, 'authorization balance bad uuid');
    assert_fail(run_cli('authorization', 'create'), 2, 'authorization create missing --file');
    assert_fail(run_cli('authorization', 'create', '--file', '-'), 2, 'authorization create --file - with closed stdin');
    assert_fail(run_cli('authorization', 'create', '--file', "$tmp/does-not-exist.json"),
        2, 'authorization create missing file');

    my $bad_json = write_raw("$tmp/bad.json", '{not-json');
    my $unknown_field = write_json("$tmp/unknown-field.json", {
        operation_id => 'bad-1', objective => 'Test', bogus => 1,
    });
    my $empty_obj = write_json("$tmp/empty-obj.json", {
        operation_id => 'bad-2', objective => '   ',
    });
    my $bad_mode = write_json("$tmp/bad-mode.json", {
        operation_id => 'bad-3', objective => 'Test', mode => 'unlimited',
    });
    my $bad_alloc = write_json("$tmp/bad-alloc.json", {
        operation_id => 'bad-4', objective => 'Test',
        allocations => [{ resource => 'pool', unit => 'credits', amount => 0 }],
    });
    assert_fail(run_cli(qw(authorization create --file), $bad_json), 2, 'authorization create malformed json');
    assert_fail(run_cli(qw(authorization create --file), $unknown_field), 2, 'authorization create unknown field');
    assert_fail(run_cli(qw(authorization create --file), $empty_obj), 2, 'authorization create blank objective');
    assert_fail(run_cli(qw(authorization create --file), $bad_mode), 2, 'authorization create invalid mode');
    assert_fail(run_cli(qw(authorization create --file), $bad_alloc), 2, 'authorization create invalid allocation');
    assert_fail(run_cli(qw(authorization pause --id), $missing_uuid, qw(--expected 0 --operation-id bad-rev)),
        2, 'authorization pause non-positive expected revision');
    assert_fail(run_cli(qw(authorization pause --id), $missing_uuid, '--expected', '1', '--operation-id', 'bad op!'),
        2, 'authorization pause invalid operation-id');
    assert_fail(run_cli(qw(authorization increase --id), $missing_uuid,
        qw(--expected 1 --operation-id bad-amt --resource pool --unit credits --amount 0)),
        2, 'authorization increase zero amount');

    # Resource syntax & request validation
    assert_fail(run_cli('resource'), 2, 'resource missing subcommand');
    assert_fail(run_cli('resource', 'bogus'), 2, 'resource unknown subcommand');
    assert_fail(run_cli('resource', '_policy'), 2, 'resource private subcommand blocked');
    assert_fail(run_cli('resource', '_begin'), 2, 'resource _begin blocked');
    assert_fail(run_cli('resource', 'catalog', '--extra'), 2, 'resource catalog extra arg');
    assert_fail(run_cli('resource', 'defaults', '--extra'), 2, 'resource defaults extra arg');
    assert_fail(run_cli('resource', 'list', '--extra'), 2, 'resource list extra arg');
    assert_fail(run_cli('resource', 'quota', '--extra'), 2, 'resource quota extra arg');
    assert_fail(run_cli('resource', 'usage', '--run'), 2, 'resource usage --run missing value');
    assert_fail(run_cli('resource', 'usage', '--bogus'), 2, 'resource usage unknown flag');
    assert_fail(run_cli('resource', 'observe'), 2, 'resource observe missing provider');
    assert_fail(run_cli('resource', 'reconcile'), 2, 'resource reconcile missing args');
    assert_fail(run_cli('resource', 'reconcile', $missing_uuid), 2, 'resource reconcile missing --file');
    assert_fail(run_cli('resource', 'resume'), 2, 'resource resume missing entry');
    assert_fail(run_cli('resource', 'resume', $missing_uuid, 'extra'), 2, 'resource resume extra arg');

    # Invalid project resource / run-defaults configs exit 2 in ordinary CLI
    write_json("$repo/.servitor/resources.json", {
        version => 1, resources => {}, providers => { alpha => 'missing' },
    });
    assert_fail(run_cli(qw(resource catalog)), 2, 'resource catalog invalid resources.json');
    assert_fail(run_cli(qw(resource list)), 2, 'resource list invalid resources.json');
    assert_fail(run_cli(qw(resource quota)), 2, 'resource quota invalid resources.json');

    write_json("$repo/.servitor/resources.json", {
        version => 1,
        resources => { pool => { max_parallel => 2 } },
        providers => { alpha => 'pool', beta => 'pool' },
        reports => { alpha => ['credits', 'tokens'], beta => ['credits'] },
    });
    write_json("$repo/.servitor/run-defaults.json", { version => 2, grants => {} });
    assert_fail(run_cli(qw(resource defaults)), 2, 'resource defaults invalid run-defaults.json');
    unlink "$repo/.servitor/run-defaults.json" or die $!;

    # Observe invalid inputs and unmapped provider
    my $valid_obs = encode_json({ version => 1, state => 'available', observed_at => int(time()) - 5 });
    assert_fail(run_cli({ stdin => $valid_obs }, qw(resource observe unmapped)),
        44, 'resource observe unmapped provider');
    assert_fail(run_cli(qw(resource observe alpha)),
        2, 'resource observe closed stdin');
    assert_fail(run_cli({ stdin => '{bad' }, qw(resource observe alpha)),
        2, 'resource observe malformed json');
    assert_fail(run_cli({ stdin => encode_json({ version => 1, state => 'bogus', observed_at => int(time()) - 5 }) },
        qw(resource observe alpha)),
        2, 'resource observe invalid quota state');

    # Confirm no unintended authorization writes occurred
    is_deeply(assert_ok_jsonl(run_cli(qw(authorization list)), 'authorization list still empty after bad requests'),
        [], 'bad requests created no authorizations');
};

# ---------------------------------------------------------------------------
# 5. Combined Authorization & Resource lifecycle, replay vs conflict (73),
#    stale/incompatible state (49), reconciliation & no double debit
# ---------------------------------------------------------------------------
my $run_auth_id;
my $create_file;
subtest 'combined authorization and resource lifecycle' => sub {
    write_json("$repo/.servitor/resources.json", {
        version => 1,
        resources => { pool => { max_parallel => 2 } },
        providers => { alpha => 'pool', beta => 'pool' },
        reports => { alpha => ['credits', 'tokens'], beta => ['credits'] },
    });
    write_json("$repo/.servitor/run-defaults.json", {
        version => 1,
        grants => { pool => { access => 'subscription' } },
    });

    my $catalog = assert_ok_jsonl(run_cli(qw(resource catalog)), 'resource catalog populated');
    is(scalar(@$catalog), 1, 'catalog lists configured resource');
    is($catalog->[0]{resource}, 'pool', 'catalog resource name intact');

    my $defaults = assert_ok_one_json(run_cli(qw(resource defaults)), 'resource defaults populated');
    is($defaults->{grants}{pool}{access}, 'subscription', 'defaults grant preserved');

    my $obs_in = encode_json({ version => 1, state => 'available', observed_at => int(time()) - 5 });
    my $obs_out = assert_ok_one_json(run_cli({ stdin => $obs_in }, qw(resource observe alpha)), 'resource observe valid');
    is($obs_out->{state}, 'available', 'observe reports available state');
    is($obs_out->{resource}, 'pool', 'observe maps provider to resource');

    my $quota = assert_ok_jsonl(run_cli(qw(resource quota)), 'resource quota after observe');
    is($quota->[0]{state}, 'available', 'quota reflects recorded observation');

    # Create measured Run via --file
    my $create_payload = {
        operation_id => 'run-create-1',
        objective    => 'Metered acceptance run',
        mode         => 'measured',
        allocations  => [{ resource => 'pool', unit => 'credits', amount => 10 }],
    };
    $create_file = write_json("$tmp/create-1.json", $create_payload);
    my $created = assert_ok_one_json(run_cli(qw(authorization create --file), $create_file),
        'authorization create measured');
    $run_auth_id = $created->{authorization_id};
    is($created->{revision}, 1, 'created at revision 1');
    is($created->{mode}, 'measured', 'mode is measured');
    is($created->{state}, 'active', 'state is active');
    ok($created->{spending_enabled}, 'spending enabled on active measured Run');

    # Create via stdin (--file -)
    my $stdin_payload = encode_json({ operation_id => 'run-create-stdin', objective => 'Via stdin' });
    my $created_stdin = assert_ok_one_json(
        run_cli({ stdin => $stdin_payload }, qw(authorization create --file -)),
        'authorization create via stdin');
    is($created_stdin->{mode}, 'shadow', 'stdin create defaults to shadow');

    # Idempotent replay returns identical receipt
    my $replayed = assert_ok_one_json(run_cli(qw(authorization create --file), $create_file),
        'authorization create replay');
    is_deeply($replayed, $created, 'replay returns identical receipt');

    # Conflicting operation_id reuse exits 73 without creating a new Run
    my $conflict_file = write_json("$tmp/create-conflict.json", {
        %$create_payload,
        allocations => [{ resource => 'pool', unit => 'credits', amount => 11 }],
    });
    assert_fail(run_cli(qw(authorization create --file), $conflict_file),
        73, 'authorization create conflicting operation_id');
    is(scalar(@{assert_ok_jsonl(run_cli(qw(authorization list)), 'list after create conflict')}),
        2, 'conflicting create did not add a Run');

    # Transitions: pause, replay, conflict (73), stale (49), incompatible (49), increase, resume, close
    my $paused = assert_ok_one_json(
        run_cli(qw(authorization pause --id), $run_auth_id, qw(--expected 1 --operation-id op-pause)),
        'authorization pause');
    is($paused->{revision}, 2, 'pause advances to revision 2');
    is($paused->{state}, 'paused', 'state is paused');
    ok(!$paused->{spending_enabled}, 'spending disabled when paused');

    my $paused_replay = assert_ok_one_json(
        run_cli(qw(authorization pause --id), $run_auth_id, qw(--expected 1 --operation-id op-pause)),
        'authorization pause replay');
    is_deeply($paused_replay, $paused, 'pause replay matches original receipt');

    assert_fail(
        run_cli(qw(authorization resume --id), $run_auth_id, qw(--expected 2 --operation-id op-pause)),
        73, 'operation_id reuse with different action');
    assert_fail(
        run_cli(qw(authorization close --id), $run_auth_id, qw(--expected 1 --operation-id op-stale-close)),
        49, 'stale expected revision');
    assert_fail(
        run_cli(qw(authorization pause --id), $run_auth_id, qw(--expected 2 --operation-id op-double-pause)),
        49, 'incompatible state: pause while paused');

    my @inc_cmd = (qw(authorization increase --id), $run_auth_id,
        qw(--expected 2 --operation-id op-inc --resource pool --unit credits --amount 5));
    my $inc = assert_ok_one_json(run_cli(@inc_cmd), 'authorization increase');
    is($inc->{revision}, 3, 'increase advances to revision 3');
    is($inc->{state}, 'paused', 'increase preserves paused state');
    is_deeply(assert_ok_one_json(run_cli(@inc_cmd), 'authorization increase replay'),
        $inc, 'increase replay returns identical receipt');

    assert_fail(
        run_cli(qw(authorization increase --id), $run_auth_id,
            qw(--expected 2 --operation-id op-inc --resource pool --unit credits --amount 6)),
        73, 'increase operation_id reuse with different amount');

    my $bal_after_inc = assert_ok_one_json(
        run_cli(qw(authorization balance --id), $run_auth_id), 'balance after increase');
    is($bal_after_inc->{resources}{pool}{units}{credits}{allocated}, 15,
        'no double allocation after replay and conflict');

    my $resumed = assert_ok_one_json(
        run_cli(qw(authorization resume --id), $run_auth_id, qw(--expected 3 --operation-id op-resume)),
        'authorization resume');
    is($resumed->{revision}, 4, 'resume advances to revision 4');
    is($resumed->{state}, 'active', 'state is active');

    my $closed = assert_ok_one_json(
        run_cli(qw(authorization close --id), $run_auth_id, qw(--expected 4 --operation-id op-close)),
        'authorization close');
    is($closed->{revision}, 5, 'close advances to revision 5');
    is($closed->{state}, 'closed', 'state is closed');

    assert_fail(
        run_cli(qw(authorization resume --id), $run_auth_id, qw(--expected 5 --operation-id op-reopen)),
        49, 'incompatible state: resume closed Run');
    assert_fail(
        run_cli(qw(authorization increase --id), $run_auth_id,
            qw(--expected 5 --operation-id op-closed-inc --resource pool --unit credits --amount 1)),
        49, 'incompatible state: increase closed Run');

    my $history = assert_ok_jsonl(run_cli(qw(authorization history --id), $run_auth_id), 'authorization history');
    is_deeply([map { $_->{action} } @$history], [qw(create pause increase resume close)],
        'history contains exactly 5 committed events');

    # Seed realistic SQLite rows for reconciliation, active-attempt rejection (49),
    # duplicate-reconcile rejection (49), no double debit, and controller checkpoint resume (49).
    pipe(my $hold_r, my $hold_w) or die "hold pipe: $!";
    my $holder_pid = fork();
    die "fork holder: $!" unless defined $holder_pid;
    if ($holder_pid == 0) {
        close $hold_w;
        my $buf;
        sysread($hold_r, $buf, 1);
        POSIX::_exit(0);
    }
    close $hold_r;
    my $holder_id = proc_identity($holder_pid);

    my $launch_id = '22222222-2222-4222-8222-222222222222';
    my $active_attempt = '33333333-3333-4333-8333-333333333333';
    my $missing_attempt = '44444444-4444-4444-8444-444444444444';
    my $ckpt_run = '55555555-5555-4555-8555-555555555555';
    my $ckpt_entry = '66666666-6666-4666-8666-666666666666';
    my $q_repo = sqlite_quote($repo);
    my $q_auth = sqlite_quote($run_auth_id);
    my $q_launch = sqlite_quote($launch_id);
    my $q_active = sqlite_quote($active_attempt);
    my $q_missing = sqlite_quote($missing_attempt);
    my $q_holder_id = sqlite_quote($holder_id);
    my $q_ckpt_run = sqlite_quote($ckpt_run);
    my $q_ckpt_entry = sqlite_quote($ckpt_entry);
    my $ckpt_payload = sqlite_quote(encode_json({
        cwd => $repo,
        env => { SERVITOR_EXECUTOR_REQUEST => "$tmp/controller-request.json" },
        cursor => ['alpha'],
    }));
    my $now = int(time());

    make_path($state_dir);
    sqlite_exec(<<"SQL");
CREATE TABLE IF NOT EXISTS quota_reports(
    project TEXT NOT NULL, resource TEXT NOT NULL, provider TEXT NOT NULL,
    attempt TEXT UNIQUE, observed_at INTEGER NOT NULL, state TEXT NOT NULL, report TEXT NOT NULL);
CREATE INDEX IF NOT EXISTS quota_by_resource ON quota_reports(project,resource,observed_at);
CREATE INDEX IF NOT EXISTS quota_known ON quota_reports(project,resource,observed_at) WHERE state<>'unknown';
CREATE TABLE IF NOT EXISTS resource_usage(
    attempt TEXT PRIMARY KEY, project TEXT NOT NULL, resource TEXT NOT NULL,
    run TEXT NOT NULL, provider TEXT NOT NULL, started INTEGER NOT NULL,
    state TEXT NOT NULL, metrics TEXT NOT NULL, pid INTEGER, identity TEXT);
CREATE INDEX IF NOT EXISTS resource_project ON resource_usage(project,resource);
CREATE INDEX IF NOT EXISTS resource_by_launch ON resource_usage(run);
CREATE TABLE IF NOT EXISTS measured_entries(
    attempt TEXT PRIMARY KEY, authorization_id TEXT NOT NULL, revision INTEGER NOT NULL, units TEXT NOT NULL);
CREATE TABLE IF NOT EXISTS resource_refusals(
    entry TEXT PRIMARY KEY, project TEXT NOT NULL, resource TEXT NOT NULL,
    run TEXT NOT NULL, provider TEXT NOT NULL, refused INTEGER NOT NULL,
    previous_attempt TEXT, reasons TEXT NOT NULL);
CREATE INDEX IF NOT EXISTS refusal_by_launch ON resource_refusals(project,run);
CREATE TABLE IF NOT EXISTS runs(
    id TEXT PRIMARY KEY, parent TEXT, root TEXT NOT NULL, project TEXT NOT NULL,
    generation INTEGER NOT NULL, state TEXT NOT NULL, detail TEXT,
    updated INTEGER NOT NULL, pid INTEGER, identity TEXT, at_id TEXT);
CREATE TABLE IF NOT EXISTS launch_attribution(
    run_id TEXT PRIMARY KEY, authorization_id TEXT NOT NULL);
CREATE TABLE IF NOT EXISTS provider_attempts(
    attempt_id TEXT PRIMARY KEY, run_id TEXT NOT NULL, provider TEXT NOT NULL,
    started_at INTEGER NOT NULL, session_handle TEXT, captured_at INTEGER,
    ended_at INTEGER, exit_status INTEGER);
CREATE TABLE IF NOT EXISTS admission_checkpoints(
    run TEXT PRIMARY KEY, entry TEXT NOT NULL, project TEXT NOT NULL, payload TEXT NOT NULL);
CREATE TABLE IF NOT EXISTS run_resources(
    run TEXT PRIMARY KEY, workdir TEXT NOT NULL, stamp TEXT NOT NULL,
    submitter INTEGER, identity TEXT);
INSERT INTO runs(id,parent,root,project,generation,state,detail,updated,pid,identity,at_id)
VALUES($q_launch,NULL,$q_launch,$q_repo,0,'finished','',$now,NULL,NULL,NULL);
INSERT INTO launch_attribution(run_id,authorization_id) VALUES($q_launch,$q_auth);
INSERT INTO provider_attempts(attempt_id,run_id,provider,started_at,ended_at,exit_status)
VALUES($q_active,$q_launch,'alpha',$now,NULL,NULL),
      ($q_missing,$q_launch,'alpha',$now,$now,0);
INSERT INTO resource_usage(attempt,project,resource,run,provider,started,state,metrics,pid,identity)
VALUES($q_active,$q_repo,'pool',$q_launch,'alpha',$now,'pending','{}',$holder_pid,$q_holder_id),
      ($q_missing,$q_repo,'pool',$q_launch,'alpha',$now,'missing','{}',NULL,NULL);
INSERT INTO runs(id,parent,root,project,generation,state,detail,updated,pid,identity,at_id)
VALUES($q_ckpt_run,NULL,$q_ckpt_run,$q_repo,0,'admission_wait','waiting',$now,NULL,NULL,NULL);
INSERT INTO run_resources(run,workdir,stamp,submitter,identity)
VALUES($q_ckpt_run,$q_repo,'0:0',NULL,NULL);
INSERT INTO admission_checkpoints(run,entry,project,payload)
VALUES($q_ckpt_run,$q_ckpt_entry,$q_repo,$ckpt_payload);
SQL

    my $reconcile_file = write_json("$tmp/reconcile-3.json", { credits => 3 });
    my $empty_metrics = write_json("$tmp/reconcile-empty.json", {});
    my $neg_metrics = write_json("$tmp/reconcile-neg.json", { credits => -1 });

    # Active pending attempt cannot be reconciled (49)
    assert_fail(run_cli(qw(resource reconcile), $active_attempt, '--file', $reconcile_file),
        49, 'resource reconcile active pending attempt');

    # Release holder child cleanly
    close $hold_w;
    waitpid($holder_pid, 0);

    # Invalid metrics on existing attempt exit 2 without mutating state
    assert_fail(run_cli(qw(resource reconcile), $missing_attempt, '--file', "$tmp/no-such-metrics.json"),
        2, 'resource reconcile missing file');
    assert_fail(run_cli(qw(resource reconcile), $missing_attempt, '--file', $empty_metrics),
        2, 'resource reconcile empty metrics object');
    assert_fail(run_cli(qw(resource reconcile), $missing_attempt, '--file', $neg_metrics),
        2, 'resource reconcile negative metric');

    # Reconcile missing-report attempt once
    my $rec = assert_ok_one_json(
        run_cli(qw(resource reconcile), $missing_attempt, '--file', $reconcile_file),
        'resource reconcile valid');
    is_deeply($rec, { attempt => $missing_attempt, metrics => { credits => 3 } },
        'reconcile returns attempt and metrics');

    # Re-reconciling already-reported metric fails with 49 and does NOT double debit
    assert_fail(run_cli(qw(resource reconcile), $missing_attempt, '--file', $reconcile_file),
        49, 'resource reconcile already reported metric');

    my $bal_after_rec = assert_ok_one_json(
        run_cli(qw(authorization balance --id), $run_auth_id), 'balance after reconcile');
    is($bal_after_rec->{resources}{pool}{reconciled}, 1, 'exactly one reconciled attempt');
    is($bal_after_rec->{resources}{pool}{units}{credits}{reported}, 3,
        'reported credits equal 3 (no double debit)');

    my $launches = assert_ok_jsonl(
        run_cli(qw(authorization launches --id), $run_auth_id), 'authorization launches');
    is(scalar(@$launches), 2, 'launches lists both seeded attempts');

    my $usage_run = assert_ok_one_json(
        run_cli(qw(resource usage --run), $launch_id), 'resource usage --run');
    is(scalar(@{$usage_run->{entries}}), 2, 'usage --run lists both attempts');
    is($usage_run->{resources}{pool}{used}{credits}, 3, 'usage --run totals match single debit');

    # Controller-owned admission checkpoint cannot be resumed directly via CLI (49)
    assert_fail(run_cli(qw(resource resume), $ckpt_entry),
        49, 'resource resume controller-owned checkpoint');
};

# ---------------------------------------------------------------------------
# 6. Bounded SQLite contention exits 75 with empty stdout and useful stderr
# ---------------------------------------------------------------------------
subtest 'bounded SQLite lock contention exits 75' => sub {
    pipe(my $cmd_r, my $cmd_w) or die "lock cmd pipe: $!";
    pipe(my $ack_r, my $ack_w) or die "lock ack pipe: $!";
    my $locker = fork();
    die "fork locker: $!" unless defined $locker;
    if ($locker == 0) {
        close $cmd_w;
        close $ack_r;
        open STDIN, '<&', $cmd_r or POSIX::_exit(126);
        open STDOUT, '>&', $ack_w or POSIX::_exit(126);
        close $cmd_r;
        close $ack_w;
        exec 'sqlite3', '-batch', $db or POSIX::_exit(127);
    }
    close $cmd_r;
    close $ack_w;
    $cmd_w->autoflush(1);
    print {$cmd_w} "BEGIN EXCLUSIVE;\nSELECT 'LOCKED';\n";
    my $ack = <$ack_r> // '';
    chomp $ack;
    is($ack, 'LOCKED', 'exclusive SQLite lock acquired deterministically');

    my $auth_busy = run_cli(qw(authorization list));
    assert_fail($auth_busy, 75, 'authorization list under SQLite exclusive lock');
    cmp_ok($auth_busy->{elapsed}, '<', 30, 'authorization busy wait is bounded (<30s)');

    my $res_busy = run_cli(qw(resource usage));
    assert_fail($res_busy, 75, 'resource usage under SQLite exclusive lock');
    cmp_ok($res_busy->{elapsed}, '<', 30, 'resource busy wait is bounded (<30s)');

    print {$cmd_w} "ROLLBACK;\n.quit\n";
    close $cmd_w;
    close $ack_r;
    waitpid($locker, 0);

    # Immediately succeeds after lock release
    is(scalar(@{assert_ok_jsonl(run_cli(qw(authorization list)), 'authorization list after unlock')}),
        2, 'authorization list recovers after lock release');
    my $usage_after = assert_ok_one_json(run_cli(qw(resource usage)), 'resource usage after unlock');
    is(scalar(@{$usage_after->{entries}}), 2, 'resource usage recovers after lock release');
};

# ---------------------------------------------------------------------------
# 7. API mode (SERVITOR_API_ERRORS=1) compatibility preserved
# ---------------------------------------------------------------------------
subtest 'SERVITOR_API_ERRORS=1 compatibility preserved' => sub {
    my $api = { env => { SERVITOR_API_ERRORS => '1' } };

    assert_api_fail(run_cli($api, qw(authorization show --id not-a-uuid)),
        64, 'API mode invalid authorization UUID exits 64');
    assert_api_fail(run_cli($api, qw(authorization show --id), $missing_uuid),
        44, 'API mode missing authorization exits 44');
    assert_api_fail(run_cli($api, qw(authorization pause --id), $run_auth_id,
            qw(--expected 1 --operation-id api-stale)),
        49, 'API mode stale authorization revision exits 49');

    my $api_conflict = write_json("$tmp/api-conflict.json", {
        operation_id => 'run-create-1',
        objective    => 'Different objective',
    });
    assert_api_fail(run_cli($api, qw(authorization create --file), $api_conflict),
        73, 'API mode conflicting operation_id exits 73');

    # Invalid run-defaults.json -> 79, invalid resources.json -> 76
    write_json("$repo/.servitor/run-defaults.json", { version => 2, grants => {} });
    assert_api_fail(run_cli($api, qw(resource defaults)),
        79, 'API mode invalid run-defaults.json exits 79');

    write_json("$repo/.servitor/resources.json", {
        version => 1, resources => {}, providers => { alpha => 'missing' },
    });
    assert_api_fail(run_cli($api, qw(resource catalog)),
        76, 'API mode invalid resources.json exits 76');
};

done_testing();
