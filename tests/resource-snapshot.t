#!/usr/bin/env perl
use strict;
use warnings;
use FindBin;
use Cwd qw(abs_path);
use File::Path qw(make_path);
use File::Temp qw(tempdir);
use IO::Handle ();
use IPC::Open2 qw(open2);
use JSON::PP qw(decode_json encode_json);
use POSIX ();
use Test::More;

my $cli = abs_path("$FindBin::Bin/../bin/servitor");
my $real_sqlite3 = '/usr/bin/sqlite3';
if (!-x $real_sqlite3) {
    chomp($real_sqlite3 = `command -v sqlite3` // '');
    die "Cannot locate sqlite3 binary\n" unless length($real_sqlite3) && -x $real_sqlite3;
}

my $tmp = tempdir('resource-snapshot.XXXXXXXX', DIR => ($ENV{TMPDIR} || '/tmp'), CLEANUP => 1);
END { chdir '/' }

my $home = "$tmp/home";
my $state_home = "$tmp/state";
my $config_home = "$tmp/config";
my $cache_home = "$tmp/cache";
my $stub_bin = "$tmp/stub-bin";
my $wrap_bin = "$tmp/wrap-bin";
my $repo = "$tmp/project";
make_path($home, $state_home, $config_home, $cache_home, $stub_bin, $wrap_bin, $repo);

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
my $base_path = "$stub_bin:/usr/bin:/bin";
$ENV{PATH} = $base_path;

# Deterministic sqlite3 wrapper: delegates to the real sqlite3 binary and,
# when TEST_SQLITE_HOOK is set, pauses once after a matching -readonly query
# finishes (before returning its stdout) so a real writer can commit between
# separate queries.
{
    open my $fh, '>', "$wrap_bin/sqlite3" or die "$wrap_bin/sqlite3: $!";
    print {$fh} <<'PERL';
#!/usr/bin/env perl
use strict;
use warnings;
use File::Temp qw(tempfile);

my $real = $ENV{TEST_REAL_SQLITE3} || '/usr/bin/sqlite3';
my $hook = $ENV{TEST_SQLITE_HOOK};
if (!defined($hook) || !length($hook)) {
    exec $real, @ARGV or die "exec $real: $!\n";
}

my $readonly = grep { $_ eq '-readonly' } @ARGV;
my $match_re = $ENV{TEST_SQLITE_MATCH} // 'FROM resource_usage';
my $sql = '';
my ($in_fh, $in_path);
if (!-t STDIN) {
    local $/;
    $sql = <STDIN> // '';
    ($in_fh, $in_path) = tempfile(DIR => $hook, UNLINK => 1);
    print {$in_fh} $sql;
    $in_fh->flush();
    seek($in_fh, 0, 0);
}
my $arg_text = join(' ', @ARGV);
my $should_hook = $readonly && (($sql =~ /$match_re/i) || ($arg_text =~ /$match_re/i));
my $armed = 0;
if ($should_hook && mkdir("$hook/fired")) {
    $armed = 1;
}

if (open my $log, '>>', "$hook/calls.log") {
    print {$log} ($readonly ? 'RO' : 'RW'), ' ', ($armed ? 'HOOK' : 'PASS'), "\n";
    close $log;
}

if (!$armed) {
    if ($in_fh) {
        open STDIN, '<&', $in_fh or die "dup stdin: $!\n";
    }
    exec $real, @ARGV or die "exec $real: $!\n";
}

my ($out_fh, $out_path) = tempfile(DIR => $hook, UNLINK => 1);
my ($err_fh, $err_path) = tempfile(DIR => $hook, UNLINK => 1);
my $pid = fork();
die "fork: $!\n" unless defined $pid;
if ($pid == 0) {
    if ($in_fh) {
        open STDIN, '<&', $in_fh or exit 126;
    }
    open STDOUT, '>&', $out_fh or exit 126;
    open STDERR, '>&', $err_fh or exit 126;
    exec $real, @ARGV or exit 127;
}
waitpid($pid, 0);
my $status = $?;

# Signal the test harness now that the query has finished reading, then wait
# for the concurrent writer to commit before returning stdout to the reader.
open my $trig, '>', "$hook/trigger" or die "open trigger: $!\n";
print {$trig} "hit\n";
close $trig;
open my $res, '<', "$hook/resume" or die "open resume: $!\n";
my $go = <$res>;
close $res;

seek($out_fh, 0, 0);
seek($err_fh, 0, 0);
local $/;
my $out = <$out_fh> // '';
my $err = <$err_fh> // '';
print STDOUT $out if length $out;
print STDERR $err if length $err;
exit($status >> 8);
PERL
    close $fh or die $!;
    chmod 0755, "$wrap_bin/sqlite3" or die $!;
}

sub run_cmd {
    system(@_) == 0 or die "Command failed: @_\n";
}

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

run_cmd('git', 'init', '-q', $repo);
chdir $repo or die "chdir $repo: $!";
run_cmd('git', '-c', 'user.name=P2 Fixture', '-c', 'user.email=p2@example.invalid',
    'commit', '-qm', 'base', '--allow-empty');
make_path("$repo/.servitor");

my $state_dir = "$state_home/servitor";
my $db = "$state_dir/runs.sqlite3";

write_json("$repo/.servitor/resources.json", {
    version   => 1,
    resources => {
        plan => { limits => { credits => 10 } },
        aux  => { limits => { credits => 5 } },
    },
    providers => { alpha => 'plan', beta => 'aux' },
    reports   => { alpha => ['credits'], beta => ['credits'] },
});

sub invoke {
    my ($opts, @args) = ref($_[0]) eq 'HASH' ? @_ : ({}, @_);
    pipe(my $out_r, my $out_w) or die "pipe: $!";
    pipe(my $err_r, my $err_w) or die "pipe: $!";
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
        exec $cli, 'resource', @args or POSIX::_exit(127);
    }
    close $out_w;
    close $err_w;
    local $/;
    my $out = <$out_r> // '';
    my $err = <$err_r> // '';
    close $out_r;
    close $err_r;
    waitpid($pid, 0);
    return ($? >> 8, $out, $err);
}

