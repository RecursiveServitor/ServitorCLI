#!/usr/bin/env perl
use strict;
use warnings;
use FindBin;
use lib "$FindBin::Bin/../lib";
use JSON::PP ();
use Test::More;
use EvidenceFindings ();

my $JSON = JSON::PP->new->allow_nonref->canonical;

my $DIGEST_A = 'sha256:' . ('a' x 64);
my $DIGEST_B = 'sha256:' . ('b' x 64);
my $DIGEST_C = 'sha256:' . ('c' x 64);

sub make_binding {
    my (%over) = @_;
    return {
        project   => 'proj-1',
        delivery  => 'deliv-1',
        spec      => 'spec-1',
        work      => 'work-1',
        policy    => 'policy-v1',
        candidate => 'c' x 40,
        action    => 'verify',
        attempt   => 'att-1',
        producer  => 'controller',
        %over,
    };
}

sub make_event {
    my (%over) = @_;
    my $binding_over = delete $over{binding_over} || {};
    my $binding = exists $over{binding}
        ? delete $over{binding}
        : make_binding(%$binding_over);
    return {
        version    => 1,
        binding    => $binding,
        sequence   => 1,
        obligation => 'obl-1',
        case_id    => 'case-1',
        kind       => 'check',
        outcome    => 'fail',
        artifact   => $DIGEST_A,
        %over,
    };
}

sub ids_of {
    my ($list) = @_;
    return [ map { [ $_->{binding}{attempt}, $_->{sequence} ] } @$list ];
}

sub dies_ok_like {
    my ($code, $pattern, $name) = @_;
    my $ok = eval { $code->(); 1 };
    my $err = $@;
    ok(!$ok, "$name (died)");
    like($err, $pattern, "$name (error message)") if defined $pattern;
}

# 1. Empty and non-failure inputs
{
    my $target = make_binding();
    is_deeply(
        EvidenceFindings::project($target, [], []),
        { open => [], resolved => [] },
        'empty events and resolutions produce empty blocker list'
    );
    is_deeply(
        EvidenceFindings::project($target, []),
        { open => [], resolved => [] },
        'omitted resolutions defaults to empty'
    );

    my $pass = make_event(outcome => 'pass', sequence => 1);
    my $inc  = make_event(outcome => 'inconclusive', sequence => 2);
    is_deeply(
        EvidenceFindings::project($target, [$pass, $inc], []),
        { open => [], resolved => [] },
        'pass and inconclusive events never appear in open or resolved'
    );

    my $fail = make_event(
        binding_over => { attempt => 'att-1' },
        sequence     => 1,
        outcome      => 'fail',
    );
    my $later_pass = make_event(
        binding_over => { attempt => 'att-2' },
        sequence     => 1,
        outcome      => 'pass',
        artifact     => $DIGEST_B,
    );
    my $res = EvidenceFindings::project($target, [$fail, $later_pass], []);
    is_deeply(ids_of($res->{open}), [['att-1', 1]], 'a pass by itself closes nothing');
    is_deeply($res->{resolved}, [], 'no resolved findings without explicit resolution');
}

# 2. Scope filtering (project, delivery, spec, work including null, policy)
{
    my $target = make_binding();
    my $in_scope = make_event(
        binding_over => { attempt => 'att-1' },
        sequence     => 1,
        outcome      => 'fail',
    );
    my @wrong_scope = (
        make_event(binding_over => { project  => 'proj-other',  attempt => 'att-1' }, sequence => 1, artifact => $DIGEST_B),
        make_event(binding_over => { delivery => 'deliv-other', attempt => 'att-1' }, sequence => 1, artifact => $DIGEST_B),
        make_event(binding_over => { spec     => 'spec-other',  attempt => 'att-1' }, sequence => 1, artifact => $DIGEST_B),
        make_event(binding_over => { work     => 'work-other',  attempt => 'att-1' }, sequence => 1, artifact => $DIGEST_B),
        make_event(binding_over => { work     => undef,         attempt => 'att-1' }, sequence => 1, artifact => $DIGEST_B),
        make_event(binding_over => { policy   => 'policy-v2',   attempt => 'att-1' }, sequence => 1, artifact => $DIGEST_B),
    );
    my $other_scope_pass = make_event(
        binding_over => { delivery => 'deliv-other', attempt => 'att-2' },
        sequence     => 1,
        outcome      => 'pass',
    );
    my $resolutions = [
        {
            failure   => ['att-1', 1],
            passing   => ['att-2', 1],
            kind      => 'rerun',
            authority => 'controller',
            reason    => 'pass in wrong scope must not count',
        },
    ];
    my $res = EvidenceFindings::project($target, [@wrong_scope, $in_scope, $other_scope_pass], $resolutions);
    is_deeply(ids_of($res->{open}), [['att-1', 1]], 'wrong scope events are ignored and do not conflict');
    is_deeply($res->{resolved}, [], 'passing event in another scope cannot resolve an in-scope failure');

    # Null work matches null work and rejects non-null work
    my $null_target = make_binding(work => undef);
    my $null_fail   = make_event(binding_over => { work => undef, attempt => 'att-null' }, sequence => 1);
    my $res_null    = EvidenceFindings::project($null_target, [$in_scope, $null_fail], []);
    is_deeply(ids_of($res_null->{open}), [['att-null', 1]], 'null work matches null work and ignores non-null work');
}

