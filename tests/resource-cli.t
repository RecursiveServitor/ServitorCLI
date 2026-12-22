#!/usr/bin/env perl
use strict;
use warnings;
use FindBin;
use lib "$FindBin::Bin/../lib";
use File::Temp qw(tempdir);
use Cwd qw(abs_path);
use IO::Handle ();
use IPC::Open2 qw(open2);
use JSON::PP qw(encode_json decode_json);
use POSIX ();
use Test::More;
use Time::HiRes qw(sleep);

my $cli = abs_path("$FindBin::Bin/../bin/servitor");
my $resource_bin = abs_path("$FindBin::Bin/../lib/resource");
my $dir = tempdir(CLEANUP => 1);
END { chdir '/' }

my $state = "$dir/state";
my $db = "$state/servitor/runs.sqlite3";
my $work = "$dir/project";
mkdir $work or die $!;
mkdir "$dir/home" or die $!;
mkdir "$dir/config" or die $!;
mkdir "$dir/cache" or die $!;
mkdir "$dir/bin" or die $!;
chdir $work or die $!;

delete @ENV{grep { /^SERVITOR_/ } keys %ENV};
local $ENV{HOME} = "$dir/home";
local $ENV{XDG_STATE_HOME} = $state;
local $ENV{XDG_CONFIG_HOME} = "$dir/config";
local $ENV{XDG_CACHE_HOME} = "$dir/cache";
local $ENV{PATH} = "$dir/bin:$ENV{PATH}";

sub put {
    open my $fh, '>:raw', $_[0] or die "$_[0]: $!";
    print {$fh} $_[1];
    close $fh or die $!;
}
sub script { put(@_); chmod 0700, $_[0] or die $! }
sub read_file {
    open my $fh, '<:raw', $_[0] or die "$_[0]: $!";
    local $/;
    return scalar <$fh>;
}

sub invoke {
    my ($opts, @args) = @_;
    $opts = {} unless ref($opts) eq 'HASH';
    my $errfile = "$dir/stderr.tmp";
    my $pid = open my $pipe, '-|';
    die "fork: $!" unless defined $pid;
    if (!$pid) {
        if ($opts->{env}) {
            $ENV{$_} = $opts->{env}{$_} for keys %{$opts->{env}};
        }
        if (defined $opts->{stdin_file}) {
            open STDIN, '<:raw', $opts->{stdin_file} or POSIX::_exit(126);
        } elsif ($opts->{devnull_stdin}) {
            open STDIN, '<', '/dev/null' or POSIX::_exit(126);
        } else {
            POSIX::close(0);
        }
        open STDERR, '>', $errfile or POSIX::_exit(126);
        exec $cli, 'resource', @args or POSIX::_exit(127);
    }
    local $/;
    my $out = <$pipe> // '';
    close $pipe;
    my $code = $? >> 8;
    my $err = -f $errfile ? read_file($errfile) : '';
    return ($code, $out, $err);
}

sub expect_fail {
    my ($expected, $label, $opts, @args) = @_;
    my ($code, $out, $err) = invoke($opts, @args);
    is($code, $expected, "$label exits $expected") or diag("stderr: $err");
    is($out, '', "$label leaves stdout empty");
    ok(length($err) > 0, "$label writes stderr") unless $opts && $opts->{allow_empty_err};
    return $err;
}

# 1. Help at family and subcommand levels with closed stdin, without touching state.
for my $flag ('-h', '--help') {
    my ($code, $out, $err) = invoke({}, $flag);
    is($code, 0, "family $flag exits 0");
    like($out, qr/\AUsage: servitor resource /, "family $flag prints usage");
    is($err, '', "family $flag leaves stderr empty");
}
for my $sub (qw(catalog defaults list quota observe usage reconcile resume)) {
    for my $flag ('-h', '--help') {
        my ($code, $out, $err) = invoke({}, $sub, $flag);
        is($code, 0, "$sub $flag exits 0");
        like($out, qr/\AUsage: servitor resource \Q$sub\E\b/, "$sub $flag prints subcommand usage");
        is($err, '', "$sub $flag leaves stderr empty");
    }
}
ok(!-e $state, 'help does not create state directory');