sub invoke_interleaved {
    my ($args, $match_re, $writer_cb) = @_;
    my $hook = tempdir('hook.XXXXXXXX', DIR => $tmp, CLEANUP => 1);
    POSIX::mkfifo("$hook/trigger", 0600) or die "mkfifo trigger: $!";
    POSIX::mkfifo("$hook/resume", 0600) or die "mkfifo resume: $!";

    pipe(my $out_r, my $out_w) or die "pipe: $!";
    pipe(my $err_r, my $err_w) or die "pipe: $!";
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
        $ENV{PATH} = "$wrap_bin:$base_path";
        $ENV{TEST_REAL_SQLITE3} = $real_sqlite3;
        $ENV{TEST_SQLITE_HOOK} = $hook;
        $ENV{TEST_SQLITE_MATCH} = $match_re;
        exec $cli, 'resource', @$args or POSIX::_exit(127);
    }
    close $out_w;
    close $err_w;

    # Wait deterministically for the reader's sqlite3 query to finish reading.
    open my $trig, '<', "$hook/trigger" or die "open trigger: $!";
    my $hit = <$trig> // '';
    close $trig;
    is($hit, "hit\n", "hook triggered for resource @$args");

    # Execute the real writer while the reader is paused before receiving rows.
    $writer_cb->();

    # Resume the reader.
    open my $res, '>', "$hook/resume" or die "open resume: $!";
    print {$res} "go\n";
    close $res;

    local $/;
    my $out = <$out_r> // '';
    my $err = <$err_r> // '';
    close $out_r;
    close $err_r;
    waitpid($pid, 0);
    return ($? >> 8, $out, $err);
}

sub exec_sql {
    my ($sql) = @_;
    make_path($state_dir);
    open my $pipe, '|-', $real_sqlite3, '-batch', '-bail', $db or die "sqlite3: $!";
    print {$pipe} $sql, "\n";
    close $pipe or die "sqlite3 failed: $?";
}

sub qsql {
    my ($s) = @_;
    $s =~ s/'/''/g;
    return "'$s'";
}

sub reset_db {
    unlink $db, "$db-wal", "$db-shm", "$db-journal", "$state_dir/usage.lock";
}

sub parse_jsonl {
    my ($out) = @_;
    return [ map { decode_json($_) } grep { /\S/ } split /\n/, $out ];
}