# 3. Regressions across attempts and candidates, unrelated passes, input order
{
    my $cand1 = '1' x 40;
    my $cand2 = '2' x 40;
    my $cand3 = '3' x 40;

    my $f1 = make_event(
        binding_over => { candidate => $cand1, attempt => 'att-1', producer => 'verda' },
        sequence     => 1,
        obligation   => 'behavior',
        case_id      => 'stale-receipt',
        kind         => 'probe',
        outcome      => 'fail',
    );
    my $unrelated_pass_case = make_event(
        binding_over => { candidate => $cand2, attempt => 'att-2', producer => 'verda' },
        sequence     => 1,
        obligation   => 'behavior',
        case_id      => 'other-case',
        kind         => 'probe',
        outcome      => 'pass',
        artifact     => $DIGEST_B,
    );
    my $unrelated_pass_obl = make_event(
        binding_over => { candidate => $cand2, attempt => 'att-2', producer => 'verda' },
        sequence     => 2,
        obligation   => 'other-obl',
        case_id      => 'stale-receipt',
        kind         => 'probe',
        outcome      => 'pass',
        artifact     => $DIGEST_B,
    );
    my $unrelated_pass_kind = make_event(
        binding_over => { candidate => $cand2, attempt => 'att-2', producer => 'controller' },
        sequence     => 3,
        obligation   => 'behavior',
        case_id      => 'stale-receipt',
        kind         => 'check',
        outcome      => 'pass',
        artifact     => $DIGEST_B,
    );
    my $matching_pass = make_event(
        binding_over => { candidate => $cand2, attempt => 'att-3', producer => 'controller' },
        sequence     => 1,
        obligation   => 'behavior',
        case_id      => 'stale-receipt',
        kind         => 'probe',
        outcome      => 'pass',
        artifact     => $DIGEST_C,
    );
    my $regression_fail = make_event(
        binding_over => { candidate => $cand2, attempt => 'att-4', producer => 'controller' },
        sequence     => 1,
        obligation   => 'behavior',
        case_id      => 'stale-receipt',
        kind         => 'probe',
        outcome      => 'fail',
        artifact     => $DIGEST_A,
    );

    my $events = [$f1, $unrelated_pass_case, $unrelated_pass_obl, $unrelated_pass_kind, $matching_pass];
    my $bad_res = [
        { failure => ['att-1', 1], passing => ['att-2', 1], kind => 'rerun', authority => 'ctrl', reason => 'wrong case' },
        { failure => ['att-1', 1], passing => ['att-2', 2], kind => 'rerun', authority => 'ctrl', reason => 'wrong obl' },
        { failure => ['att-1', 1], passing => ['att-2', 3], kind => 'rerun', authority => 'ctrl', reason => 'wrong kind' },
    ];
    my $r_bad = EvidenceFindings::project(make_binding(candidate => $cand2), $events, $bad_res);
    is_deeply(ids_of($r_bad->{open}), [['att-1', 1]], 'unrelated passes leave failure open across candidates');
    is_deeply($r_bad->{resolved}, [], 'unrelated passes grant no resolution credit');

    my $good_res = [
        @$bad_res,
        { failure => ['att-1', 1], passing => ['att-3', 1], kind => 'rerun', authority => 'ctrl', reason => 'fixed on cand2' },
    ];
    my $r_c2 = EvidenceFindings::project(make_binding(candidate => $cand2), $events, $good_res);
    is_deeply($r_c2->{open}, [], 'matching rerun on requested candidate resolves earlier failure');
    is_deeply(ids_of($r_c2->{resolved}), [['att-1', 1]], 'resolved contains the original failure');

    # New candidate cand3 cannot inherit a rerun from cand2
    my $r_c3 = EvidenceFindings::project(make_binding(candidate => $cand3), $events, $good_res);
    is_deeply(ids_of($r_c3->{open}), [['att-1', 1]], 'rerun on cand2 does not resolve failure for cand3');
    is_deeply($r_c3->{resolved}, [], 'cand3 has no resolved findings');

    # Later regression on cand2 opens a new finding while old finding stays resolved
    my $r_reg = EvidenceFindings::project(make_binding(candidate => $cand2), [@$events, $regression_fail], $good_res);
    is_deeply(ids_of($r_reg->{open}), [['att-4', 1]], 'later regression opens a new finding');
    is_deeply(ids_of($r_reg->{resolved}), [['att-1', 1]], 'earlier resolved finding stays resolved');
}