# 2. Bad syntax / unknown subcommands / private ops via CLI exit 2 without touching state.
expect_fail(2, 'missing subcommand', {});
expect_fail(2, 'unknown subcommand', {}, 'bogus');
expect_fail(2, 'unknown subcommand --help', {}, 'bogus', '--help');
expect_fail(2, 'family help with extra arg', {}, '--help', 'extra');
expect_fail(2, 'subcommand help with extra arg', {}, 'list', '--help', 'extra');
my $priv_begin_err = expect_fail(2, 'private _begin blocked by CLI', {}, '_begin');
like($priv_begin_err, qr/Unknown resource subcommand/, 'private _begin diagnostic');
my $priv_policy_err = expect_fail(2, 'private _policy blocked by CLI', {}, '_policy');
like($priv_policy_err, qr/Unknown resource subcommand/, 'private _policy diagnostic');
expect_fail(2, 'catalog extra arg', {}, 'catalog', 'extra');
expect_fail(2, 'defaults extra arg', {}, 'defaults', 'extra');
expect_fail(2, 'list extra arg', {}, 'list', 'extra');
expect_fail(2, 'quota extra arg', {}, 'quota', 'extra');
expect_fail(2, 'usage missing --run value', {}, 'usage', '--run');
expect_fail(2, 'usage empty --run value', {}, 'usage', '--run', '');
expect_fail(2, 'usage duplicate --run', {}, 'usage', '--run', 'a', '--run', 'b');
expect_fail(2, 'usage unknown option', {}, 'usage', '--bogus');
expect_fail(2, 'usage extra positional', {}, 'usage', 'extra');
expect_fail(2, 'observe missing provider', {}, 'observe');
expect_fail(2, 'observe extra arg', {}, 'observe', 'alpha', 'extra');
expect_fail(2, 'observe invalid provider name', {}, 'observe', 'bad/name');
expect_fail(2, 'observe unknown option', {}, 'observe', '--bogus');
expect_fail(2, 'reconcile missing args', {}, 'reconcile');
expect_fail(2, 'reconcile missing --file', {}, 'reconcile', 'attempt-1');
expect_fail(2, 'reconcile missing attempt', {}, 'reconcile', '--file', 'metrics.json');
expect_fail(2, 'reconcile empty attempt', {}, 'reconcile', '', '--file', 'metrics.json');
expect_fail(2, 'reconcile duplicate --file', {}, 'reconcile', 'attempt-1', '--file', 'a', '--file', 'b');
expect_fail(2, 'reconcile extra arg', {}, 'reconcile', 'attempt-1', '--file', 'a', 'extra');
expect_fail(2, 'resume missing entry', {}, 'resume');
expect_fail(2, 'resume extra arg', {}, 'resume', 'entry-1', 'extra');
expect_fail(2, 'resume empty entry', {}, 'resume', '');
expect_fail(2, 'resume unknown flag', {}, 'resume', '--bogus');
ok(!-e $state, 'syntax errors do not create state directory');

# 3. Empty collections with closed stdin and no database creation.
{
    my ($code, $out, $err) = invoke({}, 'catalog');
    is($code, 0, 'unconfigured catalog exits 0');
    is($out, '', 'unconfigured catalog emits no rows');
    is($err, '', 'unconfigured catalog stderr empty');

    ($code, $out, $err) = invoke({}, 'defaults');
    is($code, 0, 'unconfigured defaults exits 0');
    is_deeply(decode_json($out), {}, 'unconfigured defaults returns empty object');

    ($code, $out, $err) = invoke({}, 'list');
    is($code, 0, 'unconfigured list exits 0');
    is($out, '', 'unconfigured list emits no rows');

    ($code, $out, $err) = invoke({}, 'quota');
    is($code, 0, 'unconfigured quota exits 0');
    is($out, '', 'unconfigured quota emits no rows');

    ($code, $out, $err) = invoke({}, 'usage');
    is($code, 0, 'empty usage exits 0');
    is_deeply(decode_json($out), { entries => [], refusals => [] }, 'empty usage JSON shape');

    my $missing_run = '11111111-1111-1111-1111-111111111111';
    ($code, $out, $err) = invoke({}, 'usage', '--run', $missing_run);
    is($code, 0, 'usage --run empty filter exits 0');
    is_deeply(decode_json($out), {
        run => $missing_run, entries => [], refusals => [], resources => {},
    }, 'usage --run empty filter JSON shape');

    ok(!-e $state, 'empty read queries do not create state directory');
}

