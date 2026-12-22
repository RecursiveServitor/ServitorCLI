#!/usr/bin/env perl
use strict;
use warnings;
use FindBin;
use File::Path qw(make_path);
use File::Temp qw(tempdir);
use Test::More;
use JSON::PP qw(encode_json decode_json);
use POSIX qw(_exit);

my $cli = "$FindBin::Bin/../bin/servitor";
my $dir = tempdir(CLEANUP => 1, TMPDIR => 1);
END { chdir '/' }

local $ENV{HOME} = "$dir/home";
local $ENV{XDG_STATE_HOME} = "$dir/state";
local $ENV{XDG_CONFIG_HOME} = "$dir/config";
local $ENV{XDG_CACHE_HOME} = "$dir/cache";
make_path($ENV{HOME}, $ENV{XDG_STATE_HOME}, $ENV{XDG_CONFIG_HOME}, $ENV{XDG_CACHE_HOME});
delete @ENV{qw(
    SERVITOR_CONTROL_PROJECT SERVITOR_PROVIDER_PROJECT SERVITOR_PROVIDER_WORKSPACE
    SERVITOR_API_ERRORS SERVITOR_API_PROJECT
)};

sub git { system('git', @_) == 0 or die "git @_ failed\n" }
sub write_file {
    my ($path, $data) = @_;
    open my $fh, '>:raw', $path or die "$path: $!\n";
    print {$fh} $data;
    close $fh or die "$path: $!\n";
    return $path;
}
sub read_all {
    my ($path) = @_;
    open my $fh, '<:raw', $path or die "$path: $!\n";
    local $/;
    return <$fh> // '';
}

# Run bin/servitor with closed/devnull stdin (or explicit input) and capture status, stdout, stderr.
sub run_cli {
    my ($args, %opts) = @_;
    my $out_file = "$dir/stdout";
    my $err_file = "$dir/stderr";
    my $in_file;
    if (defined $opts{stdin}) {
        $in_file = write_file("$dir/stdin", $opts{stdin});
    }
    my $pid = fork // die "fork: $!\n";
    if (!$pid) {
        if ($opts{env}) {
            for my $k (keys %{$opts{env}}) {
                if (defined $opts{env}{$k}) { $ENV{$k} = $opts{env}{$k} }
                else { delete $ENV{$k} }
            }
        }
        if ($opts{close_stdin}) {
            POSIX::close(0);
        } elsif (defined $in_file) {
            open STDIN, '<:raw', $in_file or _exit(126);
        } else {
            open STDIN, '<', '/dev/null' or _exit(126);
        }
        open STDOUT, '>:raw', $out_file or _exit(126);
        open STDERR, '>:raw', $err_file or _exit(126);
        exec $cli, @$args or _exit(127);
    }
    waitpid($pid, 0);
    my $raw_status = $?;
    my $sig = $raw_status & 127;
    my $code = $sig ? -$sig : ($raw_status >> 8);
    return {
        code => $code,
        out  => read_all($out_file),
        err  => read_all($err_file),
    };
}

sub run_auth {
    my ($args, %opts) = @_;
    return run_cli(['authorization', @$args], %opts);
}

sub expect_fail {
    my ($res, $expected_code, $label, $err_re) = @_;
    is($res->{code}, $expected_code, "$label: exit $expected_code");
    is($res->{out}, '', "$label: stdout empty");
    if ($err_re) {
        like($res->{err}, $err_re, "$label: stderr matches");
    } else {
        like($res->{err}, qr/\S/, "$label: stderr non-empty");
    }
}

sub expect_ok_jsonl {
    my ($res, $label) = @_;
    is($res->{code}, 0, "$label: exit 0");
    is($res->{err}, '', "$label: stderr empty");
    my @lines = grep { length $_ } split /\n/, $res->{out};
    return map { decode_json($_) } @lines;
}

sub req_file {
    my ($payload) = @_;
    return write_file("$dir/req.json", encode_json($payload));
}

