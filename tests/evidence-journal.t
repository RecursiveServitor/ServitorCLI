#!/usr/bin/env perl
use strict;
use warnings;
use Digest::SHA qw(sha256_hex);
use Encode qw(encode_utf8);
use File::Find qw(find);
use File::Path qw(remove_tree);
use File::Temp qw(tempdir);
use FindBin;
use lib "$FindBin::Bin/../lib";
use JSON::PP ();
use POSIX qw(:sys_wait_h);
use Test::More;

my $tmp = tempdir('evidence-journal-XXXXXXXX', TMPDIR => 1, CLEANUP => 1);
local $ENV{HOME} = "$tmp/home";
local $ENV{XDG_STATE_HOME} = "$tmp/xdg_state";
delete @ENV{grep { /^SERVITOR_/ } keys %ENV};
mkdir $ENV{HOME}, 0700 or die "mkdir HOME: $!";
mkdir $ENV{XDG_STATE_HOME}, 0700 or die "mkdir XDG_STATE_HOME: $!";

require EvidenceJournal;

my $JSON = JSON::PP->new->utf8->canonical(1);

sub make_binding {
    my (%over) = @_;
    return {
        project => 'proj:alpha',
        delivery => 'deliv-1',
        spec => 'spec:rev:1',
        work => 'work:rev:1',
        policy => 'policy:v1',
        candidate => '8fa9e06c7b9c3567c32f248e8a61ad8e1cf818e5',
        action => 'action-1',
        attempt => 'attempt-1',
        producer => 'controller:check',
        %over,
    };
}

sub make_event {
    my ($bytes, %over) = @_;
    $bytes = "payload\n" unless defined $bytes;
    my $binding = delete $over{binding} // make_binding();
    return {
        version => 1,
        binding => $binding,
        sequence => 1,
        obligation => 'behavior',
        case_id => 'case-a',
        kind => 'check',
        outcome => 'fail',
        artifact => 'sha256:' . sha256_hex($bytes),
        %over,
    };
}

sub snapshot_tree {
    my ($root) = @_;
    return [] unless -e $root;
    my @items;
    find(sub {
        (my $rel = $File::Find::name) =~ s/\A\Q$root\E\/?//;
        return unless length $rel;
        my @st = lstat($File::Find::name);
        push @items, "$rel:" . ($st[2] & 07777) . ':' . (-f _ ? $st[7] : -d _ ? 'dir' : 'other');
    }, $root);
    return [sort @items];
}

sub attempt_key {
    my ($binding) = @_;
    return sha256_hex($JSON->encode([$binding->{project}, $binding->{attempt}]));
}

# 1. Unseen attempt does not mutate or create directory
{
    my $dir = "$tmp/j-unseen";
    my $binding = make_binding();
    is_deeply(EvidenceJournal::read_attempt($dir, $binding), [], 'unseen attempt on missing dir returns []');
    ok(!-e $dir, 'read_attempt does not create missing journal directory');
}

# 2. Basic record, null work, kinds/outcomes, 0-byte & 1 MiB payloads, deterministic replay, private perms
{
    my $dir = "$tmp/j-basic";
    my $b1 = make_binding(work => undef);
    my $p1 = '';
    my $p2 = 'x' x (1024 * 1024);
    my $p3 = encode_utf8("probe output \x{2713}\n");

    my $e1 = make_event($p1, binding => $b1, sequence => 1, kind => 'check', outcome => 'pass', case_id => 'c1');
    my $e2 = make_event($p2, binding => $b1, sequence => 2, kind => 'probe', outcome => 'fail', case_id => 'c2');
    my $e3 = make_event($p3, binding => $b1, sequence => 3, kind => 'claim', outcome => 'inconclusive', case_id => 'c3');

    my $r1 = EvidenceJournal::record($dir, $e1, $p1);
    is_deeply($r1, $e1, 'record returns normalized event with null work and 0-byte payload');
    $r1->{outcome} = 'mutated';
    $r1->{binding}{project} = 'mutated';

    is_deeply(EvidenceJournal::record($dir, $e2, $p2), $e2, 'record accepts exact 1 MiB payload');
    is_deeply(EvidenceJournal::record($dir, $e3, $p3), $e3, 'record accepts claim/inconclusive');

    my $got1 = EvidenceJournal::read_attempt($dir, $b1);
    my $got2 = EvidenceJournal::read_attempt($dir, $b1);
    is_deeply($got1, [$e1, $e2, $e3], 'read_attempt replays all events in sequence order');
    is_deeply($got2, $got1, 'deterministic replay across repeated reads');
    ok(!defined($got1->[0]{binding}{work}), 'null work preserved as undef');

    my $unseen = make_binding(attempt => 'attempt-never-seen');
    is_deeply(EvidenceJournal::read_attempt($dir, $unseen), [], 'unseen attempt in existing dir returns []');

    is_deeply(snapshot_tree($ENV{HOME}), [], 'HOME remains untouched');
    is_deeply(snapshot_tree($ENV{XDG_STATE_HOME}), [], 'XDG_STATE_HOME remains untouched');

    my $dir_mode = (stat($dir))[2] & 0777;
    is($dir_mode, 0700, 'journal root directory is private 0700');
    my $art_mode = (stat("$dir/artifacts"))[2] & 0777;
    is($art_mode, 0700, 'artifacts directory is private 0700');
}

