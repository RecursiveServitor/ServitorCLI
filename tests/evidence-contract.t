#!/usr/bin/env perl
use strict;
use warnings;
use Digest::SHA qw(sha256_hex);
use File::Path qw(make_path remove_tree);
use File::Temp qw(tempdir);
use FindBin;
use IPC::Open3;
use JSON::PP qw(decode_json encode_json);
use Test::More;

my $lib = "$FindBin::Bin/../lib";
unshift @INC, $lib;

my @modes = @ARGV ? @ARGV : qw(baseline contract);
my %allowed = map { $_ => 1 } qw(baseline contract);
for my $mode (@modes) {
    die "Unknown test mode '$mode' (expected baseline or contract)\n"
        unless $allowed{$mode};
}

my $tmp = tempdir('evidence-contract-XXXXXXXX', TMPDIR => 1, CLEANUP => 1);
END { chdir '/' }

my $home  = "$tmp/home";
my $state = "$tmp/state";
my $work  = "$tmp/work";
make_path($home, $state, $work, { mode => 0700 });

local $ENV{HOME}           = $home;
local $ENV{XDG_STATE_HOME} = $state;
local $ENV{TMPDIR}         = $tmp;
delete @ENV{grep { /^SERVITOR_/ } keys %ENV};
chdir $work or die "chdir $work: $!\n";

sub run_baseline {
    require ExecutorArtifact;
    require DeliveryEvidence;
    require ProjectDeliveries;

    my $artifact_bytes = "delivered artifact body v1\n";
    open my $in, '<:raw', \$artifact_bytes or die "open scalar: $!\n";
    my $stored = ExecutorArtifact::put($in);
    close $in or die "close scalar: $!\n";
    my $candidate = $stored->{ref};
    like($candidate, qr/\Asha256:[a-f0-9]{64}\z/, 'stored artifact candidate has sha256 ref');

    my $spec = 'telos:spec:evidence-baseline:1';
    my $stage = {
        visit          => 'inspect',
        delivery_check => {
            kind        => 'artifact',
            obligations => ['behavior'],
            followups   => 2,
        },
        outcomes => {
            verified   => 'close',
            incomplete => 'repeat',
            repair     => 'return',
            unresolved => 'end',
        },
        initial_refs => {
            spec        => $spec,
            approval    => 'approved-baseline',
            publication => 'pub-baseline',
            publisher   => 'author-baseline',
        },
    };

    my $submit1 = {
        source       => 'compose',
        operation_id => 'submit-1',
        refs         => { candidate => $candidate },
    };

    my $fail_report = {
        version      => 1,
        spec         => $spec,
        candidate    => $candidate,
        observations => [
            {
                obligations => ['behavior'],
                outcome     => 'fail',
                detail      => 'case A failed: stale receipt accepted after write',
            },
        ],
    };

    my $first = DeliveryEvidence::assess({
        %$stage,
        history => [$submit1],
        result  => {
            outcome => 'verified',
            refs    => { verification => encode_json($fail_report) },
        },
    });
    is($first->{result}{outcome}, 'repair', 'case A failure on obligation behavior routes to repair');
    is($first->{edge}, 'return', 'repair transition selected for case A failure');
    is($first->{delivery_receipt}{status}, 'repair', 'first delivery receipt records repair');
    is($first->{delivery_receipt}{observations}[0]{outcome}, 'fail', 'first receipt preserves case A failure');

    my $repair_edge = {
        source       => 'inspect',
        name         => $first->{edge},
        operation_id => 'check-1',
        refs         => $first->{result}{refs},
    };
    my $submit2 = {
        source       => 'compose',
        operation_id => 'submit-2',
        refs         => { candidate => $candidate },
    };

    my $pass_report = {
        version      => 1,
        spec         => $spec,
        candidate    => $candidate,
        observations => [
            {
                obligations => ['behavior'],
                outcome     => 'pass',
                detail      => 'case B passed: unrelated check on identical artifact',
            },
        ],
    };

    my $second = DeliveryEvidence::assess({
        %$stage,
        history => [$submit1, $repair_edge, $submit2],
        result  => {
            outcome => 'verified',
            refs    => { verification => encode_json($pass_report) },
        },
    });
    is($second->{result}{outcome}, 'verified', 'baseline false positive: case B pass on identical artifact returns verified');
    is($second->{edge}, 'close', 'baseline false positive: close transition selected');
    is($second->{delivery_receipt}{status}, 'verified', 'second delivery receipt records verified');
    is($second->{delivery_receipt}{candidate}, $candidate, 'second receipt verifies the unchanged candidate');

    my $checks = [
        { %{$first->{delivery_receipt}},  visit => 'inspect', action => 'check-1', sequence => 2 },
        { %{$second->{delivery_receipt}}, visit => 'inspect', action => 'check-2', sequence => 4 },
    ];
    my $child = {
        id       => 'wf-baseline-1',
        terminal => 1,
        outcome  => 'succeeded',
        state    => 'done',
        sequence => 4,
    };
    my $target = {
        selection  => 'deliver-artifact',
        definition => 'artifact-delivery',
    };

    my $member = ProjectDeliveries::member($child, $target, $checks, undef);
    is($member->{status}, 'verified', 'baseline false positive: ProjectDeliveries::member returns verified despite unresolved case A failure');
    is_deeply(
        $member->{deliverable},
        { kind => 'artifact', ref => $candidate },
        'member exposes unchanged artifact as verified deliverable',
    );
    is(scalar(@{$member->{checks}}), 2, 'member retains both check receipts');
    is($member->{checks}[0]{status}, 'repair', 'earlier repair receipt remains in check history');
}