git('init', '-q', "$dir/repo");
chdir "$dir/repo" or die "chdir: $!\n";
git(qw(-c user.name=Trial -c user.email=trial@example.invalid commit -qm base --allow-empty));

my $db = "$ENV{XDG_STATE_HOME}/servitor/runs.sqlite3";
my $missing_uuid = '11111111-1111-4111-8111-111111111111';

# 1. Family and supported subcommand -h / --help succeed without touching state.
for my $flag (qw(-h --help)) {
    my $res = run_auth([$flag], close_stdin => 1);
    is($res->{code}, 0, "family $flag: exit 0");
    like($res->{out}, qr/Usage: servitor authorization/, "family $flag: usage on stdout");
    is($res->{err}, '', "family $flag: stderr empty");
}
for my $sub (qw(create list show history launches balance increase pause resume close)) {
    for my $flag (qw(-h --help)) {
        my $res = run_auth([$sub, $flag], close_stdin => 1);
        is($res->{code}, 0, "$sub $flag: exit 0");
        like($res->{out}, qr/Usage: servitor authorization/, "$sub $flag: usage on stdout");
        is($res->{err}, '', "$sub $flag: stderr empty");
    }
}
ok(!-e $db, 'help commands did not create runs.sqlite3');

# 2. Bad syntax exits 2 with empty stdout and useful stderr.
expect_fail(run_auth([]), 2, 'missing subcommand', qr/Usage:/);
expect_fail(run_auth(['bogus']), 2, 'unknown subcommand', qr/Usage:/);
expect_fail(run_auth(['bogus', '--help']), 2, 'unknown subcommand --help', qr/Usage:/);
expect_fail(run_auth(['--help', 'extra']), 2, 'family --help with extra arg', qr/Usage:/);
expect_fail(run_auth(['create', '--file', '-', '--help']), 2, 'mixed --help on create', qr/Usage:/);
expect_fail(run_auth(['list', '--unknown']), 2, 'unknown option on list', qr/Usage:/);
expect_fail(run_auth(['list', 'extra']), 2, 'extra arg on list', qr/Usage:/);
expect_fail(run_auth(['create']), 2, 'create missing --file', qr/Usage:/);
expect_fail(run_auth(['show', '--id']), 2, 'show missing --id value', qr/Usage:/);
ok(!-e $db, 'syntax errors did not create runs.sqlite3');

# 3. Empty list works with closed stdin and does not create DB.
{
    my $res = run_auth(['list'], close_stdin => 1);
    my @rows = expect_ok_jsonl($res, 'empty list');
    is_deeply(\@rows, [], 'empty list returns 0 lines');
    ok(!-e $db, 'empty list did not create runs.sqlite3');
}

# 4. Missing targets before DB exists exit 44.
for my $sub (qw(show history launches balance)) {
    expect_fail(run_auth([$sub, '--id', $missing_uuid]), 44, "$sub missing before DB", qr/Unknown authorization/);
}
for my $sub (qw(pause resume close)) {
    expect_fail(run_auth([$sub, '--id', $missing_uuid, '--expected', 1, '--operation-id', "miss-$sub"]),
        44, "$sub missing target", qr/authorization_missing/);
}
expect_fail(run_auth(['increase', '--id', $missing_uuid, '--expected', 1, '--operation-id', 'miss-inc',
    '--resource', 'personal', '--unit', 'credits', '--amount', 5]),
    44, 'increase missing target', qr/authorization_missing/);