# 3. Out-of-order arrival and gap rejection
{
    my $dir = "$tmp/j-order";
    my $b = make_binding();
    my $e1 = make_event("one", binding => $b, sequence => 1, case_id => 'c1');
    my $e2 = make_event("two", binding => $b, sequence => 2, case_id => 'c2');
    my $e3 = make_event("three", binding => $b, sequence => 3, case_id => 'c3');

    EvidenceJournal::record($dir, $e3, "three");
    ok(!eval { EvidenceJournal::read_attempt($dir, $b); 1 }, 'gap when only sequence 3 exists');
    like($@, qr/gap/i, 'gap error reported');

    EvidenceJournal::record($dir, $e1, "one");
    ok(!eval { EvidenceJournal::read_attempt($dir, $b); 1 }, 'gap when sequences 1 and 3 exist');

    EvidenceJournal::record($dir, $e2, "two");
    is_deeply(EvidenceJournal::read_attempt($dir, $b), [$e1, $e2, $e3],
        'out-of-order arrivals replay in strict sequence order once contiguous');
}

# 4. Idempotent duplicates and conflicting duplicates
{
    my $dir = "$tmp/j-dup";
    my $b = make_binding();
    my $e1 = make_event("same", binding => $b, sequence => 1);
    EvidenceJournal::record($dir, $e1, "same");

    my $before = snapshot_tree($dir);
    is_deeply(EvidenceJournal::record($dir, $e1, "same"), $e1, 'identical duplicate is idempotent');
    is_deeply(snapshot_tree($dir), $before, 'idempotent duplicate does not mutate store');

    for my $conflict (
        [make_event("same", binding => $b, sequence => 1, outcome => 'pass'), "same", 'outcome'],
        [make_event("same", binding => $b, sequence => 1, kind => 'probe'), "same", 'kind'],
        [make_event("same", binding => $b, sequence => 1, case_id => 'other'), "same", 'case_id'],
        [make_event("same", binding => $b, sequence => 1, obligation => 'other'), "same", 'obligation'],
        [make_event("different", binding => $b, sequence => 1), "different", 'artifact'],
        [make_event("same", binding => make_binding(candidate => 'a' x 40), sequence => 1), "same", 'binding'],
    ) {
        my ($ev, $bytes, $label) = @$conflict;
        ok(!eval { EvidenceJournal::record($dir, $ev, $bytes); 1 }, "reject conflicting duplicate ($label)");
        is_deeply(snapshot_tree($dir), $before, "conflicting duplicate ($label) does not mutate store");
    }
    is_deeply(EvidenceJournal::read_attempt($dir, $b), [$e1], 'original event intact after conflicts');
}

# 5. Binding changes within an attempt (both record and read_attempt)
{
    my $dir = "$tmp/j-binding";
    my $b = make_binding();
    my $e1 = make_event("first", binding => $b, sequence => 1);
    EvidenceJournal::record($dir, $e1, "first");
    my $before = snapshot_tree($dir);

    for my $field (qw(delivery spec work policy candidate action producer)) {
        my $alt_val = $field eq 'work' ? undef : "changed-$field";
        my $alt_binding = make_binding($field => $alt_val);
        my $e2 = make_event("second-$field", binding => $alt_binding, sequence => 2);
        ok(!eval { EvidenceJournal::record($dir, $e2, "second-$field"); 1 },
            "reject record with changed binding.$field");
        is_deeply(snapshot_tree($dir), $before, "rejected binding.$field change does not mutate store");
        ok(!eval { EvidenceJournal::read_attempt($dir, $alt_binding); 1 },
            "reject read_attempt with mismatched binding.$field");
    }
}