# 4. Invalid config files -> exit 2 in CLI mode, API statuses 76/79 preserved.
mkdir '.servitor' or die $!;
put('.servitor/resources.json', '{not valid json');
expect_fail(2, 'catalog malformed resources.json', {}, 'catalog');
expect_fail(2, 'list malformed resources.json', {}, 'list');
expect_fail(2, 'quota malformed resources.json', {}, 'quota');
expect_fail(2, 'observe malformed resources.json', {}, 'observe', 'alpha');
expect_fail(76, 'catalog API mode malformed resources.json', { env => { SERVITOR_API_ERRORS => 1 }, allow_empty_err => 1 }, 'catalog');

put('.servitor/resources.json', encode_json({ version => 1, resources => {}, providers => { alpha => 'missing' } }));
expect_fail(2, 'catalog invalid binding', {}, 'catalog');
expect_fail(76, 'catalog API mode invalid binding', { env => { SERVITOR_API_ERRORS => 1 }, allow_empty_err => 1 }, 'catalog');

put('.servitor/run-defaults.json', '{bad json');
expect_fail(2, 'defaults malformed run-defaults.json', {}, 'defaults');
expect_fail(79, 'defaults API mode malformed run-defaults.json', { env => { SERVITOR_API_ERRORS => 1 }, allow_empty_err => 1 }, 'defaults');
unlink '.servitor/run-defaults.json' or die $!;

# Valid resources.json, still no database.
put('.servitor/resources.json', encode_json({
    version => 1,
    resources => { plan => { limits => { credits => 10 } } },
    providers => { alpha => 'plan' },
    reports => { alpha => ['credits'] },
}));

# Invalid run-defaults.json schemas -> typed ResourceConfig::Error (CLI 2, API 79).
require RunGrants;
for my $case (
    ['wrong version', { version => 2, grants => {} }, qr/version 1 with grants/],
    ['extra top-level field', { version => 1, grants => {}, extra => 1 }, qr/version 1 with grants/],
    ['non-object grants', { version => 1, grants => [] }, qr/Expected resource grants object/],
    ['invalid grant resource', { version => 1, grants => { 'BAD!' => { access => 'subscription' } } }, qr/Invalid grant resource/],
    ['invalid access mode', { version => 1, grants => { plan => { access => 'unlimited' } } }, qr/subscription or metered/],
    ['non-positive limit', { version => 1, grants => { plan => { access => 'metered', limits => { credits => 0 } } } }, qr/positive limits/],
    ['metered without limits', { version => 1, grants => { plan => { access => 'metered' } } }, qr/requires limits/],
    ['unmapped grant resource', { version => 1, grants => { unmapped => { access => 'subscription' } } }, qr/No provider mapped/],
) {
    my ($label, $data, $pattern) = @$case;
    put('.servitor/run-defaults.json', encode_json($data));
    eval { RunGrants::resolve($work, {}) };
    my $typed = $@;
    isa_ok($typed, 'ResourceConfig::Error', "RunGrants::resolve $label error");
    is($typed->{code}, 'invalid', "RunGrants::resolve $label code is invalid");
    my $cli_err = expect_fail(2, "defaults $label", {}, 'defaults');
    like($cli_err, $pattern, "defaults $label stderr diagnostic");
    expect_fail(79, "defaults API mode $label", { env => { SERVITOR_API_ERRORS => 1 }, allow_empty_err => 1 }, 'defaults');
}
unlink '.servitor/run-defaults.json' or die $!;
{
    my ($code, $out, $err) = invoke({}, 'catalog');
    is($code, 0, 'configured catalog exits 0');
    is_deeply(decode_json($out), {
        resource => 'plan',
        controls => { limits => { credits => 10 } },
        providers => [{ provider => 'alpha', reports => ['credits'] }],
    }, 'configured catalog JSON shape');

    ($code, $out, $err) = invoke({}, 'list');
    is($code, 0, 'configured list without DB exits 0');
    my $row = decode_json($out);
    is($row->{resource}, 'plan', 'list resource id');
    is($row->{attempts}, 0, 'list zero attempts without DB');
    is($row->{pending}, 0, 'list zero pending without DB');
    is($row->{interrupted}, 0, 'list zero interrupted without DB');

    ($code, $out, $err) = invoke({}, 'quota');
    is($code, 0, 'configured quota without DB exits 0');
    is_deeply(decode_json($out), { resource => 'plan', state => 'unknown', reason => 'missing' }, 'quota missing view');
    ok(!-e $state, 'configured read queries do not create state directory');
}