# 1. Fresh discovery with closed stdin creates neither DB nor usage.lock.
{
    my ($code, $out, $err) = invoke('list');
    is($code, 0, 'fresh list exits 0');
    is($err, '', 'fresh list stderr empty');
    my $rows = parse_jsonl($out);
    is(scalar @$rows, 2, 'fresh list returns both configured resources');
    is_deeply([map { $_->{resource} } @$rows], [qw(aux plan)], 'fresh list sorted by resource');
    is($rows->[0]{attempts}, 0, 'fresh list zero attempts');

    ($code, $out, $err) = invoke('usage');
    is($code, 0, 'fresh usage exits 0');
    is_deeply(decode_json($out), { entries => [], refusals => [] }, 'fresh usage empty shape');

    ($code, $out, $err) = invoke('usage', '--run', 'r-empty');
    is($code, 0, 'fresh usage --run exits 0');
    is_deeply(decode_json($out), {
        run => 'r-empty', entries => [], refusals => [], resources => {},
    }, 'fresh usage --run empty shape');

    ok(!-e $state_dir, 'fresh discovery does not create state dir, DB, or lock');
}

my $proj_q = qsql($repo);
my $credits3 = write_json("$tmp/credits3.json", { credits => 3 });

# 2. Regression: usage --run r interleaved with real resource reconcile a --file {"credits":3}.
{
    reset_db();
    exec_sql(<<"SQL");
CREATE TABLE resource_usage(
    attempt TEXT PRIMARY KEY, project TEXT NOT NULL, resource TEXT NOT NULL,
    run TEXT NOT NULL, provider TEXT NOT NULL, started INTEGER NOT NULL,
    state TEXT NOT NULL, metrics TEXT NOT NULL, pid INTEGER, identity TEXT);
CREATE TABLE resource_refusals(
    entry TEXT PRIMARY KEY, project TEXT NOT NULL, resource TEXT NOT NULL,
    run TEXT NOT NULL, provider TEXT NOT NULL, refused INTEGER NOT NULL,
    previous_attempt TEXT, reasons TEXT NOT NULL);
INSERT INTO resource_usage VALUES(
    'att-1', $proj_q, 'plan', 'run-1', 'alpha', 1700000001, 'missing', '{}', NULL, NULL);
SQL

    my ($code, $out, $err) = invoke_interleaved(
        ['usage', '--run', 'run-1'],
        'FROM resource_usage',
        sub {
            my ($wc, $wo, $we) = invoke('reconcile', 'att-1', '--file', $credits3);
            is($wc, 0, 'interleaved reconcile for usage exits 0') or diag($we);
            is_deeply(decode_json($wo), { attempt => 'att-1', metrics => { credits => 3 } },
                'interleaved reconcile response');
        },
    );
    is($code, 0, 'interleaved usage --run exits 0') or diag($err);
    is($err, '', 'interleaved usage --run stderr empty');
    my $data = decode_json($out);
    is($data->{run}, 'run-1', 'interleaved usage --run preserves run id');
    is(scalar @{$data->{entries}}, 1, 'interleaved usage --run has 1 entry');
    is($data->{entries}[0]{state}, 'missing', 'interleaved usage entry sees pre-reconcile state');
    is_deeply($data->{entries}[0]{metrics}, {}, 'interleaved usage entry sees pre-reconcile metrics');
    is_deeply($data->{resources}{plan}, {
        attempts => 1, pending => 0, unknown => 1, used => {}, reports => {},
    }, 'interleaved usage --run totals match pre-reconcile entry (no torn snapshot)');

    # Subsequent call sees reconciled state and totals consistently.
    ($code, $out, $err) = invoke('usage', '--run', 'run-1');
    is($code, 0, 'post-reconcile usage --run exits 0');
    my $after = decode_json($out);
    is($after->{entries}[0]{state}, 'reconciled', 'post-reconcile entry state is reconciled');
    is_deeply($after->{entries}[0]{metrics}, { credits => 3 }, 'post-reconcile entry metrics');
    is_deeply($after->{resources}{plan}, {
        attempts => 1, pending => 0, unknown => 0, used => { credits => 3 }, reports => { credits => 1 },
    }, 'post-reconcile usage --run totals match reconciled entry');
}