# 6. Isolated attempt identity (project + attempt, opaque strings)
{
    my $dir = "$tmp/j-iso";
    my $b_a = make_binding(project => '../a/b:c', attempt => 'd/../../e', candidate => '1' x 40);
    my $b_b = make_binding(project => '../a', attempt => 'b:c/d/../../e', candidate => '2' x 40);
    my $b_c = make_binding(project => "proj-\x{2713}", attempt => 'd/../../e', candidate => '3' x 40);

    my $ea = make_event("pa", binding => $b_a, sequence => 1);
    my $eb = make_event("pb", binding => $b_b, sequence => 1);
    my $ec = make_event("pc", binding => $b_c, sequence => 1);

    EvidenceJournal::record($dir, $ea, "pa");
    EvidenceJournal::record($dir, $eb, "pb");
    EvidenceJournal::record($dir, $ec, "pc");

    is_deeply(EvidenceJournal::read_attempt($dir, $b_a), [$ea], 'attempt A isolated');
    is_deeply(EvidenceJournal::read_attempt($dir, $b_b), [$eb], 'attempt B isolated (no delimiter collision)');
    is_deeply(EvidenceJournal::read_attempt($dir, $b_c), [$ec], 'attempt C isolated (different project, same attempt)');
}

# 7. No mutation on mismatched payload, oversized payload, or wide chars
{
    my $fresh_dir = "$tmp/j-nomut-fresh";
    my $e = make_event("expected");
    ok(!eval { EvidenceJournal::record($fresh_dir, $e, "actual"); 1 }, 'reject mismatched payload on fresh dir');
    ok(!-e $fresh_dir, 'fresh dir not created on mismatched payload');

    my $dir = "$tmp/j-nomut-existing";
    EvidenceJournal::record($dir, $e, "expected");
    my $before = snapshot_tree($dir);

    my $e2 = make_event("expected-2", sequence => 2);
    ok(!eval { EvidenceJournal::record($dir, $e2, "wrong-2"); 1 }, 'reject mismatched payload on existing dir');
    is_deeply(snapshot_tree($dir), $before, 'existing dir completely unchanged after mismatched payload');

    my $huge = 'z' x (1024 * 1024 + 1);
    my $e_huge = make_event($huge, sequence => 2);
    ok(!eval { EvidenceJournal::record($dir, $e_huge, $huge); 1 }, 'reject payload > 1 MiB');
    is_deeply(snapshot_tree($dir), $before, 'existing dir unchanged after oversized payload');

    my $wide = "\x{2603}";
    my $e_wide = make_event(encode_utf8($wide), sequence => 2);
    ok(!eval { EvidenceJournal::record($dir, $e_wide, $wide); 1 }, 'reject wide-character payload');
    is_deeply(snapshot_tree($dir), $before, 'existing dir unchanged after wide-character payload');
}

# 8. Strict input validation
{
    my $dir = "$tmp/j-valid";
    my $e = make_event("ok");
    for my $bad_dir (undef, '', "bad\0dir", []) {
        ok(!eval { EvidenceJournal::record($bad_dir, $e, "ok"); 1 }, 'record rejects invalid dir');
        ok(!eval { EvidenceJournal::read_attempt($bad_dir, make_binding()); 1 }, 'read_attempt rejects invalid dir');
    }

    my @bad_events = (
        undef,
        [],
        do { my $x = make_event("ok"); delete $x->{case_id}; $x },
        do { my $x = make_event("ok"); $x->{extra} = 'no'; $x },
        make_event("ok", version => 2),
        make_event("ok", version => 0),
        make_event("ok", version => '01'),
        make_event("ok", version => JSON::PP::true),
        make_event("ok", sequence => 0),
        make_event("ok", sequence => -1),
        make_event("ok", sequence => 1.5),
        make_event("ok", sequence => '01'),
        make_event("ok", sequence => "1\n"),
        make_event("ok", sequence => 9007199254740992),
        make_event("ok", obligation => ''),
        make_event("ok", obligation => "a\0b"),
        make_event("ok", case_id => undef),
        make_event("ok", kind => 'unknown'),
        make_event("ok", outcome => 'skip'),
        make_event("ok", artifact => 'sha256:' . ('A' x 64)),
        make_event("ok", artifact => 'sha256:' . ('a' x 63)),
        make_event("ok", artifact => 'md5:' . ('a' x 32)),
        make_event("ok", binding => do { my $b = make_binding(); delete $b->{work}; $b }),
        make_event("ok", binding => do { my $b = make_binding(); $b->{extra} = 'x'; $b }),
        make_event("ok", binding => make_binding(work => '')),
        make_event("ok", binding => make_binding(work => "a\0b")),
        make_event("ok", binding => make_binding(project => undef)),
        make_event("ok", binding => make_binding(attempt => '')),
        make_event("ok", binding => make_binding(producer => JSON::PP::false)),
    );
    for my $i (0 .. $#bad_events) {
        ok(!eval { EvidenceJournal::record($dir, $bad_events[$i], "ok"); 1 }, "reject invalid event #$i");
    }
    ok(!eval { EvidenceJournal::record($dir, $e, undef); 1 }, 'reject undef payload');
    ok(!eval { EvidenceJournal::record($dir, $e, []); 1 }, 'reject ref payload');
    ok(!-e $dir, 'no directory created after all invalid record inputs');
}