# 4. Duplicate identities and conflicting event IDs
{
    my $target = make_binding();
    my $f1 = make_event(binding_over => { attempt => 'att-1' }, sequence => 1, outcome => 'fail');
    my $f1_dup = make_event(binding_over => { attempt => 'att-1' }, sequence => 1, outcome => 'fail');
    my $f2 = make_event(binding_over => { attempt => 'att-2' }, sequence => 1, outcome => 'fail', case_id => 'case-2');
    my $res = EvidenceFindings::project($target, [$f1, $f2, $f1_dup], []);
    is_deeply(ids_of($res->{open}), [['att-1', 1], ['att-2', 1]], 'identical duplicates are deduplicated at first-occurrence position');

    # Replaying an earlier pass after a failure must NOT make it later in input order
    my $early_pass = make_event(binding_over => { attempt => 'att-0' }, sequence => 1, outcome => 'pass');
    my $early_pass_dup = make_event(binding_over => { attempt => 'att-0' }, sequence => 1, outcome => 'pass');
    my $r_replay = EvidenceFindings::project(
        $target,
        [$early_pass, $f1, $early_pass_dup],
        [{ failure => ['att-1', 1], passing => ['att-0', 1], kind => 'rerun', authority => 'ctrl', reason => 'replayed pass' }],
    );
    is_deeply(ids_of($r_replay->{open}), [['att-1', 1]], 'replayed earlier pass stays at first occurrence and cannot resolve later failure');

    # Conflicting event IDs must die
    for my $conflict (
        ['different outcome',   make_event(binding_over => { attempt => 'att-1' }, sequence => 1, outcome => 'pass')],
        ['different artifact',  make_event(binding_over => { attempt => 'att-1' }, sequence => 1, artifact => $DIGEST_B)],
        ['different case_id',   make_event(binding_over => { attempt => 'att-1' }, sequence => 1, case_id => 'case-other')],
        ['different obligation',make_event(binding_over => { attempt => 'att-1' }, sequence => 1, obligation => 'obl-other')],
        ['different kind',      make_event(binding_over => { attempt => 'att-1' }, sequence => 1, kind => 'probe')],
        ['different candidate', make_event(binding_over => { attempt => 'att-1', candidate => '9' x 40 }, sequence => 1)],
        ['different action',    make_event(binding_over => { attempt => 'att-1', action => 'repair' }, sequence => 1)],
        ['different producer',  make_event(binding_over => { attempt => 'att-1', producer => 'verda' }, sequence => 1)],
    ) {
        my ($label, $bad) = @$conflict;
        dies_ok_like(
            sub { EvidenceFindings::project($target, [$f1, $bad], []) },
            qr/Conflicting event ID/,
            "conflicting event ID rejected: $label"
        );
    }

    # Conflicting non-failure events also die
    my $p1 = make_event(binding_over => { attempt => 'att-p' }, sequence => 1, outcome => 'pass', artifact => $DIGEST_A);
    my $p2 = make_event(binding_over => { attempt => 'att-p' }, sequence => 1, outcome => 'pass', artifact => $DIGEST_B);
    dies_ok_like(
        sub { EvidenceFindings::project($target, [$p1, $p2], []) },
        qr/Conflicting event ID/,
        'conflicting non-failure event ID rejected'
    );
}