# 3. Regression: list interleaved with real resource reconcile a --file {"credits":3}.
{
    reset_db();
    exec_sql(<<"SQL");
CREATE TABLE resource_usage(
    attempt TEXT PRIMARY KEY, project TEXT NOT NULL, resource TEXT NOT NULL,
    run TEXT NOT NULL, provider TEXT NOT NULL, started INTEGER NOT NULL,
    state TEXT NOT NULL, metrics TEXT NOT NULL, pid INTEGER, identity TEXT);
INSERT INTO resource_usage VALUES(
    'att-2', $proj_q, 'plan', 'run-2', 'alpha', 1700000002, 'missing', '{}', NULL, NULL);
SQL

    my ($code, $out, $err) = invoke_interleaved(
        ['list'],
        'FROM resource_usage',
        sub {
            my ($wc, $wo, $we) = invoke('reconcile', 'att-2', '--file', $credits3);
            is($wc, 0, 'interleaved reconcile for list exits 0') or diag($we);
        },
    );
    is($code, 0, 'interleaved list exits 0') or diag($err);
    is($err, '', 'interleaved list stderr empty');
    my %by_res = map { $_->{resource} => $_ } @{parse_jsonl($out)};
    my $plan = $by_res{plan};
    is($plan->{attempts}, 1, 'interleaved list attempts == 1');
    is($plan->{pending}, 0, 'interleaved list pending == 0');
    is($plan->{unknown}, 1, 'interleaved list unknown == 1');
    is($plan->{interrupted}, 0, 'interleaved list interrupted == 0');
    is_deeply($plan->{used}, {}, 'interleaved list used matches pre-reconcile counts');
    is_deeply($plan->{reports}, {}, 'interleaved list reports matches pre-reconcile counts');
    is_deeply($plan->{blocked}, ['unknown credits'], 'interleaved list blocked matches pre-reconcile state');
    is_deeply($plan->{reasons}, [{ code => 'unknown', unit => 'credits' }],
        'interleaved list reasons match pre-reconcile state');

    # Subsequent list sees reconciled counts, totals, and unblocked decision consistently.
    ($code, $out, $err) = invoke('list');
    is($code, 0, 'post-reconcile list exits 0');
    %by_res = map { $_->{resource} => $_ } @{parse_jsonl($out)};
    $plan = $by_res{plan};
    is($plan->{unknown}, 0, 'post-reconcile list unknown == 0');
    is_deeply($plan->{used}, { credits => 3 }, 'post-reconcile list used');
    is_deeply($plan->{reports}, { credits => 1 }, 'post-reconcile list reports');
    is_deeply($plan->{blocked}, [], 'post-reconcile list unblocked');
    is_deeply($plan->{reasons}, [], 'post-reconcile list reasons empty');
}

# 4. Cross-resource consistency in list: atomic update to both aux and plan.
{
    reset_db();
    exec_sql(<<"SQL");
CREATE TABLE resource_usage(
    attempt TEXT PRIMARY KEY, project TEXT NOT NULL, resource TEXT NOT NULL,
    run TEXT NOT NULL, provider TEXT NOT NULL, started INTEGER NOT NULL,
    state TEXT NOT NULL, metrics TEXT NOT NULL, pid INTEGER, identity TEXT);
INSERT INTO resource_usage VALUES
    ('att-a', $proj_q, 'aux',  'run-3', 'beta',  1700000003, 'missing', '{}', NULL, NULL),
    ('att-p', $proj_q, 'plan', 'run-3', 'alpha', 1700000004, 'missing', '{}', NULL, NULL);
SQL

    my ($code, $out, $err) = invoke_interleaved(
        ['list'],
        'FROM resource_usage',
        sub {
            exec_sql(<<"SQL");
BEGIN IMMEDIATE;
UPDATE resource_usage SET state='reconciled', metrics='{"credits":2}' WHERE project=$proj_q;
COMMIT;
SQL
        },
    );
    is($code, 0, 'multi-resource interleaved list exits 0') or diag($err);
    my %by_res = map { $_->{resource} => $_ } @{parse_jsonl($out)};
    for my $id (qw(aux plan)) {
        is($by_res{$id}{unknown}, 1, "interleaved list $id unknown == 1");
        is_deeply($by_res{$id}{used}, {}, "interleaved list $id used == {}");
        is_deeply($by_res{$id}{blocked}, ['unknown credits'], "interleaved list $id blocked");
    }

    ($code, $out, $err) = invoke('list');
    is($code, 0, 'post-update multi-resource list exits 0');
    %by_res = map { $_->{resource} => $_ } @{parse_jsonl($out)};
    for my $id (qw(aux plan)) {
        is($by_res{$id}{unknown}, 0, "post-update list $id unknown == 0");
        is_deeply($by_res{$id}{used}, { credits => 2 }, "post-update list $id used");
        is_deeply($by_res{$id}{blocked}, [], "post-update list $id unblocked");
    }
}