# 9. Corrupt / missing bytes, symlinks, and journal corruption
{
    my $dir = "$tmp/j-corrupt";
    my $b = make_binding();
    my $bytes = "immutable evidence\n";
    my $digest = sha256_hex($bytes);
    my $e = make_event($bytes, binding => $b, sequence => 1);
    EvidenceJournal::record($dir, $e, $bytes);

    my $art_path = "$dir/artifacts/$digest";
    my $ev_path = "$dir/attempts/" . attempt_key($b) . "/1.json";

    # Corrupt artifact bytes
    open my $out, '>:raw', $art_path or die $!;
    print {$out} "tampered evidence\n";
    close $out or die $!;
    ok(!eval { EvidenceJournal::read_attempt($dir, $b); 1 }, 'reject corrupt artifact bytes on read');
    ok(!eval { EvidenceJournal::record($dir, $e, $bytes); 1 }, 'reject corrupt artifact bytes on idempotent record');

    # Missing artifact bytes
    unlink $art_path or die $!;
    ok(!eval { EvidenceJournal::read_attempt($dir, $b); 1 }, 'reject missing artifact bytes on read');

    # Symlinked artifact pointing to matching bytes
    my $outside = "$tmp/outside-blob";
    open my $ext, '>:raw', $outside or die $!;
    print {$ext} $bytes;
    close $ext or die $!;
    symlink $outside, $art_path or die $!;
    ok(!eval { EvidenceJournal::read_attempt($dir, $b); 1 }, 'reject symlinked artifact even with matching bytes');

    # Restore real artifact
    unlink $art_path or die $!;
    open my $fix, '>:raw', $art_path or die $!;
    print {$fix} $bytes;
    close $fix or die $!;
    is_deeply(EvidenceJournal::read_attempt($dir, $b), [$e], 'restored artifact reads cleanly');

    # Unexpected file in attempt directory
    my $junk = "$dir/attempts/" . attempt_key($b) . "/stray.txt";
    open my $jf, '>:raw', $junk or die $!;
    print {$jf} "junk";
    close $jf or die $!;
    ok(!eval { EvidenceJournal::read_attempt($dir, $b); 1 }, 'reject unexpected file in attempt directory');
    unlink $junk or die $!;

    # Corrupt event JSON (truncated)
    open my $ef, '>:raw', $ev_path or die $!;
    print {$ef} '{"version":1';
    close $ef or die $!;
    ok(!eval { EvidenceJournal::read_attempt($dir, $b); 1 }, 'reject truncated/corrupt event JSON');
}

# 10. Crash consistency (orphan blob, empty attempt dir, stray tmp file)
{
    my $dir = "$tmp/j-crash";
    my $b = make_binding();
    my $bytes = "crash-safe\n";
    my $e = make_event($bytes, binding => $b, sequence => 1);
    my $digest = sha256_hex($bytes);

    # Simulate crash after artifact put + attempt dir creation, before event link
    mkdir $dir, 0700 or die $!;
    mkdir "$dir/$_", 0700 or die $! for qw(artifacts attempts locks tmp);
    mkdir "$dir/attempts/" . attempt_key($b), 0700 or die $!;
    open my $in, '<', \$bytes or die $!;
    ExecutorArtifact::put($in, "$dir/artifacts", $digest);
    close $in or die $!;
    open my $stray, '>:raw', "$dir/tmp/obs-crashed" or die $!;
    print {$stray} '{"partial":';
    close $stray or die $!;

    is_deeply(EvidenceJournal::read_attempt($dir, $b), [],
        'orphan artifact and empty attempt dir behave as unseen attempt');
    is_deeply(EvidenceJournal::record($dir, $e, $bytes), $e,
        'retry after crash succeeds cleanly');
    is_deeply(EvidenceJournal::read_attempt($dir, $b), [$e],
        'replay after crash recovery returns complete event');
}