# 5. Claims and dismissals
{
    my $target = make_binding();
    my $claim_fail = make_event(binding_over => { attempt => 'att-1', producer => 'codex' }, sequence => 1, kind => 'claim', outcome => 'fail');
    my $claim_pass = make_event(binding_over => { attempt => 'att-2', producer => 'codex' }, sequence => 1, kind => 'claim', outcome => 'pass');
    my $check_pass = make_event(binding_over => { attempt => 'att-3', producer => 'controller' }, sequence => 1, kind => 'check', outcome => 'pass');

    my $r_claim_rerun = EvidenceFindings::project(
        $target,
        [$claim_fail, $claim_pass, $check_pass],
        [
            { failure => ['att-1', 1], passing => ['att-2', 1], kind => 'rerun', authority => 'ctrl', reason => 'claim rerun' },
            { failure => ['att-1', 1], passing => ['att-3', 1], kind => 'rerun', authority => 'ctrl', reason => 'check rerun for claim' },
        ],
    );
    is_deeply(ids_of($r_claim_rerun->{open}), [['att-1', 1]], 'claim cannot be resolved via rerun');

    my $r_claim_dismiss = EvidenceFindings::project(
        $target,
        [$claim_fail, $claim_pass],
        [
            { failure => ['att-1', 1], kind => 'dismiss', authority => 'operator:alice', reason => 'reviewed and refuted' },
        ],
    );
    is_deeply($r_claim_dismiss->{open}, [], 'claim failure can be explicitly dismissed');
    is_deeply(ids_of($r_claim_dismiss->{resolved}), [['att-1', 1]], 'dismissed claim moves to resolved');

    # Invalid generated probe dismissed with no code change (different candidate in target)
    my $probe_fail = make_event(binding_over => { attempt => 'att-p1', candidate => '1' x 40 }, sequence => 1, kind => 'probe', outcome => 'fail');
    my $r_probe_dismiss = EvidenceFindings::project(
        make_binding(candidate => '1' x 40),
        [$probe_fail],
        [{ failure => ['att-p1', 1], kind => 'dismiss', authority => 'operator:bob', reason => 'faulty probe assertion' }],
    );
    is_deeply($r_probe_dismiss->{open}, [], 'invalid probe dismissed with no code change');
    is_deeply(ids_of($r_probe_dismiss->{resolved}), [['att-p1', 1]], 'dismissed probe is in resolved');
}

