#!/usr/bin/env perl
use strict;
use warnings;
use Test::More;
use Cwd qw(abs_path);
use File::Path qw(make_path);
use File::Temp qw(tempdir);
use FindBin;
use JSON::PP qw(encode_json);
use POSIX ();
use Time::HiRes qw(time);

my $cli = abs_path("$FindBin::Bin/../bin/servitor");
my $tmp = tempdir('resource-resume-cli.XXXXXXXX', DIR => ($ENV{TMPDIR} || '/tmp'), CLEANUP => 1);
END { chdir '/' }

my $home = "$tmp/home";
my $state_home = "$tmp/state";
my $config_home = "$tmp/config";
my $cache_home = "$tmp/cache";
my $stub_bin = "$tmp/stub-bin";
my $repo = "$tmp/project";
make_path($home, $state_home, $config_home, $cache_home, $stub_bin, $repo);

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

sub write_raw {
    my ($path, $bytes, $mode) = @_;
    open my $fh, '>:raw', $path or die "$path: $!";
    print {$fh} $bytes;
    close $fh or die $!;
    chmod $mode, $path or die $! if defined $mode;
    return $path;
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

sub run_cli {
    my ($opts, @args) = ref($_[0]) eq 'HASH' ? @_ : ({}, @_);
    pipe(my $out_r, my $out_w) or die "stdout pipe: $!";
    pipe(my $err_r, my $err_w) or die "stderr pipe: $!";
    my $started = time();
    my $pid = fork();
    die "fork: $!" unless defined $pid;
    if ($pid == 0) {
        close $out_r;
        close $err_r;
        POSIX::close(0);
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
    local $/;
    my $stdout = <$out_r> // '';
    my $stderr = <$err_r> // '';
    close $out_r;
    close $err_r;
    waitpid($pid, 0);
    my $raw = $?;
    my $exit = ($raw & 127) ? (128 + ($raw & 127)) : ($raw >> 8);
    return {
        args    => \@args,
        exit    => $exit,
        stdout  => $stdout,
        stderr  => $stderr,
        elapsed => time() - $started,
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

sub sqlite_exec {
    my ($db, $sql) = @_;
    open my $pipe, '|-', 'sqlite3', '-batch', '-bail', $db or die "sqlite3: $!";
    print {$pipe} $sql;
    close $pipe or die "sqlite3 exec failed ($?)";
}

sub sqlite_val {
    my ($db, $sql) = @_;
    open my $pipe, '-|', 'sqlite3', '-batch', '-bail', $db, $sql or die "sqlite3: $!";
    local $/;
    my $val = <$pipe> // '';
    close $pipe or die "sqlite3 query failed ($?)";
    $val =~ s/\n\z//;
    return $val;
}

sub sqlite_quote {
    my ($s) = @_;
    return 'NULL' unless defined $s;
    $s =~ s/'/''/g;
    return "'$s'";
}

system('git', 'init', '-q', $repo) == 0 or die "git init failed";
chdir $repo or die "chdir $repo: $!";
system('git', '-c', 'user.name=P2 Fixture', '-c', 'user.email=p2@example.invalid',
    'commit', '-qm', 'base', '--allow-empty') == 0 or die "git commit failed";
make_path("$repo/.servitor/providers");

my $state_dir = "$state_home/servitor";
my $db = "$state_dir/runs.sqlite3";
my $missing_uuid = '11111111-1111-4111-8111-111111111111';

# 1. Help and bad syntax do not touch state
subtest 'help and invalid syntax do not touch state' => sub {
    for my $flag (qw(-h --help)) {
        my $r = run_cli('resource', 'resume', $flag);
        is($r->{exit}, 0, "resource resume $flag exits 0");
        like($r->{stdout}, qr/Usage:\s+servitor resource resume/i, "resource resume $flag prints usage");
        is($r->{stderr}, '', "resource resume $flag leaves stderr empty");
    }
    assert_fail(run_cli(qw(resource resume)), 2, 'missing entry');
    assert_fail(run_cli(qw(resource resume), $missing_uuid, 'extra'), 2, 'extra argument');
    assert_fail(run_cli(qw(resource resume), ''), 2, 'empty entry');
    assert_fail(run_cli(qw(resource resume --unknown)), 2, 'option-like entry');
    assert_fail(run_cli(qw(resource resume), "bad\nentry"), 2, 'control char in entry');
    ok(!-e $state_dir, 'help and invalid syntax did not create state directory');
};

# 2. Missing DB and uninitialized admission tables exit 44 without creating or mutating state
subtest 'absent checkpoint without DB or admission tables exits 44' => sub {
    assert_fail(run_cli(qw(resource resume), $missing_uuid), 44, 'missing runs.sqlite3');
    ok(!-e $state_dir, 'missing DB lookup did not create state directory');
    ok(!-e $db, 'missing DB lookup did not create runs.sqlite3');

    make_path($state_dir);
    sqlite_exec($db, "CREATE TABLE other_table(id TEXT PRIMARY KEY);\n");
    assert_fail(run_cli(qw(resource resume), $missing_uuid), 44, 'DB without admission tables');
    is(sqlite_val($db, "SELECT count(*) FROM sqlite_master WHERE type='table'"), '1',
        'uninitialized DB lookup did not create tables');
};

# 3. Conflict classifications (49) and missing (44) with initialized tables, no mutation
subtest 'controller-owned, active, incompatible, and stale checkpoints exit 49 without mutation' => sub {
    my $now = int(time());
    my $q_repo = sqlite_quote($repo);
    sqlite_exec($db, <<"SQL");
CREATE TABLE IF NOT EXISTS runs(
    id TEXT PRIMARY KEY, parent TEXT, root TEXT NOT NULL, project TEXT NOT NULL,
    generation INTEGER NOT NULL, state TEXT NOT NULL, detail TEXT,
    updated INTEGER NOT NULL, pid INTEGER, identity TEXT, at_id TEXT);
CREATE TABLE IF NOT EXISTS events(run TEXT, time INTEGER, state TEXT, detail TEXT);
CREATE TABLE IF NOT EXISTS stopped(run TEXT PRIMARY KEY);
CREATE TABLE IF NOT EXISTS run_resources(
    run TEXT PRIMARY KEY, workdir TEXT NOT NULL, stamp TEXT NOT NULL,
    submitter INTEGER, identity TEXT);
CREATE TABLE IF NOT EXISTS admission_checkpoints(
    run TEXT PRIMARY KEY, entry TEXT UNIQUE NOT NULL, project TEXT NOT NULL, payload TEXT NOT NULL);
SQL

    assert_fail(run_cli(qw(resource resume), $missing_uuid), 44, 'initialized tables, unknown entry');

    # Seed controller-owned checkpoint
    my $ctrl_run = '22222222-2222-4222-8222-222222222222';
    my $ctrl_entry = '33333333-3333-4333-8333-333333333333';
    my $ctrl_payload = encode_json({
        cwd => $repo,
        env => { SERVITOR_EXECUTOR_REQUEST => "$tmp/controller-request.json" },
        cursor => ['alpha'],
    });
    sqlite_exec($db, sprintf(
        "INSERT INTO runs VALUES(%s,NULL,%s,%s,0,'admission_wait','waiting',%d,NULL,NULL,NULL);
         INSERT INTO run_resources VALUES(%s,%s,'0:0',NULL,NULL);
         INSERT INTO admission_checkpoints VALUES(%s,%s,%s,%s);",
        sqlite_quote($ctrl_run), sqlite_quote($ctrl_run), $q_repo, $now,
        sqlite_quote($ctrl_run), $q_repo,
        sqlite_quote($ctrl_run), sqlite_quote($ctrl_entry), $q_repo, sqlite_quote($ctrl_payload),
    ));
    assert_fail(run_cli(qw(resource resume), $ctrl_entry), 49, 'controller-owned checkpoint');
    is(sqlite_val($db, "SELECT state FROM runs WHERE id=" . sqlite_quote($ctrl_run)),
        'admission_wait', 'controller checkpoint run state unchanged');
    is(sqlite_val($db, "SELECT count(*) FROM events"), '0', 'controller refusal wrote no events');

    # Seed active admitting checkpoint owned by live child
    pipe(my $hold_r, my $hold_w) or die "hold pipe: $!";
    my $holder_pid = fork();
    die "fork: $!" unless defined $holder_pid;
    if ($holder_pid == 0) {
        close $hold_w;
        my $buf;
        sysread($hold_r, $buf, 1);
        POSIX::_exit(0);
    }
    close $hold_r;
    my $holder_id = proc_identity($holder_pid);

    my $active_run = '44444444-4444-4444-8444-444444444444';
    my $active_entry = '55555555-5555-4555-8555-555555555555';
    sqlite_exec($db, sprintf(
        "INSERT INTO runs VALUES(%s,NULL,%s,%s,0,'admitting',%s,%d,%d,%s,NULL);
         INSERT INTO run_resources VALUES(%s,%s,'0:0',NULL,NULL);
         INSERT INTO admission_checkpoints VALUES(%s,%s,%s,%s);",
        sqlite_quote($active_run), sqlite_quote($active_run), $q_repo, sqlite_quote($active_entry),
        $now, $holder_pid, sqlite_quote($holder_id),
        sqlite_quote($active_run), $q_repo,
        sqlite_quote($active_run), sqlite_quote($active_entry), $q_repo, sqlite_quote('{}'),
    ));
    assert_fail(run_cli(qw(resource resume), $active_entry), 49, 'active admitting checkpoint');
    is(sqlite_val($db, "SELECT pid FROM runs WHERE id=" . sqlite_quote($active_run)),
        "$holder_pid", 'active admitting owner unchanged');
    is(sqlite_val($db, "SELECT count(*) FROM events"), '0', 'active refusal wrote no events');
    close $hold_w;
    waitpid($holder_pid, 0);

    # Seed incompatible run state (stopped) with checkpoint row still present
    my $incompat_run = '66666666-6666-4666-8666-666666666666';
    my $incompat_entry = '77777777-7777-4777-8777-777777777777';
    sqlite_exec($db, sprintf(
        "INSERT INTO runs VALUES(%s,NULL,%s,%s,0,'stopped','stopped',%d,NULL,NULL,NULL);
         INSERT INTO run_resources VALUES(%s,%s,'0:0',NULL,NULL);
         INSERT INTO admission_checkpoints VALUES(%s,%s,%s,%s);",
        sqlite_quote($incompat_run), sqlite_quote($incompat_run), $q_repo, $now,
        sqlite_quote($incompat_run), $q_repo,
        sqlite_quote($incompat_run), sqlite_quote($incompat_entry), $q_repo, sqlite_quote('{}'),
    ));
    assert_fail(run_cli(qw(resource resume), $incompat_entry), 49, 'incompatible run state');
    is(sqlite_val($db, "SELECT state FROM runs WHERE id=" . sqlite_quote($incompat_run)),
        'stopped', 'incompatible run state unchanged');
    is(sqlite_val($db, "SELECT count(*) FROM events"), '0', 'incompatible refusal wrote no events');

    # Seed stale checkpoint whose admission directory is missing
    my $stale_run = '88888888-8888-4888-8888-888888888888';
    my $stale_entry = '99999999-9999-4999-8999-999999999999';
    sqlite_exec($db, sprintf(
        "INSERT INTO runs VALUES(%s,NULL,%s,%s,0,'admission_wait','waiting',%d,NULL,NULL,NULL);
         INSERT INTO run_resources VALUES(%s,%s,'0:0',NULL,NULL);
         INSERT INTO admission_checkpoints VALUES(%s,%s,%s,%s);",
        sqlite_quote($stale_run), sqlite_quote($stale_run), $q_repo, $now,
        sqlite_quote($stale_run), sqlite_quote("$tmp/missing-workdir"),
        sqlite_quote($stale_run), sqlite_quote($stale_entry), $q_repo,
        sqlite_quote(encode_json({ cwd => $repo, env => {}, cursor => ['alpha'] })),
    ));
    assert_fail(run_cli(qw(resource resume), $stale_entry), 49, 'missing admission workdir');
    is(sqlite_val($db, "SELECT state FROM runs WHERE id=" . sqlite_quote($stale_run)),
        'admission_wait', 'stale workdir run state unchanged');
    is(sqlite_val($db, "SELECT count(*) FROM events"), '0', 'stale workdir refusal wrote no events');
};

# 4. Bounded SQLite contention exits 75 and recovers after unlock
subtest 'bounded SQLite contention exits 75' => sub {
    pipe(my $cmd_r, my $cmd_w) or die "cmd pipe: $!";
    pipe(my $ack_r, my $ack_w) or die "ack pipe: $!";
    my $locker = fork();
    die "fork: $!" unless defined $locker;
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
    chomp(my $ack = <$ack_r> // '');
    is($ack, 'LOCKED', 'exclusive lock acquired');

    my $busy = run_cli(qw(resource resume), $missing_uuid);
    assert_fail($busy, 75, 'resource resume under exclusive SQLite lock');
    cmp_ok($busy->{elapsed}, '<', 30, 'busy timeout is bounded (<30s)');

    print {$cmd_w} "ROLLBACK;\n.quit\n";
    close $cmd_w;
    close $ack_r;
    waitpid($locker, 0);

    assert_fail(run_cli(qw(resource resume), $missing_uuid), 44, 'recovers to 44 after lock release');
};

# 5. Storage corruption stays visible (not masked as 44, 49, or 75)
subtest 'storage corruption remains visible' => sub {
    # Corrupt JSON payload in admission_checkpoints
    my $bad_run = 'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa';
    my $bad_entry = 'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb';
    my $now = int(time());
    my $q_repo = sqlite_quote($repo);
    sqlite_exec($db, sprintf(
        "INSERT INTO runs VALUES(%s,NULL,%s,%s,0,'admission_wait','waiting',%d,NULL,NULL,NULL);
         INSERT INTO run_resources VALUES(%s,%s,'0:0',NULL,NULL);
         INSERT INTO admission_checkpoints VALUES(%s,%s,%s,'{corrupt-json');",
        sqlite_quote($bad_run), sqlite_quote($bad_run), $q_repo, $now,
        sqlite_quote($bad_run), $q_repo,
        sqlite_quote($bad_run), sqlite_quote($bad_entry), $q_repo,
    ));
    my $bad_json = run_cli(qw(resource resume), $bad_entry);
    ok($bad_json->{exit} != 0 && $bad_json->{exit} != 2 && $bad_json->{exit} != 44
        && $bad_json->{exit} != 49 && $bad_json->{exit} != 75,
        "corrupt checkpoint payload not masked (exit $bad_json->{exit})");
    is($bad_json->{stdout}, '', 'corrupt payload leaves stdout empty');
    like($bad_json->{stderr}, qr/\S/, 'corrupt payload reports stderr');

    # Corrupt SQLite file
    my $corrupt_state = "$tmp/corrupt-state";
    make_path("$corrupt_state/servitor");
    write_raw("$corrupt_state/servitor/runs.sqlite3", "not a valid sqlite database\n");
    my $bad_db = run_cli({ env => { XDG_STATE_HOME => $corrupt_state } },
        qw(resource resume), $missing_uuid);
    ok($bad_db->{exit} != 0 && $bad_db->{exit} != 2 && $bad_db->{exit} != 44
        && $bad_db->{exit} != 49 && $bad_db->{exit} != 75,
        "corrupt runs.sqlite3 not masked (exit $bad_db->{exit})");
    is($bad_db->{stdout}, '', 'corrupt DB leaves stdout empty');
    like($bad_db->{stderr}, qr/\S/, 'corrupt DB reports stderr');
};

# 6. Successful standalone resume via existing delegation path
subtest 'successful standalone resume and post-consumption 44' => sub {
    my $run_state = "$tmp/live-state";
    my $run_bin = "$tmp/live-bin";
    make_path($run_state, $run_bin);
    write_raw("$run_bin/at", "#!/bin/sh\nexec /bin/sh\n", 0755);
    write_raw("$repo/.servitor/providers/alpha", <<'SH', 0755);
#!/bin/sh
set -eu
echo ran >> calls
cat >/dev/null
echo '{"credits":1}' > "$SERVITOR_USAGE_FILE"
SH
    write_raw("$repo/.servitor/resources.json", encode_json({
        version => 1,
        resources => { pool => { max_attempts => 0 } },
        providers => { alpha => 'pool' },
    }));

    my $env = {
        XDG_STATE_HOME => $run_state,
        PATH => "$run_bin:$stub_bin:/usr/bin:/bin",
    };
    my $sched = run_cli({ env => $env },
        qw(schedule --wait-resource --provider alpha --generation 1 --countdown 0 --prompt hello));
    is($sched->{exit}, 0, 'schedule parks on blocked resource');
    ok(!-e "$repo/calls", 'provider not invoked while blocked');

    my $live_db = "$run_state/servitor/runs.sqlite3";
    my $entry = sqlite_val($live_db, "SELECT entry FROM admission_checkpoints ORDER BY rowid DESC LIMIT 1");
    ok(length($entry), 'admission checkpoint recorded');

    write_raw("$repo/.servitor/resources.json", encode_json({
        version => 1,
        resources => { pool => { max_attempts => 1 } },
        providers => { alpha => 'pool' },
    }));
    my $res = run_cli({ env => $env }, qw(resource resume), $entry);
    is($res->{exit}, 0, 'standalone resource resume succeeds');
    is(sqlite_val($live_db, "SELECT state FROM runs ORDER BY rowid DESC LIMIT 1"),
        'finished', 'resumed run finished');
    open my $fh, '<', "$repo/calls" or die "calls: $!";
    my @calls = <$fh>;
    close $fh;
    is(scalar(@calls), 1, 'provider invoked once');

    assert_fail(run_cli({ env => $env }, qw(resource resume), $entry),
        44, 'consumed checkpoint exits 44 on replay');
    open $fh, '<', "$repo/calls" or die "calls: $!";
    @calls = <$fh>;
    close $fh;
    is(scalar(@calls), 1, 'replay did not invoke provider again');
};

done_testing();