# 11. Scratch cleanup independence
{
    my $dir = "$tmp/j-scratch";
    my $scratch = tempdir('provider-scratch-XXXXXXXX', TMPDIR => 1, CLEANUP => 1);
    my $scratch_file = "$scratch/probe.log";
    my $payload = "counterexample: stale receipt after write\n";
    open my $sf, '>:raw', $scratch_file or die $!;
    print {$sf} $payload;
    close $sf or die $!;

    open my $rf, '<:raw', $scratch_file or die $!;
    local $/;
    my $bytes = <$rf>;
    close $rf or die $!;

    my $b = make_binding(producer => 'verda:probe');
    my $e = make_event($bytes, binding => $b, sequence => 1, kind => 'probe', outcome => 'fail');
    EvidenceJournal::record($dir, $e, $bytes);

    remove_tree($scratch);
    ok(!-e $scratch, 'provider scratch directory removed');
    is_deeply(EvidenceJournal::read_attempt($dir, $b), [$e],
        'recorded evidence and bytes survive scratch deletion');
}

# 12. Safe concurrent capture
# A fork inherits the parent's random sequence. Force the next writer to
# reuse both staging names before the previous process runs its END blocks.
{
    my $dir = "$tmp/j-reuse";
    my $pid = fork();
    die "fork: $!" unless defined $pid;
    if (!$pid) {
        my $binding = make_binding(attempt => 'reuse');
        my $bytes = "first publication\n";
        my $event = make_event($bytes, binding=>$binding, sequence=>1);
        srand(143);
        EvidenceJournal::record($dir, $event, $bytes);
        srand(143);
        my ($blob,$blob_path) = File::Temp::tempfile(DIR=>"$dir/artifacts",UNLINK=>0);
        my ($obs,$obs_path) = File::Temp::tempfile('obs-XXXXXXXX',DIR=>"$dir/tmp",UNLINK=>0);
        close $blob or die $!;
        close $obs or die $!;
        open my $names, '>', "$dir/names" or die $!;
        print {$names} "$blob_path\n$obs_path\n";
        close $names or die $!;
        exit 0;
    }
    waitpid($pid,0);
    is($?,0,'publication and staging name reuse succeeded');
    open my $names, '<', "$dir/names" or die $!;
    chomp(my @paths = <$names>);
    is(scalar @paths,2,'two reused names');
    ok(-f $paths[0], 'late cleanup leaves a new artifact at the reused name');
    ok(-f $paths[1], 'late cleanup leaves a new event at the reused name');
}
{
    my $dir = "$tmp/j-concurrent";

    # 12a. Concurrent identical duplicates
    my $b_dup = make_binding(attempt => 'conc-dup');
    my $p_dup = "concurrent identical\n";
    my $e_dup = make_event($p_dup, binding => $b_dup, sequence => 1);
    my @pids;
    for (1 .. 6) {
        my $pid = fork();
        die "fork: $!" unless defined $pid;
        if ($pid == 0) {
            my $ok = eval { EvidenceJournal::record($dir, $e_dup, $p_dup); 1 };
            exit($ok ? 0 : 1);
        }
        push @pids, $pid;
    }
    my $dup_ok = 0;
    for my $pid (@pids) {
        waitpid($pid, 0);
        $dup_ok++ if $? == 0;
    }
    is($dup_ok, 6, 'all concurrent identical duplicates succeed');
    is_deeply(EvidenceJournal::read_attempt($dir, $b_dup), [$e_dup], 'concurrent duplicates leave single valid event');

    # 12b. Concurrent distinct sequences arriving out-of-order
    my $b_seq = make_binding(attempt => 'conc-seq');
    my @expected;
    @pids = ();
    for my $seq (reverse 1 .. 10) {
        my $payload = "seq-$seq-payload\n";
        my $ev = make_event($payload, binding => $b_seq, sequence => $seq, case_id => "case-$seq");
        $expected[$seq - 1] = $ev;
        my $pid = fork();
        die "fork: $!" unless defined $pid;
        if ($pid == 0) {
            my $ok = eval { EvidenceJournal::record($dir, $ev, $payload); 1 };
            exit($ok ? 0 : 1);
        }
        push @pids, $pid;
    }
    my $seq_ok = 0;
    for my $pid (@pids) {
        waitpid($pid, 0);
        $seq_ok++ if $? == 0;
    }
    is($seq_ok, 10, 'all 10 concurrent distinct sequences succeed');
    is_deeply(EvidenceJournal::read_attempt($dir, $b_seq), \@expected,
        'concurrent out-of-order sequences replay deterministically in order');

    # 12c. Concurrent conflicting duplicates (only one winner)
    my $b_conf = make_binding(attempt => 'conc-conflict');
    @pids = ();
    for my $i (1 .. 6) {
        my $payload = "conflict-$i\n";
        my $ev = make_event($payload, binding => $b_conf, sequence => 1, case_id => "case-$i");
        my $pid = fork();
        die "fork: $!" unless defined $pid;
        if ($pid == 0) {
            my $ok = eval { EvidenceJournal::record($dir, $ev, $payload); 1 };
            exit($ok ? 0 : 1);
        }
        push @pids, $pid;
    }
    my $winners = 0;
    for my $pid (@pids) {
        waitpid($pid, 0);
        $winners++ if $? == 0;
    }
    is($winners, 1, 'exactly one writer wins concurrent conflicting duplicate race');
    my $stored = EvidenceJournal::read_attempt($dir, $b_conf);
    is(scalar(@$stored), 1, 'conflicting race leaves exactly one valid verified event');
}