# 6. Invalid / unsupported resolutions (ignored without granting credit)
{
    my $target = make_binding();
    my $early_pass = make_event(binding_over => { attempt => 'att-0' }, sequence => 1, outcome => 'pass');
    my $fail       = make_event(binding_over => { attempt => 'att-1' }, sequence => 1, outcome => 'fail');
    my $same_att   = make_event(binding_over => { attempt => 'att-1' }, sequence => 2, outcome => 'pass');
    my $later_inc  = make_event(binding_over => { attempt => 'att-2' }, sequence => 1, outcome => 'inconclusive');
    my $later_fail = make_event(binding_over => { attempt => 'att-2' }, sequence => 2, outcome => 'fail', case_id => 'case-other');
    my $later_pass = make_event(binding_over => { attempt => 'att-3' }, sequence => 1, outcome => 'pass');

    my @invalid_resolutions = (
        undef,
        'not-a-hash',
        [],
        {},
        { failure => ['att-1', 1], kind => 'waive', authority => 'op', reason => 'unsupported kind' },
        { failure => ['att-1', 1], kind => 123, authority => 'op', reason => 'numeric kind' },
        { failure => ['att-1', 1], kind => 'dismiss', authority => '', reason => 'empty authority' },
        { failure => ['att-1', 1], kind => 'dismiss', authority => '   ', reason => 'blank authority' },
        { failure => ['att-1', 1], kind => 'dismiss', authority => 42, reason => 'numeric authority' },
        { failure => ['att-1', 1], kind => 'dismiss', authority => "op\0x", reason => 'nul authority' },
        { failure => ['att-1', 1], kind => 'dismiss', authority => 'op', reason => '' },
        { failure => ['att-1', 1], kind => 'dismiss', authority => '   ', reason => '   ' },
        { failure => ['att-1', 1], kind => 'dismiss', authority => 'op', reason => 99 },
        { failure => ['att-1', 1], kind => 'dismiss', authority => 'op', reason => "bad\0reason" },
        { failure => ['att-1', 1], kind => 'dismiss', authority => 'op', reason => 'extra key', extra => 1 },
        { failure => ['att-1', 1], kind => 'dismiss', authority => 'op', reason => 'passing on dismiss', passing => ['att-3', 1] },
        { failure => ['att-1', '1'], kind => 'dismiss', authority => 'op', reason => 'string sequence' },
        { failure => [1, 1], kind => 'dismiss', authority => 'op', reason => 'numeric attempt' },
        { failure => ['att-1', 0], kind => 'dismiss', authority => 'op', reason => 'zero sequence' },
        { failure => ['att-1', -1], kind => 'dismiss', authority => 'op', reason => 'negative sequence' },
        { failure => ['att-1'], kind => 'dismiss', authority => 'op', reason => 'short tuple' },
        { failure => ['att-1', 1, 2], kind => 'dismiss', authority => 'op', reason => 'long tuple' },
        { failure => ['missing', 1], kind => 'dismiss', authority => 'op', reason => 'nonexistent failure' },
        { failure => ['att-0', 1], kind => 'dismiss', authority => 'op', reason => 'target is pass not fail' },
        { failure => ['att-2', 1], kind => 'dismiss', authority => 'op', reason => 'target is inconclusive not fail' },
        { failure => ['att-1', 1], kind => 'rerun', authority => 'op', reason => 'missing passing' },
        { failure => ['att-1', 1], kind => 'rerun', passing => ['att-3', 1], authority => 'op', reason => 'extra', extra => 1 },
        { failure => ['att-1', 1], kind => 'rerun', passing => ['att-3', '1'], authority => 'op', reason => 'string seq in passing' },
        { failure => ['att-1', 1], kind => 'rerun', passing => ['att-0', 1], authority => 'op', reason => 'earlier pass' },
        { failure => ['att-1', 1], kind => 'rerun', passing => ['att-1', 2], authority => 'op', reason => 'same attempt' },
        { failure => ['att-1', 1], kind => 'rerun', passing => ['att-2', 1], authority => 'op', reason => 'inconclusive not pass' },
        { failure => ['att-1', 1], kind => 'rerun', passing => ['att-2', 2], authority => 'op', reason => 'fail not pass' },
        { failure => ['att-1', 1], kind => 'rerun', passing => ['missing', 1], authority => 'op', reason => 'missing passing' },
    );

    my $events = [$early_pass, $fail, $same_att, $later_inc, $later_fail, $later_pass];
    my $res = EvidenceFindings::project($target, $events, \@invalid_resolutions);
    is_deeply(
        ids_of($res->{open}),
        [['att-1', 1], ['att-2', 2]],
        'all invalid/unsupported resolutions are ignored without granting credit'
    );
    is_deeply($res->{resolved}, [], 'no findings resolved by invalid resolutions');

    # Duplicate valid resolutions resolve the failure once
    my $dup_valid = [
        @invalid_resolutions,
        { failure => ['att-1', 1], kind => 'rerun', passing => ['att-3', 1], authority => 'ctrl', reason => 'passed' },
        { failure => ['att-1', 1], kind => 'dismiss', authority => 'op', reason => 'also dismissed' },
    ];
    my $res2 = EvidenceFindings::project($target, $events, $dup_valid);
    is_deeply(ids_of($res2->{open}), [['att-2', 2]], 'valid resolution works alongside invalid ones');
    is_deeply(ids_of($res2->{resolved}), [['att-1', 1]], 'multiple valid resolutions emit the failure once');
}