# 5. Invalid payloads on create exit 2.
expect_fail(run_auth(['create', '--file', "$dir/does-not-exist.json"]), 2, 'create missing file');
expect_fail(run_auth(['create', '--file', $dir]), 2, 'create directory as file');
expect_fail(run_auth(['create', '--file', '-']), 2, 'create empty /dev/null stdin', qr/JSON/);
expect_fail(run_auth(['create', '--file', '-'], close_stdin => 1), 2, 'create closed fd 0 stdin', qr/JSON/);
expect_fail(run_auth(['create', '--file', write_file("$dir/bad.json", '{not json')]), 2, 'create malformed JSON', qr/JSON/);
for my $nonobj ('[]', 'null', '"hello"', '123') {
    expect_fail(run_auth(['create', '--file', '-'], stdin => $nonobj), 2, "create non-object $nonobj", qr/JSON object/);
}
expect_fail(run_auth(['create', '--file', req_file({operation_id => 'op', objective => 'ok', extra => 1})]),
    2, 'create unknown field', qr/Unknown creation field/);
expect_fail(run_auth(['create', '--file', req_file({objective => 'ok'})]),
    2, 'create missing operation_id', qr/operation_id/);
expect_fail(run_auth(['create', '--file', req_file({operation_id => 123, objective => 'ok'})]),
    2, 'create numeric operation_id', qr/operation_id/);
expect_fail(run_auth(['create', '--file', req_file({operation_id => 'bad op!', objective => 'ok'})]),
    2, 'create invalid operation_id chars', qr/operation_id/);
expect_fail(run_auth(['create', '--file', req_file({operation_id => 'no-src'})]),
    2, 'create missing objective and spec', qr/objective/i);
expect_fail(run_auth(['create', '--file', req_file({operation_id => 'blank', objective => "  \t\n"})]),
    2, 'create blank objective', qr/objective/i);
expect_fail(run_auth(['create', '--file', req_file({operation_id => 'bad-mode', objective => 'ok', mode => 'other'})]),
    2, 'create invalid mode', qr/mode/);
expect_fail(run_auth(['create', '--file', req_file({operation_id => 'bad-spec', spec => 'telos:spec:not-a-uuid:1'})]),
    2, 'create invalid spec syntax', qr/telos:spec/);
expect_fail(run_auth(['create', '--file', req_file({operation_id => 'bad-alloc', objective => 'ok', allocations => []})]),
    2, 'create empty allocations', qr/allocations/);
expect_fail(run_auth(['create', '--file', req_file({operation_id => 'bad-alloc2', objective => 'ok',
    allocations => [{resource => 'personal', unit => 'credits', amount => 0}]})]),
    2, 'create zero allocation amount', qr/resource, unit and amount/);
expect_fail(run_auth(['create', '--file', req_file({operation_id => 'bad-ov', objective => 'ok',
    mode => 'shadow', run_overrides => {}})]),
    2, 'create run_overrides in shadow mode', qr/measured/);

# 6. Missing Spec target on create exits 44.
expect_fail(run_auth(['create', '--file', req_file({
    operation_id => 'miss-spec-1',
    spec => "telos:spec:$missing_uuid:1",
})]), 44, 'create missing spec UUID', qr/unavailable/);

my $spec_body = write_file("$dir/spec.md", "Spec content\n");
my $pub_res = run_cli(['telos', 'spec', 'publish', '--title', 'Trial', '--body-file', $spec_body]);
my ($spec) = expect_ok_jsonl($pub_res, 'publish test spec');
expect_fail(run_auth(['create', '--file', req_file({
    operation_id => 'miss-spec-rev',
    spec => "telos:spec:$spec->{id}:2",
})]), 44, 'create missing spec revision', qr/unavailable/);