# 5. Reconcile validation before DB creation (2 for invalid file/metrics, 44 for missing attempt).
expect_fail(2, 'reconcile missing file', {}, 'reconcile', 'att-missing', '--file', 'does-not-exist.json');
put('bad.json', '{broken');
expect_fail(2, 'reconcile malformed file', {}, 'reconcile', 'att-missing', '--file', 'bad.json');
put('empty.json', '{}');
expect_fail(2, 'reconcile empty metrics', {}, 'reconcile', 'att-missing', '--file', 'empty.json');
put('neg.json', '{"credits":-1}');
expect_fail(2, 'reconcile negative counter', {}, 'reconcile', 'att-missing', '--file', 'neg.json');
put('badname.json', '{"BAD":1}');
expect_fail(2, 'reconcile invalid metric name', {}, 'reconcile', 'att-missing', '--file', 'badname.json');
put('good.json', '{"credits":4}');
my $miss_err = expect_fail(44, 'reconcile missing attempt without DB', {}, 'reconcile', 'att-missing', '--file', 'good.json');
like($miss_err, qr/Unknown attempt/, 'missing attempt diagnostic');
ok(!-e $state, 'reconcile missing attempt without DB does not create state directory');

# 6. Observe protocol: unmapped provider (44), closed/empty/oversized/malformed/invalid stdin (2), valid stdin (0).
my $now = time();
put('valid-obs.json', encode_json({ version => 1, state => 'available', observed_at => $now }));
my $unmapped_err = expect_fail(44, 'observe unmapped provider', {}, 'observe', 'gamma');
like($unmapped_err, qr/Unmapped quota provider/, 'unmapped provider diagnostic');
my $unmapped_valid_err = expect_fail(44, 'observe unmapped provider with valid payload', { stdin_file => 'valid-obs.json' }, 'observe', 'gamma');
like($unmapped_valid_err, qr/Unmapped quota provider/, 'unmapped provider with valid payload diagnostic');
expect_fail(2, 'observe invalid provider name with valid payload', { stdin_file => 'valid-obs.json' }, 'observe', 'bad/name');
expect_fail(2, 'observe closed stdin', {}, 'observe', 'alpha');
expect_fail(2, 'observe empty stdin', { devnull_stdin => 1 }, 'observe', 'alpha');
put('oversize.json', ' ' x 65537);
expect_fail(2, 'observe oversized stdin', { stdin_file => 'oversize.json' }, 'observe', 'alpha');
put('malformed-obs.json', '{bad');
expect_fail(2, 'observe malformed JSON', { stdin_file => 'malformed-obs.json' }, 'observe', 'alpha');
put('invalid-version.json', encode_json({ version => 2, state => 'available', observed_at => time() }));
expect_fail(2, 'observe invalid version', { stdin_file => 'invalid-version.json' }, 'observe', 'alpha');
put('future-obs.json', encode_json({ version => 1, state => 'available', observed_at => time() + 3600 }));
expect_fail(2, 'observe future timestamp', { stdin_file => 'future-obs.json' }, 'observe', 'alpha');
put('outcome-obs.json', encode_json({ version => 1, outcome => 'quota_exhausted', observed_at => time() }));
expect_fail(2, 'observe external outcome rejected', { stdin_file => 'outcome-obs.json' }, 'observe', 'alpha');
ok(!-e $db, 'rejected observe inputs do not initialize DB');

{
    my ($code, $out, $err) = invoke({ stdin_file => 'valid-obs.json' }, 'observe', 'alpha');
    is($code, 0, 'observe valid JSON exits 0') or diag($err);
    my $obs = decode_json($out);
    is($obs->{state}, 'available', 'observe returns recorded state');
    is($obs->{provider}, 'alpha', 'observe returns provider');
    is($obs->{resource}, 'plan', 'observe returns resource');
    is($obs->{source}, 'observer', 'observe returns observer source');
}

# 7. Reconcile conflicts (49) and missing target (44) against real attempts.
# Reserve an active pending attempt owned by a live child process.
pipe(my $hold_r, my $hold_w) or die $!;
pipe(my $done_r, my $done_w) or die $!;
my $live_pid = fork // die "fork: $!";
if (!$live_pid) {
    close $hold_r;
    close $done_w;
    open STDOUT, '>', "$dir/begin.out" or POSIX::_exit(126);
    open STDERR, '>', "$dir/begin.err" or POSIX::_exit(126);
    my $rc = system($^X, $resource_bin, '_begin', $work, 'alpha', 'run-live', 'att-live', $$);
    print {$hold_w} ($rc == 0 ? "ok\n" : "fail\n");
    close $hold_w;
    my $wait = <$done_r>;
    POSIX::_exit(0);
}
close $hold_w;
close $done_r;
my $started = <$hold_r>;
close $hold_r;
is($started, "ok\n", 'live attempt reserved');