# 5. Consistency between entries and refusals in unfiltered usage.
{
    reset_db();
    exec_sql(<<"SQL");
CREATE TABLE resource_usage(
    attempt TEXT PRIMARY KEY, project TEXT NOT NULL, resource TEXT NOT NULL,
    run TEXT NOT NULL, provider TEXT NOT NULL, started INTEGER NOT NULL,
    state TEXT NOT NULL, metrics TEXT NOT NULL, pid INTEGER, identity TEXT);
CREATE TABLE resource_refusals(
    entry TEXT PRIMARY KEY, project TEXT NOT NULL, resource TEXT NOT NULL,
    run TEXT NOT NULL, provider TEXT NOT NULL, refused INTEGER NOT NULL,
    previous_attempt TEXT, reasons TEXT NOT NULL);
INSERT INTO resource_usage VALUES(
    'att-u', $proj_q, 'plan', 'run-4', 'alpha', 1700000005, 'missing', '{}', NULL, NULL);
SQL

    my ($code, $out, $err) = invoke_interleaved(
        ['usage'],
        'FROM resource_usage',
        sub {
            exec_sql(<<"SQL");
BEGIN IMMEDIATE;
UPDATE resource_usage SET state='reconciled', metrics='{"credits":10}' WHERE attempt='att-u';
INSERT INTO resource_refusals VALUES(
    'ref-1', $proj_q, 'plan', 'run-4', 'alpha', 1700000006, 'att-u', '[{"code":"limit","unit":"credits"}]');
COMMIT;
SQL
        },
    );
    is($code, 0, 'interleaved unfiltered usage exits 0') or diag($err);
    my $before = decode_json($out);
    is($before->{entries}[0]{state}, 'missing', 'interleaved usage sees pre-commit entry');
    is_deeply($before->{refusals}, [], 'interleaved usage sees pre-commit refusals (no torn entry/refusal mix)');

    ($code, $out, $err) = invoke('usage');
    is($code, 0, 'post-commit unfiltered usage exits 0');
    my $after = decode_json($out);
    is($after->{entries}[0]{state}, 'reconciled', 'post-commit usage sees reconciled entry');
    is(scalar @{$after->{refusals}}, 1, 'post-commit usage sees refusal');
    is($after->{refusals}[0]{entry}, 'ref-1', 'post-commit refusal id');
    is_deeply($after->{refusals}[0]{reasons}, [{ code => 'limit', unit => 'credits' }],
        'post-commit refusal reasons');
}