# 7. Invalid arguments on queries and mutations exit 2.
for my $sub (qw(show history launches balance)) {
    expect_fail(run_auth([$sub]), 2, "$sub missing --id", qr/UUID/);
    expect_fail(run_auth([$sub, '--id', 'not-a-uuid']), 2, "$sub invalid --id", qr/UUID/);
}
for my $sub (qw(pause resume close)) {
    expect_fail(run_auth([$sub, '--id', 'bad', '--expected', 1, '--operation-id', 'op']), 2, "$sub bad UUID", qr/UUID/);
    expect_fail(run_auth([$sub, '--id', $missing_uuid, '--expected', 0, '--operation-id', 'op']), 2, "$sub expected 0", qr/revision/);
    expect_fail(run_auth([$sub, '--id', $missing_uuid, '--expected', 'abc', '--operation-id', 'op']), 2, "$sub expected abc", qr/revision/);
    expect_fail(run_auth([$sub, '--id', $missing_uuid, '--expected', 1]), 2, "$sub missing op", qr/operation_id/);
    expect_fail(run_auth([$sub, '--id', $missing_uuid, '--expected', 1, '--operation-id', 'bad op']), 2, "$sub invalid op", qr/operation_id/);
}
for my $bad_amt (undef, '0', '-5', 'abc', '1.5', '1000000000000000') {
    my @args = ('increase', '--id', $missing_uuid, '--expected', 1, '--operation-id', 'op',
        '--resource', 'personal', '--unit', 'credits');
    push @args, ('--amount', $bad_amt) if defined $bad_amt;
    expect_fail(run_auth(\@args), 2, 'increase bad amount ' . ($bad_amt // 'undef'));
}
expect_fail(run_auth(['increase', '--id', $missing_uuid, '--expected', 1, '--operation-id', 'op',
    '--resource', 'BAD', '--unit', 'credits', '--amount', 5]), 2, 'increase bad resource');
expect_fail(run_auth(['increase', '--id', $missing_uuid, '--expected', 1, '--operation-id', 'op',
    '--resource', 'personal', '--unit', 'BAD UNIT', '--amount', 5]), 2, 'increase bad unit');

# 8. Successful queries, mutations, shapes, empty launches, and idempotency.
my $measured_req = {
    operation_id => 'create-m1',
    mode => 'measured',
    objective => 'Metered CLI trial',
    allocations => [{resource => 'personal', unit => 'credits', amount => 100}],
};
my ($r1) = expect_ok_jsonl(run_auth(['create', '--file', '-'], stdin => encode_json($measured_req)), 'create measured via stdin');
my $id1 = $r1->{authorization_id};
is($r1->{revision}, 1, 'measured create revision 1');
is($r1->{state}, 'active', 'measured create active');
is($r1->{mode}, 'measured', 'measured create mode');
ok($r1->{spending_enabled}, 'measured active spending_enabled true');

# Exact replay of create succeeds with identical receipt.
my ($r1_dup) = expect_ok_jsonl(run_auth(['create', '--file', req_file($measured_req)]), 'create measured replay');
is_deeply($r1_dup, $r1, 'create replay identical receipt');

my $spec_req = {
    operation_id => 'create-s1',
    spec => "telos:spec:$spec->{id}:1",
};
my ($r2) = expect_ok_jsonl(run_auth(['create', '--file', req_file($spec_req)]), 'create spec-pinned shadow');
my $id2 = $r2->{authorization_id};
is($r2->{mode}, 'shadow', 'spec-pinned default shadow mode');
ok(!$r2->{spending_enabled}, 'shadow spending_enabled false');

my @listed = expect_ok_jsonl(run_auth(['list'], close_stdin => 1), 'list two runs');
is(scalar @listed, 2, 'list returns 2 current receipts');

my ($shown) = expect_ok_jsonl(run_auth(['show', '--id', $id1], close_stdin => 1), 'show run 1');
is_deeply($shown, $r1, 'show matches create receipt');

my @launches = expect_ok_jsonl(run_auth(['launches', '--id', $id1], close_stdin => 1), 'empty launches');
is_deeply(\@launches, [], 'launches empty collection exits 0 with empty stdout');

my ($bal1) = expect_ok_jsonl(run_auth(['balance', '--id', $id1], close_stdin => 1), 'balance run 1');
is($bal1->{authorization_id}, $id1, 'balance authorization_id');
is($bal1->{revision}, 1, 'balance revision 1');
is($bal1->{resources}{personal}{units}{credits}{allocated}, 100, 'balance initial allocation');
is($bal1->{resources}{personal}{units}{credits}{remaining}, 100, 'balance initial remaining');

# Increase -> rev 2 (and replay).
my @inc1_args = ('increase', '--id', $id1, '--expected', 1, '--operation-id', 'inc-1',
    '--resource', 'personal', '--unit', 'credits', '--amount', 50);
my ($inc1) = expect_ok_jsonl(run_auth(\@inc1_args), 'increase rev 1->2');
is($inc1->{revision}, 2, 'increase revision 2');
is($inc1->{state}, 'active', 'increase preserves active');
my ($inc1_dup) = expect_ok_jsonl(run_auth(\@inc1_args), 'increase replay');
is_deeply($inc1_dup, $inc1, 'increase replay identical');

# Pause -> rev 3 (and replay).
my @pause1_args = ('pause', '--id', $id1, '--expected', 2, '--operation-id', 'pause-1');
my ($p1) = expect_ok_jsonl(run_auth(\@pause1_args), 'pause rev 2->3');
is($p1->{revision}, 3, 'pause revision 3');
is($p1->{state}, 'paused', 'pause state paused');
ok(!$p1->{spending_enabled}, 'paused spending_enabled false');
my ($p1_dup) = expect_ok_jsonl(run_auth(\@pause1_args), 'pause replay');
is_deeply($p1_dup, $p1, 'pause replay identical');

# Increase while paused -> rev 4.
my ($inc2) = expect_ok_jsonl(run_auth(['increase', '--id', $id1, '--expected', 3, '--operation-id', 'inc-2',
    '--resource', 'personal', '--unit', 'credits', '--amount', 25]), 'increase while paused');
is($inc2->{revision}, 4, 'increase while paused rev 4');
is($inc2->{state}, 'paused', 'increase while paused stays paused');

# Resume -> rev 5 (and replay).
my @res1_args = ('resume', '--id', $id1, '--expected', 4, '--operation-id', 'resume-1');
my ($res1) = expect_ok_jsonl(run_auth(\@res1_args), 'resume rev 4->5');
is($res1->{revision}, 5, 'resume revision 5');
is($res1->{state}, 'active', 'resume state active');
my ($res1_dup) = expect_ok_jsonl(run_auth(\@res1_args), 'resume replay');
is_deeply($res1_dup, $res1, 'resume replay identical');

# Close -> rev 6 (and replay).
my @close1_args = ('close', '--id', $id1, '--expected', 5, '--operation-id', 'close-1');
my ($cl1) = expect_ok_jsonl(run_auth(\@close1_args), 'close rev 5->6');
is($cl1->{revision}, 6, 'close revision 6');
is($cl1->{state}, 'closed', 'close state closed');
my ($cl1_dup) = expect_ok_jsonl(run_auth(\@close1_args), 'close replay');
is_deeply($cl1_dup, $cl1, 'close replay identical');

# Earlier replays still succeed after closure.
is_deeply((expect_ok_jsonl(run_auth(['create', '--file', req_file($measured_req)]), 'create replay after close'))[0],
    $r1, 'create replay after close');
is_deeply((expect_ok_jsonl(run_auth(\@inc1_args), 'increase replay after close'))[0],
    $inc1, 'increase replay after close');
is_deeply((expect_ok_jsonl(run_auth(\@pause1_args), 'pause replay after close'))[0],
    $p1, 'pause replay after close');

my @hist = expect_ok_jsonl(run_auth(['history', '--id', $id1]), 'history 6 revisions');
is_deeply([map { $_->{revision} } @hist], [1..6], 'history revisions 1..6');
is_deeply([map { $_->{action} } @hist], [qw(create increase pause increase resume close)], 'history actions');

my ($bal_final) = expect_ok_jsonl(run_auth(['balance', '--id', $id1]), 'final balance');
is($bal_final->{resources}{personal}{units}{credits}{allocated}, 175, 'balance sums all increases');

# 9. Missing targets after DB exists still exit 44.
for my $sub (qw(show history launches balance)) {
    expect_fail(run_auth([$sub, '--id', $missing_uuid]), 44, "$sub missing after DB", qr/Unknown authorization/);
}
expect_fail(run_auth(['pause', '--id', $missing_uuid, '--expected', 1, '--operation-id', 'miss-after-db']),
    44, 'pause missing after DB', qr/authorization_missing/);

# 10. Stale revisions and incompatible states exit 49.
expect_fail(run_auth(['resume', '--id', $id2, '--expected', 1, '--operation-id', 'resume-active']),
    49, 'resume active run', qr/revision_conflict/);
expect_fail(run_auth(['pause', '--id', $id1, '--expected', 1, '--operation-id', 'stale-pause']),
    49, 'pause stale revision', qr/revision_conflict/);
expect_fail(run_auth(['pause', '--id', $id1, '--expected', 6, '--operation-id', 'pause-closed']),
    49, 'pause closed run', qr/revision_conflict/);
expect_fail(run_auth(['resume', '--id', $id1, '--expected', 6, '--operation-id', 'resume-closed']),
    49, 'resume closed run', qr/revision_conflict/);
expect_fail(run_auth(['close', '--id', $id1, '--expected', 6, '--operation-id', 'close-closed']),
    49, 'close closed run', qr/revision_conflict/);
expect_fail(run_auth(['increase', '--id', $id1, '--expected', 6, '--operation-id', 'inc-closed',
    '--resource', 'personal', '--unit', 'credits', '--amount', 1]),
    49, 'increase closed run', qr/revision_conflict/);

# Pause id2 to test pause-on-paused and stale expected on paused.
expect_ok_jsonl(run_auth(['pause', '--id', $id2, '--expected', 1, '--operation-id', 'p2-1']), 'pause run 2');
expect_fail(run_auth(['pause', '--id', $id2, '--expected', 2, '--operation-id', 'p2-again']),
    49, 'pause already paused', qr/revision_conflict/);
expect_fail(run_auth(['increase', '--id', $id2, '--expected', 1, '--operation-id', 'inc-stale',
    '--resource', 'personal', '--unit', 'credits', '--amount', 5]),
    49, 'increase stale expected', qr/revision_conflict/);

# 11. Operation ID reuse with conflicting data exits 73.
expect_fail(run_auth(['create', '--file', req_file({%$measured_req, objective => 'Different'})]),
    73, 'create conflict different objective', qr/operation_conflict/);
expect_fail(run_auth(['create', '--file', req_file({%$measured_req,
    allocations => [{resource => 'personal', unit => 'credits', amount => 101}]})]),
    73, 'create conflict different allocation', qr/operation_conflict/);
expect_fail(run_auth(['increase', '--id', $id1, '--expected', 1, '--operation-id', 'inc-1',
    '--resource', 'personal', '--unit', 'credits', '--amount', 51]),
    73, 'increase conflict different amount', qr/operation_conflict/);
expect_fail(run_auth(['increase', '--id', $id1, '--expected', 1, '--operation-id', 'inc-1',
    '--resource', 'personal', '--unit', 'tokens', '--amount', 50]),
    73, 'increase conflict different unit', qr/operation_conflict/);
expect_fail(run_auth(['close', '--id', $id1, '--expected', 2, '--operation-id', 'pause-1']),
    73, 'transition conflict different action', qr/operation_conflict/);
expect_fail(run_auth(['pause', '--id', $id2, '--expected', 2, '--operation-id', 'pause-1']),
    73, 'transition conflict different run id', qr/operation_conflict/);

# 12. API mode (SERVITOR_API_ERRORS=1) keeps 64/44/49/73 behavior.
my %api = (env => {SERVITOR_API_ERRORS => '1'});
expect_fail(run_auth(['create', '--file', '-'], %api, stdin => '{bad'), 64, 'API malformed JSON');
expect_fail(run_auth(['show', '--id', 'bad-uuid'], %api), 64, 'API invalid UUID');
expect_fail(run_auth(['increase', '--id', $id1, '--expected', 1, '--operation-id', 'op',
    '--resource', 'personal', '--unit', 'credits', '--amount', '0'], %api), 64, 'API invalid amount');
expect_fail(run_auth(['create', '--file', req_file({operation_id => 'api-bad', objective => 'ok', extra => 1})], %api),
    64, 'API unknown creation field');
expect_fail(run_auth(['show', '--id', $missing_uuid], %api), 44, 'API missing authorization');
expect_fail(run_auth(['create', '--file', req_file({operation_id => 'api-miss-spec', spec => "telos:spec:$missing_uuid:1"})], %api),
    44, 'API missing spec');
{
    my $r = run_auth(['pause', '--id', $id2, '--expected', 2, '--operation-id', 'api-conflict'], %api);
    is($r->{code}, 49, 'API revision conflict exits 49');
    is($r->{out}, '', 'API revision conflict stdout empty');
}
{
    my $r = run_auth(['close', '--id', $id1, '--expected', 2, '--operation-id', 'pause-1'], %api);
    is($r->{code}, 73, 'API operation conflict exits 73');
    is($r->{out}, '', 'API operation conflict stdout empty');
}

# 13. Bounded SQLite contention exits 75 with empty stdout and useful stderr.
{
    pipe(my $in_r, my $in_w) or die "pipe: $!\n";
    pipe(my $out_r, my $out_w) or die "pipe: $!\n";
    my $locker = fork // die "fork: $!\n";
    if (!$locker) {
        close $in_w;
        close $out_r;
        open STDIN, '<&', $in_r or _exit(126);
        open STDOUT, '>&', $out_w or _exit(126);
        exec 'sqlite3', '-batch', $db or _exit(127);
    }
    close $in_r;
    close $out_w;
    select((select($in_w), $| = 1)[0]);
    print {$in_w} "BEGIN EXCLUSIVE;\nSELECT 'LOCKED';\n";
    my $ready = <$out_r>;
    like($ready // '', qr/LOCKED/, 'sqlite3 exclusive lock acquired');

    expect_fail(run_auth(['show', '--id', $id2]), 75, 'read under SQLite lock', qr/database is busy/);
    expect_fail(run_auth(['resume', '--id', $id2, '--expected', 2, '--operation-id', 'busy-resume']),
        75, 'write under SQLite lock', qr/database is busy/);

    print {$in_w} "COMMIT;\n.quit\n";
    close $in_w;
    close $out_r;
    waitpid($locker, 0);

    my ($after_show) = expect_ok_jsonl(run_auth(['show', '--id', $id2]), 'read after lock release');
    is($after_show->{state}, 'paused', 'state intact after busy read');
    my ($after_resume) = expect_ok_jsonl(run_auth(['resume', '--id', $id2, '--expected', 2, '--operation-id', 'busy-resume']),
        'write after lock release');
    is($after_resume->{state}, 'active', 'write succeeds after lock release');
}

# 14. Unexpected internal errors are not masked as user errors.
{
    my $bad_state = "$dir/corrupt-state";
    make_path("$bad_state/servitor");
    write_file("$bad_state/servitor/runs.sqlite3", "not a sqlite database\n");
    my $res = run_auth(['list'], env => {XDG_STATE_HOME => $bad_state});
    ok($res->{code} != 0, 'corrupt DB exits nonzero');
    my %user_codes = map { $_ => 1 } (2, 44, 49, 73, 75);
    ok(!$user_codes{$res->{code}}, "corrupt DB exit ($res->{code}) not masked as user error");
    is($res->{out}, '', 'corrupt DB stdout empty');
    like($res->{err}, qr/\S/, 'corrupt DB stderr non-empty');
}

done_testing;