# 7. Strict schema validation on binding, events, container arguments
{
    my $good_binding = make_binding();
    my $good_event   = make_event();

    dies_ok_like(sub { EvidenceFindings::project(undef, [], []) }, qr/Invalid binding/, 'undef binding dies');
    dies_ok_like(sub { EvidenceFindings::project({ %$good_binding, extra => 'x' }, [], []) }, qr/Invalid binding/, 'extra binding key dies');
    my %missing_work = %$good_binding;
    delete $missing_work{work};
    dies_ok_like(sub { EvidenceFindings::project(\%missing_work, [], []) }, qr/Invalid binding/, 'missing work key dies');
    dies_ok_like(sub { EvidenceFindings::project(make_binding(work => ''), [], []) }, qr/Invalid binding/, 'empty string work dies');
    dies_ok_like(sub { EvidenceFindings::project(make_binding(project => 123), [], []) }, qr/Invalid binding/, 'numeric project dies');
    dies_ok_like(sub { EvidenceFindings::project(make_binding(project => "a\0b"), [], []) }, qr/Invalid binding/, 'NUL in project dies');

    dies_ok_like(sub { EvidenceFindings::project($good_binding, {}, []) }, qr/Invalid events/, 'non-array events dies');
    dies_ok_like(sub { EvidenceFindings::project($good_binding, [], {}) }, qr/Invalid resolutions/, 'non-array resolutions dies');

    for my $bad_case (
        ['non-hash event',      'not-a-hash'],
        ['extra event key',     { %$good_event, extra => 1 }],
        ['version string',      make_event(version => '1')],
        ['version 2',           make_event(version => 2)],
        ['version true',        make_event(version => JSON::PP::true)],
        ['sequence string',     make_event(sequence => '1')],
        ['sequence 0',          make_event(sequence => 0)],
        ['sequence negative',   make_event(sequence => -3)],
        ['sequence float',      make_event(sequence => 1.5)],
        ['sequence true',       make_event(sequence => JSON::PP::true)],
        ['empty obligation',    make_event(obligation => '')],
        ['nul case_id',         make_event(case_id => "c\0d")],
        ['invalid kind',        make_event(kind => 'assertion')],
        ['invalid outcome',     make_event(outcome => 'passed')],
        ['uppercase artifact',  make_event(artifact => 'sha256:' . ('A' x 64))],
        ['short artifact',      make_event(artifact => 'sha256:' . ('a' x 63))],
        ['trailing newline',    make_event(artifact => $DIGEST_A . "\n")],
    ) {
        my ($label, $bad_ev) = @$bad_case;
        dies_ok_like(
            sub { EvidenceFindings::project($good_binding, [$bad_ev], []) },
            qr/Invalid event/,
            "invalid event rejected: $label"
        );
    }
}

# 8. Purity, determinism and no input mutation
{
    my $target = make_binding(candidate => '2' x 40);
    my $events = [
        make_event(binding_over => { attempt => 'att-1', candidate => '1' x 40 }, sequence => 1, outcome => 'fail'),
        make_event(binding_over => { attempt => 'att-2', candidate => '2' x 40 }, sequence => 1, outcome => 'pass'),
        make_event(binding_over => { attempt => 'att-3', candidate => '2' x 40 }, sequence => 1, outcome => 'fail', case_id => 'case-2'),
    ];
    my $resolutions = [
        { failure => ['att-1', 1], passing => ['att-2', 1], kind => 'rerun', authority => 'ctrl', reason => 'fixed' },
        { failure => [123, '1'], kind => 'dismiss', authority => 42, reason => 'ignored bad types' },
    ];

    my $before = $JSON->encode({ binding => $target, events => $events, resolutions => $resolutions });
    my $out1   = EvidenceFindings::project($target, $events, $resolutions);
    my $out2   = EvidenceFindings::project($target, $events, $resolutions);
    my $after  = $JSON->encode({ binding => $target, events => $events, resolutions => $resolutions });

    is($after, $before, 'project does not mutate inputs (including JSON scalar types)');
    is($JSON->encode($out1), $JSON->encode($out2), 'project output is deterministic');

    # Mutating output must not mutate input
    $out1->{open}[0]{case_id} = 'mutated';
    $out1->{open}[0]{binding}{project} = 'mutated';
    $out1->{resolved}[0]{obligation} = 'mutated';
    is($JSON->encode({ binding => $target, events => $events, resolutions => $resolutions }), $before,
        'mutating output does not alias or mutate inputs');
}