sub make_binding {
    my (%override) = @_;
    return {
        project   => 'git:/fixture/servitor-evidence',
        delivery  => 'delivery-lineage-1',
        spec      => 'telos:spec:evidence-contract:1',
        work      => undef,
        policy    => 'evidence-v1',
        candidate => '8fa9e06c7b9c3567c32f248e8a61ad8e1cf818e5',
        action    => 'verify-1',
        attempt   => 'attempt-1',
        producer  => 'verda-probe',
        %override,
    };
}

sub make_event {
    my ($binding, $bytes, %override) = @_;
    return {
        version    => 1,
        binding    => $binding,
        sequence   => 1,
        obligation => 'behavior',
        case_id    => 'probe/stale-receipt-after-write',
        kind       => 'probe',
        outcome    => 'fail',
        artifact   => 'sha256:' . sha256_hex($bytes),
        %override,
    };
}

sub run_fresh_reader {
    my ($journal_dir, $binding) = @_;
    my $script = <<'PERL';
use strict;
use warnings;
use JSON::PP qw(decode_json encode_json);
require EvidenceJournal;
require EvidenceFindings;
my ($dir, $binding_json) = @ARGV;
my $binding = decode_json($binding_json);
my $events = EvidenceJournal::read_attempt($dir, $binding);
my $projection = EvidenceFindings::project($binding, $events, []);
print encode_json({ events => $events, projection => $projection });
PERL

    my $stderr = File::Temp->new(DIR => $tmp);
    my $pid = open3(
        my $in, my $out, '>&' . fileno($stderr),
        $^X, "-I$lib", '-e', $script, $journal_dir, encode_json($binding),
    );
    close $in or die "close child stdin: $!\n";
    binmode $out, ':raw';
    local $/;
    my $stdout = <$out> // '';
    close $out or die "close child stdout: $!\n";
    waitpid($pid, 0) == $pid or die "waitpid: $!\n";
    my $status = $?;
    seek($stderr, 0, 0) or die "seek stderr: $!\n";
    my $err = <$stderr> // '';
    return ($status, $stdout, $err);
}