# 13. Strict JSON-compatible type contract before coercion
{
    my $dir = "$tmp/j-types";
    my $ok_bytes = "typed\n";

    my @type_bad_events = (
        ['case_id numeric', make_event($ok_bytes, case_id => 10)],
        ['case_id zero', make_event($ok_bytes, case_id => 0)],
        ['obligation numeric', make_event($ok_bytes, obligation => 1)],
        ['kind numeric', make_event($ok_bytes, kind => 1)],
        ['outcome numeric', make_event($ok_bytes, outcome => 1)],
        ['artifact numeric', make_event($ok_bytes, artifact => 1)],
        ['version string', make_event($ok_bytes, version => '1')],
        ['sequence string', make_event($ok_bytes, sequence => '1')],
        ['sequence max safe string', make_event($ok_bytes, sequence => '9007199254740991')],
        ['binding.project numeric', make_event($ok_bytes, binding => make_binding(project => 10))],
        ['binding.delivery numeric', make_event($ok_bytes, binding => make_binding(delivery => 1))],
        ['binding.spec numeric', make_event($ok_bytes, binding => make_binding(spec => 2))],
        ['binding.work numeric', make_event($ok_bytes, binding => make_binding(work => 3))],
        ['binding.work zero', make_event($ok_bytes, binding => make_binding(work => 0))],
        ['binding.work boolean', make_event($ok_bytes, binding => make_binding(work => JSON::PP::false))],
        ['binding.policy numeric', make_event($ok_bytes, binding => make_binding(policy => 4))],
        ['binding.candidate numeric', make_event($ok_bytes, binding => make_binding(candidate => 5))],
        ['binding.action numeric', make_event($ok_bytes, binding => make_binding(action => 6))],
        ['binding.attempt numeric', make_event($ok_bytes, binding => make_binding(attempt => 7))],
        ['binding.producer numeric', make_event($ok_bytes, binding => make_binding(producer => 8))],
        ['dir numeric', undef],
    );

    for my $case (@type_bad_events) {
        my ($label, $ev) = @$case;
        if ($label eq 'dir numeric') {
            ok(!eval { EvidenceJournal::record(12345, make_event($ok_bytes), $ok_bytes); 1 },
                "record rejects $label");
            ok(!eval { EvidenceJournal::read_attempt(12345, make_binding()); 1 },
                "read_attempt rejects $label");
            next;
        }
        ok(!eval { EvidenceJournal::record($dir, $ev, $ok_bytes); 1 }, "record rejects $label");
    }

    for my $field (qw(project delivery spec work policy candidate action attempt producer)) {
        ok(!eval { EvidenceJournal::read_attempt($dir, make_binding($field => 10)); 1 },
            "read_attempt rejects numeric binding.$field");
    }

    # Also verify decoded JSON with wrong scalar types is rejected
    my $base_json = $JSON->encode(make_event($ok_bytes));
    (my $num_case_json = $base_json) =~ s/"case_id":"case-a"/"case_id":10/;
    (my $str_ver_json = $base_json) =~ s/"version":1/"version":"1"/;
    (my $str_seq_json = $base_json) =~ s/"sequence":1/"sequence":"1"/;
    (my $num_proj_json = $base_json) =~ s/"project":"proj:alpha"/"project":10/;
    for my $pair (
        ['decoded numeric case_id', $num_case_json],
        ['decoded string version', $str_ver_json],
        ['decoded string sequence', $str_seq_json],
        ['decoded numeric project', $num_proj_json],
    ) {
        my ($label, $raw_json) = @$pair;
        my $decoded = $JSON->decode($raw_json);
        ok(!eval { EvidenceJournal::record($dir, $decoded, $ok_bytes); 1 }, "record rejects $label");
    }
    ok(!-e $dir, 'no directory created after strict type rejections');

    # Numeric-looking strings are preserved as valid opaque string IDs
    my $num_str_binding = make_binding(
        project => '0',
        delivery => '10',
        spec => '01',
        work => '0',
        policy => '2',
        candidate => '0000',
        action => '99',
        attempt => '007',
        producer => '1',
    );
    my $num_str_event = make_event(
        $ok_bytes,
        binding => $num_str_binding,
        sequence => 1,
        obligation => '42',
        case_id => '10',
    );
    my $expected_json = $JSON->encode($num_str_event);
    my $recorded = EvidenceJournal::record($dir, $num_str_event, $ok_bytes);
    is($JSON->encode($recorded), $expected_json,
        'record preserves numeric-looking string IDs as JSON strings and integers as JSON integers');

    my $replayed = EvidenceJournal::read_attempt($dir, $num_str_binding);
    is(scalar(@$replayed), 1, 'read_attempt replays numeric-looking string event');
    is($JSON->encode($replayed->[0]), $expected_json,
        'read_attempt preserves JSON string types for numeric-looking IDs');
    is($JSON->encode(EvidenceJournal::record($dir, $replayed->[0], $ok_bytes)), $expected_json,
        'idempotent re-record accepts replayed event with preserved JSON types');

    ok(!eval { EvidenceJournal::read_attempt($dir, make_binding(%$num_str_binding, project => 0)); 1 },
        'read_attempt rejects numeric project 0 even when string "0" exists');
    ok(!eval { EvidenceJournal::read_attempt($dir, make_binding(%$num_str_binding, attempt => 7)); 1 },
        'read_attempt rejects numeric attempt 7 even when string "007" exists');

    # On-disk event with wrong JSON scalar type is rejected on replay
    my $ev_path = "$dir/attempts/" . attempt_key($num_str_binding) . "/1.json";
    (my $bad_disk = $expected_json) =~ s/"case_id":"10"/"case_id":10/;
    open my $ef, '>:raw', $ev_path or die $!;
    print {$ef} $bad_disk;
    close $ef or die $!;
    ok(!eval { EvidenceJournal::read_attempt($dir, $num_str_binding); 1 },
        'read_attempt rejects on-disk event with numeric case_id');
}