# 9. Generated sequence tests (deterministic LCG PRNG)
{
    my $state = 0x5EED1234;
    my $next_rand = sub {
        my ($max) = @_;
        $state = ($state * 1103515245 + 12345) & 0x7fffffff;
        return $state % $max;
    };

    my @projects   = qw(p1 p2);
    my @deliveries = qw(d1 d2);
    my @works      = ('w1', undef);
    my @candidates = ('1' x 40, '2' x 40, '3' x 40);
    my @obls       = qw(obl-a obl-b);
    my @cases      = qw(case-1 case-2 case-3);
    my @kinds      = qw(check probe claim);
    my @outcomes   = qw(fail pass inconclusive);
    my @digests    = ($DIGEST_A, $DIGEST_B, $DIGEST_C);

    my $all_ok = 1;
    my $failure_note = '';

    for my $trial (1 .. 60) {
        my $target = make_binding(
            project   => 'p1',
            delivery  => 'd1',
            spec      => 's1',
            work      => $works[$trial % 2],
            policy    => 'pol1',
            candidate => $candidates[$next_rand->(scalar @candidates)],
            attempt   => 'att-query',
        );

        my @events;
        my %seq_per_attempt;
        my @in_scope_records;
        my %in_scope_by_id;

        my $n_events = 10 + $next_rand->(20);
        for my $step (1 .. $n_events) {
            # Occasionally insert an exact duplicate of an existing event
            if (@events && $next_rand->(6) == 0) {
                my $orig = $events[$next_rand->(scalar @events)];
                push @events, $JSON->decode($JSON->encode($orig));
                next;
            }

            my $in_scope = $next_rand->(5) != 0; # 80% in scope
            my $proj  = $in_scope ? $target->{project}  : $projects[$next_rand->(scalar @projects)];
            my $deliv = $in_scope ? $target->{delivery} : $deliveries[$next_rand->(scalar @deliveries)];
            my $work  = $in_scope ? $target->{work}     : $works[$next_rand->(scalar @works)];

            my $att = 'att-' . (1 + $next_rand->(8));
            my $seq = ++$seq_per_attempt{"$proj\0$deliv\0" . (defined $work ? $work : '<null>') . "\0$att"};

            my $ev = make_event(
                binding_over => {
                    project   => $proj,
                    delivery  => $deliv,
                    spec      => 's1',
                    work      => $work,
                    policy    => 'pol1',
                    candidate => $candidates[$next_rand->(scalar @candidates)],
                    action    => 'verify',
                    attempt   => $att,
                    producer  => 'p-' . $next_rand->(3),
                },
                sequence   => $seq,
                obligation => $obls[$next_rand->(scalar @obls)],
                case_id    => $cases[$next_rand->(scalar @cases)],
                kind       => $kinds[$next_rand->(scalar @kinds)],
                outcome    => $outcomes[$next_rand->(scalar @outcomes)],
                artifact   => $digests[$next_rand->(scalar @digests)],
            );
            push @events, $ev;

            my $same_work = (defined $work && defined $target->{work})
                ? ($work eq $target->{work})
                : (!defined $work && !defined $target->{work});
            if ($proj eq $target->{project} && $deliv eq $target->{delivery} && $same_work) {
                my $id = "$att\0$seq";
                if (!exists $in_scope_by_id{$id}) {
                    my $rec = { idx => scalar(@in_scope_records), ev => $ev, id => $id };
                    $in_scope_by_id{$id} = $rec;
                    push @in_scope_records, $rec;
                }
            }
        }

        my @resolutions;
        my $n_res = $next_rand->(15);
        for my $r (1 .. $n_res) {
            last unless @in_scope_records;
            my $f = $in_scope_records[$next_rand->(scalar @in_scope_records)];
            my $mode = $next_rand->(4);
            if ($mode == 0) {
                push @resolutions, {
                    failure   => [$f->{ev}{binding}{attempt}, $f->{ev}{sequence}],
                    kind      => 'dismiss',
                    authority => 'op:gen',
                    reason    => "dismiss-$r",
                };
            } elsif ($mode == 1 || $mode == 2) {
                my $p = $in_scope_records[$next_rand->(scalar @in_scope_records)];
                push @resolutions, {
                    failure   => [$f->{ev}{binding}{attempt}, $f->{ev}{sequence}],
                    passing   => [$p->{ev}{binding}{attempt}, $p->{ev}{sequence}],
                    kind      => 'rerun',
                    authority => 'ctrl:gen',
                    reason    => "rerun-$r",
                };
            } else {
                # Deliberately invalid resolution
                push @resolutions, {
                    failure   => [$f->{ev}{binding}{attempt}, $f->{ev}{sequence}],
                    kind      => 'unknown-kind',
                    authority => 'op:gen',
                    reason    => "bad-$r",
                };
            }
        }

        my $before = $JSON->encode({ t => $target, e => \@events, r => \@resolutions });
        my $got1   = EvidenceFindings::project($target, \@events, \@resolutions);
        my $got2   = EvidenceFindings::project($target, \@events, \@resolutions);
        my $after  = $JSON->encode({ t => $target, e => \@events, r => \@resolutions });

        if ($before ne $after || $JSON->encode($got1) ne $JSON->encode($got2)) {
            $all_ok = 0;
            $failure_note = "trial $trial: purity/determinism violated";
            last;
        }

        # Independent oracle over in_scope_records
        my %expected_resolved;
        for my $res (@resolutions) {
            next unless $res->{kind} eq 'dismiss' || $res->{kind} eq 'rerun';
            my $fid = "$res->{failure}[0]\0$res->{failure}[1]";
            my $frec = $in_scope_by_id{$fid};
            next unless $frec && $frec->{ev}{outcome} eq 'fail';
            if ($res->{kind} eq 'dismiss') {
                $expected_resolved{$fid} = 1;
                next;
            }
            my $pid = "$res->{passing}[0]\0$res->{passing}[1]";
            my $prec = $in_scope_by_id{$pid};
            next unless $prec;
            my ($fe, $pe) = ($frec->{ev}, $prec->{ev});
            next unless $prec->{idx} > $frec->{idx}
                && $pe->{binding}{candidate} eq $target->{candidate}
                && $pe->{obligation} eq $fe->{obligation}
                && $pe->{case_id} eq $fe->{case_id}
                && $pe->{kind} eq $fe->{kind}
                && $pe->{kind} ne 'claim'
                && $pe->{outcome} eq 'pass'
                && $pe->{binding}{attempt} ne $fe->{binding}{attempt};
            $expected_resolved{$fid} = 1;
        }

        my (@exp_open, @exp_res);
        for my $rec (@in_scope_records) {
            next unless $rec->{ev}{outcome} eq 'fail';
            if ($expected_resolved{$rec->{id}}) {
                push @exp_res, $rec->{ev};
            } else {
                push @exp_open, $rec->{ev};
            }
        }

        if ($JSON->encode($got1) ne $JSON->encode({ open => \@exp_open, resolved => \@exp_res })) {
            $all_ok = 0;
            $failure_note = "trial $trial: projection mismatch against oracle";
            last;
        }

        # Monotonicity: adding an unrelated pass event never closes any open finding
        my $extra_pass = make_event(
            binding_over => {
                project   => $target->{project},
                delivery  => $target->{delivery},
                spec      => $target->{spec},
                work      => $target->{work},
                policy    => $target->{policy},
                candidate => $target->{candidate},
                attempt   => 'att-extra-unrelated',
            },
            sequence   => 1,
            obligation => 'obl-unrelated',
            case_id    => 'case-unrelated',
            kind       => 'check',
            outcome    => 'pass',
        );
        my $got_extra = EvidenceFindings::project($target, [@events, $extra_pass], \@resolutions);
        if ($JSON->encode($got_extra) ne $JSON->encode($got1)) {
            $all_ok = 0;
            $failure_note = "trial $trial: unrelated pass changed projection";
            last;
        }

        # Removing all resolutions makes all in-scope failures open
        my $got_nores = EvidenceFindings::project($target, \@events, []);
        my @all_fails = map { $_->{ev} } grep { $_->{ev}{outcome} eq 'fail' } @in_scope_records;
        if ($JSON->encode($got_nores) ne $JSON->encode({ open => \@all_fails, resolved => [] })) {
            $all_ok = 0;
            $failure_note = "trial $trial: empty resolutions did not leave all failures open";
            last;
        }
    }

    ok($all_ok, $all_ok ? '60 generated sequence trials satisfied all projection invariants' : $failure_note);
}

done_testing();