sub run_contract {
    my $has_journal  = require_ok('EvidenceJournal');
    my $has_findings = require_ok('EvidenceFindings');
    return unless $has_journal && $has_findings;

    my $journal_dir = "$tmp/evidence-journal";
    my $scratch_dir = "$tmp/provider-scratch";
    make_path($journal_dir, $scratch_dir, { mode => 0700 });

    my $bad_candidate   = '8fa9e06c7b9c3567c32f248e8a61ad8e1cf818e5';
    my $fixed_candidate = '3a7f2b91c4e60d8a5b1234567890abcdef123456';

    # 1. Capture failed probe before a missing/rejected final response,
    #    then delete provider scratch and verify recovery in a fresh process.
    my $probe_path = "$scratch_dir/probe-8240c4ff.log";
    my $probe_bytes = "probe: write succeeded between read and stale receipt\nexit=1\n";
    open my $pfh, '>:raw', $probe_path or die "write scratch probe: $!\n";
    print {$pfh} $probe_bytes or die "print scratch probe: $!\n";
    close $pfh or die "close scratch probe: $!\n";

    my $b1 = make_binding(
        candidate => $bad_candidate,
        action    => 'verify-1',
        attempt   => 'attempt-1',
        producer  => 'verda-probe',
    );
    my $ev1 = make_event($b1, $probe_bytes,
        sequence   => 1,
        obligation => 'behavior',
        case_id    => 'probe/stale-receipt-after-write',
        kind       => 'probe',
        outcome    => 'fail',
    );

    my $recorded1 = EvidenceJournal::record($journal_dir, $ev1, $probe_bytes);
    is_deeply($recorded1, $ev1, 'record returns the captured failed probe observation');

    my $recorded1_dup = EvidenceJournal::record($journal_dir, $ev1, $probe_bytes);
    is_deeply($recorded1_dup, $ev1, 'identical duplicate record is idempotent');

    # Simulate missing/rejected final response (no verification receipt recorded)
    # and delete the provider scratch directory.
    remove_tree($scratch_dir);
    ok(!-e $scratch_dir, 'provider scratch directory removed after capture');

    my ($child_status, $child_out, $child_err) = run_fresh_reader($journal_dir, $b1);
    is($child_status, 0, 'fresh process reads journal and projects findings cleanly');
    is($child_err, '', 'fresh process emits no stderr');
    my $fresh = decode_json($child_out);
    is_deeply($fresh->{events}, [$ev1], 'fresh process recovers captured failed probe after scratch removal');
    is_deeply($fresh->{projection}{open}, [$ev1], 'fresh process reports failed probe as open finding');
    is_deeply($fresh->{projection}{resolved}, [], 'fresh process reports no resolved findings');

    my $unseen = make_binding(attempt => 'attempt-never-seen');
    is_deeply(EvidenceJournal::read_attempt($journal_dir, $unseen), [], 'unseen attempt returns empty arrayref');

    # 2. Unrelated pass on unchanged candidate (with out-of-order arrival)
    #    must leave the captured finding open.
    my $b2 = make_binding(
        candidate => $bad_candidate,
        action    => 'verify-2',
        attempt   => 'attempt-2',
        producer  => 'verda-probe',
    );
    my $unrelated_bytes = "probe: unrelated happy path passed\nexit=0\n";
    my $suite_bytes     = "check: public suite passed\nexit=0\n";
    my $ev2_seq1 = make_event($b2, $unrelated_bytes,
        sequence   => 1,
        obligation => 'behavior',
        case_id    => 'probe/unrelated-happy-path',
        kind       => 'probe',
        outcome    => 'pass',
    );
    my $ev2_seq2 = make_event($b2, $suite_bytes,
        sequence   => 2,
        obligation => 'behavior',
        case_id    => 'check/public-suite',
        kind       => 'check',
        outcome    => 'pass',
    );

    # Out-of-order arrival within attempt-2: record seq 2 before seq 1.
    EvidenceJournal::record($journal_dir, $ev2_seq2, $suite_bytes);
    EvidenceJournal::record($journal_dir, $ev2_seq1, $unrelated_bytes);
    my $a1_events = EvidenceJournal::read_attempt($journal_dir, $b1);
    my $a2_events = EvidenceJournal::read_attempt($journal_dir, $b2);
    is_deeply($a2_events, [$ev2_seq1, $ev2_seq2], 'read_attempt returns out-of-order events in sequence order');

    my @history = (@$a1_events, @$a2_events);
    my $proj_unrelated = EvidenceFindings::project($b2, \@history, []);
    is_deeply($proj_unrelated->{open}, [$ev1], 'unrelated passes on unchanged candidate leave finding open');
    is_deeply($proj_unrelated->{resolved}, [], 'unrelated passes resolve nothing');

    my $wrong_case_res = {
        failure   => ['attempt-1', 1],
        passing   => ['attempt-2', 1],
        kind      => 'rerun',
        authority => 'operator:verifier-review',
        reason    => 'Attempted resolution with different case_id',
    };
    my $wrong_kind_res = {
        failure   => ['attempt-1', 1],
        passing   => ['attempt-2', 2],
        kind      => 'rerun',
        authority => 'operator:verifier-review',
        reason    => 'Attempted resolution with different kind',
    };
    my $proj_bad_res = EvidenceFindings::project($b2, \@history, [$wrong_case_res, $wrong_kind_res]);
    is_deeply($proj_bad_res->{open}, [$ev1], 'unsupported rerun resolutions are ignored without granting credit');
    is_deeply($proj_bad_res->{resolved}, [], 'unsupported rerun resolutions leave resolved empty');

    # 3. Matching pass on replacement candidate closes nothing by itself,
    #    then closes the finding with an explicit matching rerun resolution.
    my $b3 = make_binding(
        candidate => $fixed_candidate,
        action    => 'verify-3',
        attempt   => 'attempt-3',
        producer  => 'verda-probe',
    );
    my $fixed_bytes = "probe: stale receipt rejected after write on repaired source\nexit=0\n";
    my $ev3 = make_event($b3, $fixed_bytes,
        sequence   => 1,
        obligation => 'behavior',
        case_id    => 'probe/stale-receipt-after-write',
        kind       => 'probe',
        outcome    => 'pass',
    );
    EvidenceJournal::record($journal_dir, $ev3, $fixed_bytes);
    my $a3_events = EvidenceJournal::read_attempt($journal_dir, $b3);
    push @history, @$a3_events;

    my $proj_no_res = EvidenceFindings::project($b3, \@history, []);
    is_deeply($proj_no_res->{open}, [$ev1], 'matching pass on replacement candidate closes nothing without explicit resolution');
    is_deeply($proj_no_res->{resolved}, [], 'resolved remains empty without explicit resolution');

    my $rerun_res = {
        failure   => ['attempt-1', 1],
        passing   => ['attempt-3', 1],
        kind      => 'rerun',
        authority => 'operator:verifier-review',
        reason    => 'Verified failing probe passes on repaired replacement candidate.',
    };
    my $proj_resolved = EvidenceFindings::project($b3, \@history, [$rerun_res]);
    is_deeply($proj_resolved->{open}, [], 'explicit matching rerun resolution on replacement clears open findings');
    is_deeply($proj_resolved->{resolved}, [$ev1], 'explicit matching rerun resolution moves finding to resolved');

    my $proj_wrong_candidate = EvidenceFindings::project($b2, \@history, [$rerun_res]);
    is_deeply($proj_wrong_candidate->{open}, [$ev1], 'rerun on replacement candidate does not close finding for unchanged candidate');
    is_deeply($proj_wrong_candidate->{resolved}, [], 'unchanged candidate remains unresolved');

    # A claim can never be used as an executable rerun.
    my $b4 = make_binding(
        candidate => $bad_candidate,
        action    => 'verify-4',
        attempt   => 'attempt-4',
        producer  => 'provider-claim',
    );
    my $claim_fail_bytes = "claim: invariant violated\n";
    my $ev4 = make_event($b4, $claim_fail_bytes,
        sequence   => 1,
        obligation => 'behavior',
        case_id    => 'claim/invariant-check',
        kind       => 'claim',
        outcome    => 'fail',
    );
    my $b5 = make_binding(
        candidate => $fixed_candidate,
        action    => 'verify-5',
        attempt   => 'attempt-5',
        producer  => 'provider-claim',
    );
    my $claim_pass_bytes = "claim: invariant satisfied\n";
    my $ev5 = make_event($b5, $claim_pass_bytes,
        sequence   => 1,
        obligation => 'behavior',
        case_id    => 'claim/invariant-check',
        kind       => 'claim',
        outcome    => 'pass',
    );
    EvidenceJournal::record($journal_dir, $ev4, $claim_fail_bytes);
    EvidenceJournal::record($journal_dir, $ev5, $claim_pass_bytes);
    my $claim_events = [
        @{EvidenceJournal::read_attempt($journal_dir, $b4)},
        @{EvidenceJournal::read_attempt($journal_dir, $b5)},
    ];
    my $claim_rerun = {
        failure   => ['attempt-4', 1],
        passing   => ['attempt-5', 1],
        kind      => 'rerun',
        authority => 'operator:verifier-review',
        reason    => 'Attempted executable rerun using claim',
    };
    my $proj_claim = EvidenceFindings::project($b5, $claim_events, [$claim_rerun]);
    is_deeply($proj_claim->{open}, [$ev4], 'claim cannot be used as an executable rerun');
    is_deeply($proj_claim->{resolved}, [], 'claim rerun grants no credit');

    # 4. Authorized invalid-probe dismissal resolves finding without code change.
    my $b6 = make_binding(
        candidate => $bad_candidate,
        action    => 'verify-6',
        attempt   => 'attempt-6',
        producer  => 'verda-probe',
    );
    my $faulty_probe_bytes = "probe: asserted non-existent header format\nexit=1\n";
    my $ev6 = make_event($b6, $faulty_probe_bytes,
        sequence   => 1,
        obligation => 'behavior',
        case_id    => 'probe/faulty-expectation',
        kind       => 'probe',
        outcome    => 'fail',
    );
    EvidenceJournal::record($journal_dir, $ev6, $faulty_probe_bytes);
    my $a6_events = EvidenceJournal::read_attempt($journal_dir, $b6);

    my $proj_before_dismiss = EvidenceFindings::project($b6, $a6_events, []);
    is_deeply($proj_before_dismiss->{open}, [$ev6], 'faulty probe starts open before dismissal');

    my $dismiss_res = {
        failure   => ['attempt-6', 1],
        kind      => 'dismiss',
        authority => 'operator:triage-lead',
        reason    => 'Generated probe expectation contradicts approved spec; no code defect.',
    };
    my $proj_dismissed = EvidenceFindings::project($b6, $a6_events, [$dismiss_res]);
    is_deeply($proj_dismissed->{open}, [], 'authorized invalid-probe dismissal clears open finding without code change');
    is_deeply($proj_dismissed->{resolved}, [$ev6], 'dismissed invalid probe appears in resolved');

    # 5. Scope isolation, deduplication, and error-rejection contracts.
    my $other_scope_b = make_binding(
        work      => 'telos:work:other:1',
        candidate => $bad_candidate,
        action    => 'verify-other',
        attempt   => 'attempt-other-scope',
    );
    my $other_bytes = "probe: failure in other work scope\n";
    my $ev_other = make_event($other_scope_b, $other_bytes,
        sequence => 1,
        case_id  => 'probe/other-scope',
        outcome  => 'fail',
    );
    my $proj_scoped = EvidenceFindings::project($b1, [$ev1, $ev1, $ev_other], []);
    is_deeply($proj_scoped->{open}, [$ev1], 'project ignores other scopes and deduplicates identical events');

    my $conflicting_ev1 = make_event($b1, "different payload\n",
        sequence => 1,
        case_id  => 'probe/conflicting-id',
        outcome  => 'fail',
    );
    ok(!eval { EvidenceFindings::project($b1, [$ev1, $conflicting_ev1], []); 1 },
        'EvidenceFindings::project rejects conflicting event IDs');
    ok(!eval { EvidenceJournal::record($journal_dir, $conflicting_ev1, "different payload\n"); 1 },
        'EvidenceJournal::record rejects conflicting duplicate attempt+sequence');

    my $changed_b1 = make_binding(
        candidate => $fixed_candidate,
        action    => 'verify-1',
        attempt   => 'attempt-1',
        producer  => 'verda-probe',
    );
    my $ev1_changed = make_event($changed_b1, $fixed_bytes, sequence => 2, outcome => 'pass');
    ok(!eval { EvidenceJournal::record($journal_dir, $ev1_changed, $fixed_bytes); 1 },
        'EvidenceJournal::record rejects changed binding within an attempt');

    my $bad_digest_ev = make_event($b1, $probe_bytes,
        sequence => 2,
        artifact => 'sha256:' . ('0' x 64),
    );
    ok(!eval { EvidenceJournal::record($journal_dir, $bad_digest_ev, $probe_bytes); 1 },
        'EvidenceJournal::record rejects mismatched artifact digest');

    # Sequence gap on read must die.
    my $b_gap = make_binding(attempt => 'attempt-gap', action => 'verify-gap');
    my $ev_gap1 = make_event($b_gap, "seq1\n", sequence => 1, outcome => 'pass');
    my $ev_gap3 = make_event($b_gap, "seq3\n", sequence => 3, outcome => 'pass');
    EvidenceJournal::record($journal_dir, $ev_gap1, "seq1\n");
    EvidenceJournal::record($journal_dir, $ev_gap3, "seq3\n");
    ok(!eval { EvidenceJournal::read_attempt($journal_dir, $b_gap); 1 },
        'EvidenceJournal::read_attempt rejects sequence gaps');

    # Project-scoped attempt identity: same attempt ID in another project is isolated.
    my $b_other_proj = make_binding(
        project => 'git:/fixture/other-project',
        attempt => 'attempt-1',
        action  => 'verify-other-proj',
    );
    my $other_proj_bytes = "probe: other project attempt-1\n";
    my $ev_other_proj = make_event($b_other_proj, $other_proj_bytes,
        sequence => 1,
        case_id  => 'probe/other-project',
        outcome  => 'pass',
    );
    EvidenceJournal::record($journal_dir, $ev_other_proj, $other_proj_bytes);
    is_deeply(
        EvidenceJournal::read_attempt($journal_dir, $b1),
        [$ev1],
        'same attempt ID in another project does not overwrite or leak into original project',
    );
    is_deeply(
        EvidenceJournal::read_attempt($journal_dir, $b_other_proj),
        [$ev_other_proj],
        'other project reads its own attempt-1 cleanly',
    );
}

for my $mode (@modes) {
    if ($mode eq 'baseline') {
        subtest 'baseline artifact false positive reproduction' => \&run_baseline;
    } elsif ($mode eq 'contract') {
        subtest 'cross-attempt evidence journal and findings contract' => \&run_contract;
    }
}

done_testing;