# 14. Canonical encoded event bytes bounded by 1 MiB reader limit before mutation
{
    my $max_bytes = 1024 * 1024;
    my $payload = "small\n";
    my $fresh_dir = "$tmp/j-evsize-fresh";

    # 1 MiB ASCII case_id makes canonical event JSON > 1 MiB
    my $ev_1m_ascii = make_event($payload, case_id => ('a' x $max_bytes));
    ok(!eval { EvidenceJournal::record($fresh_dir, $ev_1m_ascii, $payload); 1 },
        'record rejects 1 MiB ASCII case_id whose canonical JSON exceeds 1 MiB');
    ok(!-e $fresh_dir, 'fresh dir not created on oversized canonical event');

    # Exact 1 MiB canonical JSON boundary succeeds and replays; +1 byte fails without mutation
    my $dir = "$tmp/j-evsize";
    my $b = make_binding();
    my $base_ev = make_event($payload, binding => $b, sequence => 1, case_id => 'x');
    my $overhead = length($JSON->encode($base_ev)) - 1;
    my $exact_case_id = 'a' x ($max_bytes - $overhead);
    my $ev_exact = make_event($payload, binding => $b, sequence => 1, case_id => $exact_case_id);
    is(length($JSON->encode($ev_exact)), $max_bytes, 'boundary event canonical JSON is exactly 1 MiB');

    is_deeply(EvidenceJournal::record($dir, $ev_exact, $payload), $ev_exact,
        'record accepts event with exact 1 MiB canonical JSON');
    is_deeply(EvidenceJournal::read_attempt($dir, $b), [$ev_exact],
        'read_attempt replays exact 1 MiB canonical JSON event');

    my $before = snapshot_tree($dir);

    my $ev_over_ascii = make_event($payload, binding => $b, sequence => 2, case_id => $exact_case_id . 'b');
    is(length($JSON->encode($ev_over_ascii)), $max_bytes + 1, 'over-limit ASCII event is 1 MiB + 1 byte');
    ok(!eval { EvidenceJournal::record($dir, $ev_over_ascii, $payload); 1 },
        'record rejects canonical JSON of 1 MiB + 1 byte');
    is_deeply(snapshot_tree($dir), $before, 'store unchanged after over-limit ASCII event');

    # Multibyte UTF-8 characters (3 bytes each in UTF-8, < 1 MiB chars but > 1 MiB bytes)
    my $ev_over_utf8 = make_event($payload, binding => $b, sequence => 2, case_id => ("\x{2713}" x 350_000));
    cmp_ok(length($ev_over_utf8->{case_id}), '<', $max_bytes, 'multibyte case_id char count < 1 MiB');
    cmp_ok(length($JSON->encode($ev_over_utf8)), '>', $max_bytes, 'multibyte canonical JSON bytes > 1 MiB');
    ok(!eval { EvidenceJournal::record($dir, $ev_over_utf8, $payload); 1 },
        'record rejects multibyte event whose canonical UTF-8 JSON exceeds 1 MiB');
    is_deeply(snapshot_tree($dir), $before, 'store unchanged after over-limit multibyte event');

    # Escaped characters (\x01 -> \u0001 = 6 bytes, " -> \" = 2 bytes)
    my $ev_over_ctrl = make_event($payload, binding => $b, sequence => 2, case_id => ("\x01" x 180_000));
    cmp_ok(length($ev_over_ctrl->{case_id}), '<', $max_bytes, 'control-char case_id length < 1 MiB');
    cmp_ok(length($JSON->encode($ev_over_ctrl)), '>', $max_bytes, 'escaped control-char canonical JSON > 1 MiB');
    ok(!eval { EvidenceJournal::record($dir, $ev_over_ctrl, $payload); 1 },
        'record rejects escaped control-char event whose canonical JSON exceeds 1 MiB');
    is_deeply(snapshot_tree($dir), $before, 'store unchanged after over-limit escaped control-char event');

    my $ev_over_quote = make_event($payload, binding => $b, sequence => 2, case_id => ('"' x 550_000));
    cmp_ok(length($ev_over_quote->{case_id}), '<', $max_bytes, 'quote case_id length < 1 MiB');
    cmp_ok(length($JSON->encode($ev_over_quote)), '>', $max_bytes, 'escaped quote canonical JSON > 1 MiB');
    ok(!eval { EvidenceJournal::record($dir, $ev_over_quote, $payload); 1 },
        'record rejects escaped quote event whose canonical JSON exceeds 1 MiB');
    is_deeply(snapshot_tree($dir), $before, 'store unchanged after over-limit escaped quote event');
}

# 15. No success on vanished attempts directory in record
{
    my $dir = "$tmp/j-vanished-attempts";
    my $b = make_binding();
    my $payload = "vanished\n";
    my $ev = make_event($payload, binding => $b, sequence => 1);

    my $orig_ensure_root = \&EvidenceJournal::_ensure_root;
    {
        no warnings 'redefine';
        local *EvidenceJournal::_ensure_root = sub {
            my ($root) = @_;
            $orig_ensure_root->($root);
            rmdir "$root/attempts" or die "rmdir attempts: $!";
        };
        my $ret = eval { EvidenceJournal::record($dir, $ev, $payload) };
        my $err = $@;
        ok(!defined($ret) && $err, 'record dies when attempts directory vanishes');
        like($err, qr/Stat attempts directory/i, 'vanished attempts directory reports stat error');
    }
    is_deeply(EvidenceJournal::read_attempt($dir, $b), [],
        'failed record on vanished attempts directory leaves no recorded events');
}

done_testing;