# 6. Preexisting minimal schema compatibility and concurrent schema creation retry.
{
    reset_db();
    exec_sql(<<"SQL");
CREATE TABLE resource_usage(
    attempt TEXT PRIMARY KEY, project TEXT NOT NULL, resource TEXT NOT NULL,
    run TEXT NOT NULL, provider TEXT NOT NULL, started INTEGER NOT NULL,
    state TEXT NOT NULL, metrics TEXT NOT NULL, pid INTEGER, identity TEXT);
INSERT INTO resource_usage VALUES(
    'att-min', $proj_q, 'plan', 'run-min', 'alpha', 1700000007, 'reported', '{"credits":4}', NULL, NULL);
SQL

    my ($code, $out, $err) = invoke('usage', '--run', 'run-min');
    is($code, 0, 'minimal schema usage --run exits 0') or diag($err);
    my $min = decode_json($out);
    is_deeply([sort keys %{$min->{entries}[0]}],
        [qw(attempt metrics provider resource run started state)],
        'minimal schema entry has exact expected keys (no stray columns)');
    is_deeply($min->{refusals}, [], 'minimal schema refusals empty');
    is_deeply($min->{resources}{plan}, {
        attempts => 1, pending => 0, unknown => 0, used => { credits => 4 }, reports => { credits => 1 },
    }, 'minimal schema totals');

    # Concurrent table creation between schema check and snapshot query triggers retry.
    ($code, $out, $err) = invoke_interleaved(
        ['usage', '--run', 'run-min'],
        'FROM pragma_schema_version',
        sub {
            exec_sql(<<"SQL");
BEGIN IMMEDIATE;
CREATE TABLE resource_refusals(
    entry TEXT PRIMARY KEY, project TEXT NOT NULL, resource TEXT NOT NULL,
    run TEXT NOT NULL, provider TEXT NOT NULL, refused INTEGER NOT NULL,
    previous_attempt TEXT, reasons TEXT NOT NULL);
INSERT INTO resource_refusals VALUES(
    'ref-new', $proj_q, 'plan', 'run-min', 'alpha', 1700000008, 'att-min', '[{"code":"paused"}]');
COMMIT;
SQL
        },
    );
    is($code, 0, 'usage survives concurrent schema creation') or diag($err);
    my $retried = decode_json($out);
    is(scalar @{$retried->{entries}}, 1, 'retried usage has entry');
    is(scalar @{$retried->{refusals}}, 1, 'retried usage includes newly created refusal table row');
    is($retried->{refusals}[0]{entry}, 'ref-new', 'retried usage refusal id');

    # Refusals-only schema (no resource_usage table).
    reset_db();
    exec_sql(<<"SQL");
CREATE TABLE resource_refusals(
    entry TEXT PRIMARY KEY, project TEXT NOT NULL, resource TEXT NOT NULL,
    run TEXT NOT NULL, provider TEXT NOT NULL, refused INTEGER NOT NULL,
    previous_attempt TEXT, reasons TEXT NOT NULL);
INSERT INTO resource_refusals VALUES(
    'ref-only', $proj_q, '', 'run-ref', 'alpha', 1700000009, NULL, '[{"code":"unmapped"}]');
SQL

    ($code, $out, $err) = invoke('usage', '--run', 'run-ref');
    is($code, 0, 'refusals-only usage --run exits 0') or diag($err);
    my $ref_only = decode_json($out);
    is_deeply($ref_only->{entries}, [], 'refusals-only entries empty');
    is_deeply($ref_only->{resources}, {}, 'refusals-only resources empty');
    is(scalar @{$ref_only->{refusals}}, 1, 'refusals-only has 1 refusal');
    is($ref_only->{refusals}[0]{resource}, undef, 'empty resource maps to null');

    ($code, $out, $err) = invoke('list');
    is($code, 0, 'refusals-only list exits 0') or diag($err);
    my $list_rows = parse_jsonl($out);
    is($list_rows->[0]{attempts}, 0, 'refusals-only list reports zero attempts');
}

# 7. Bounded SQLite contention -> exit 75 with empty stdout and busy stderr.
{
    reset_db();
    exec_sql(<<"SQL");
CREATE TABLE resource_usage(
    attempt TEXT PRIMARY KEY, project TEXT NOT NULL, resource TEXT NOT NULL,
    run TEXT NOT NULL, provider TEXT NOT NULL, started INTEGER NOT NULL,
    state TEXT NOT NULL, metrics TEXT NOT NULL, pid INTEGER, identity TEXT);
INSERT INTO resource_usage VALUES(
    'att-lock', $proj_q, 'plan', 'run-lock', 'alpha', 1700000010, 'reported', '{"credits":2}', NULL, NULL);
SQL

    my $sql_pid;
    local $SIG{TERM} = sub { kill 'TERM', $sql_pid if $sql_pid; exit 1 };
    $sql_pid = open2(my $sql_out, my $sql_in, $real_sqlite3, '-batch', $db);
    $sql_in->autoflush(1);
    print {$sql_in} "BEGIN EXCLUSIVE;\nSELECT 'locked';\n";
    my $locked = <$sql_out>;
    is($locked, "locked\n", 'exclusive SQLite lock held');

    for my $case (
        ['list under lock', ['list']],
        ['usage under lock', ['usage']],
        ['usage --run under lock', ['usage', '--run', 'run-lock']],
    ) {
        my ($label, $args) = @$case;
        my ($code, $out, $err) = invoke(@$args);
        is($code, 75, "$label exits 75");
        is($out, '', "$label leaves stdout empty");
        like($err, qr/database is busy/, "$label writes busy diagnostic");
    }

    print {$sql_in} "ROLLBACK;\n.quit\n";
    close $sql_in;
    close $sql_out;
    waitpid($sql_pid, 0);
    $sql_pid = undef;

    my ($code, $out, $err) = invoke('usage', '--run', 'run-lock');
    is($code, 0, 'usage --run succeeds after lock release');
    is(decode_json($out)->{resources}{plan}{used}{credits}, 2, 'usage --run returns expected data after lock release');
}

done_testing;