# Active pending attempt -> conflict 49.
my $active_err = expect_fail(49, 'reconcile active attempt', {}, 'reconcile', 'att-live', '--file', 'good.json');
like($active_err, qr/Attempt still active/, 'active attempt diagnostic');

# Missing attempt when DB exists -> 44.
expect_fail(44, 'reconcile unknown attempt with DB', {}, 'reconcile', 'att-does-not-exist', '--file', 'good.json');

# Valid --run empty filter when DB exists -> 0.
{
    my ($code, $out, $err) = invoke({}, 'usage', '--run', '22222222-2222-2222-2222-222222222222');
    is($code, 0, 'usage --run empty filter with DB exits 0');
    is_deeply(decode_json($out), {
        run => '22222222-2222-2222-2222-222222222222', entries => [], refusals => [], resources => {},
    }, 'usage --run empty filter with DB shape');
}

# Let the live owner exit so att-live becomes an interrupted pending attempt.
close $done_w;
waitpid($live_pid, 0);

# Reconcile interrupted attempt succeeds -> 0.
{
    my ($code, $out, $err) = invoke({}, 'reconcile', 'att-live', '--file', 'good.json');
    is($code, 0, 'reconcile interrupted attempt exits 0') or diag($err);
    is_deeply(decode_json($out), { attempt => 'att-live', metrics => { credits => 4 } }, 'reconcile response');
}

# Reconciling already-reported counter -> conflict 49.
my $dup_err = expect_fail(49, 'reconcile already-reported counter', {}, 'reconcile', 'att-live', '--file', 'good.json');
like($dup_err, qr/Already reported: credits/, 'already-reported diagnostic');

# Reconciling a different, unreported counter on the same attempt succeeds -> 0.
put('extra.json', '{"tokens":9}');
{
    my ($code, $out, $err) = invoke({}, 'reconcile', 'att-live', '--file', 'extra.json');
    is($code, 0, 'reconcile additional counter exits 0') or diag($err);
    is_deeply(decode_json($out), { attempt => 'att-live', metrics => { credits => 4, tokens => 9 } }, 'merged counters');
}

# 8. Bounded SQLite contention -> exit 75 with empty stdout and useful stderr.
put('more.json', '{"extra_units":1}');
my $sql_pid;
END { kill 'TERM', $sql_pid if $sql_pid }
{
    $sql_pid = open2(my $sql_out, my $sql_in, 'sqlite3', '-batch', $db);
    $sql_in->autoflush(1);
    print {$sql_in} "BEGIN EXCLUSIVE;\nSELECT 'locked';\n";
    my $locked = <$sql_out>;
    is($locked, "locked\n", 'exclusive SQLite lock held');

    for my $case (
        ['list under SQLite lock', ['list']],
        ['usage under SQLite lock', ['usage']],
        ['reconcile under SQLite lock', ['reconcile', 'att-live', '--file', 'more.json']],
    ) {
        my ($label, $args) = @$case;
        my $busy_err = expect_fail(75, $label, {}, @$args);
        like($busy_err, qr/database is busy/, "$label busy diagnostic");
    }

    print {$sql_in} "ROLLBACK;\n.quit\n";
    close $sql_in;
    close $sql_out;
    waitpid($sql_pid, 0);
    $sql_pid = undef;
}

# After lock release, list, usage, and reconcile all succeed.
{
    my ($code, $out, $err) = invoke({}, 'list');
    is($code, 0, 'list succeeds after lock release');
    is(decode_json($out)->{used}{credits}, 4, 'list reflects reconciled usage');

    ($code, $out, $err) = invoke({}, 'usage', '--run', 'run-live');
    is($code, 0, 'usage succeeds after lock release');
    is(decode_json($out)->{entries}[0]{state}, 'reconciled', 'usage reflects reconciled state');

    ($code, $out, $err) = invoke({}, 'reconcile', 'att-live', '--file', 'more.json');
    is($code, 0, 'reconcile succeeds after lock release');
    is(decode_json($out)->{metrics}{extra_units}, 1, 'reconcile applied after lock release');
}

done_testing;
