# R6 · Servitor develops a delivery history filter

16 December 2026 · [Trial plan](../plans/r6/README.md) · [Metering probe](live-r6-metering-2026-12-16.md) · [Run evidence](live-r6-development-2026-12-16.json)

**Servitor delivered a verified local commit within the authorized Run.** All six obligations passed on the first review. After Spec approval, the workflow completed without technical intervention. The controller drained and the Run closed. The trial ended on the private branch `private/delivery-spec-id-dc0b2be1` in the isolated Forge clone.

## Integration after the trial

Applied the four-file change from 2f32a4af35e2ef7e04863d99a9cae4e3ecb67ce0 to main and updated the [walkthrough](../telos-workflow.md). Repeating an ID with different letter case still works. Conflicting IDs now fail before emitting any rows. Six assertions reproduced the conflict before the fix. All 344 checks across the five focused suites passed after integration, along with the independent history comparison and the two-revision acceptance scenario.

## Scope and decisions

The [DepartureCard trial](live-spec-amendment-2026-12-15.md) needed two separate queries to compare revisions. The objective here was to select all eligible revisions of one Spec in publication order while preserving each complete JSON line.

I submitted the planned brief with a 30,000-output-token subscription grant. The controller and development clone started at `4a5cd0e`. The external observer used the [preparation checks](../plans/r6/check-history.mjs) from `c0259ad`. The clone had no remote, no default grants and only the Forge Sol medium route.

The interpreter found two Git revisions in the trial environment. I requested one redraft to identify the authorized checkout, distinguish the observer revision from the development baseline and allow offline coverage across fixtures. I approved the revised Spec. Setup installed an implementation stage and a separate read-only review with six obligations. It gave the implementer responsibility for running tests against the committed tree.

## Independent checks

I extracted `2f32a4af35e2ef7e04863d99a9cae4e3ecb67ce0` from the private branch and ran these checks with isolated state.

| Check | Result |
| --- | --- |
| [Public CLI fixture](../plans/r6/check-history.mjs) | Passed with two approved revisions, an interleaved unrelated Spec and a later unapproved publication. Both incomplete rows retained their gaps. |
| Additional CLI checks | Matching rows were byte-identical to the original output. Uppercase and mixed case worked. Invalid UUIDs, surrounding whitespace, a missing value and both filter orders failed with a diagnostic and empty stdout. |
| [Two verified deliveries](../../tests/acceptance/duplicates.mjs) | Both rows matched in full, including the previous workflow and distinct Run bindings. The original controller read both back unchanged. |
| Candidate tests | 335 checks passed across five suites. These comprised 66 CLI, 165 delivery and Improvement, and 104 quiescence and admission checks. |
| Unmodified baseline test | All 127 checks in the original [delivery suite](../../tests/spec-delivery.t) passed against the candidate. These overlap the candidate's delivery checks. |

The filter validates a bare UUID and matches a revision-qualified prefix ending in a colon. It filters the existing report after construction. That preserves the stalled-delivery observer and keeps row construction in one place. Query cost still includes unrelated deliveries. The candidate changes the CLI, operator guide and two test files.

The implementation executor fixed an error in its own stderr capture fixture before committing. Its read-only reviewer inspected Git objects and ran in-memory probes. I independently ran all five suites and the loopback acceptance harness, which the implementation executor had skipped. The observer tests do not cover simultaneous stalled deliveries of several revisions of one Spec.

The implementer and reviewer used temporary Python commands for editing and inspection. The change adds no Python files or dependencies. The development clone retained one clean checkout. Its main ref and local controls matched the baseline. Both the controller and independent checks matched fresh archives. The generated workflow remains installed in the trial project.

## Run accounting

Seven fresh GPT-6.2 Sol medium sessions ran over 16 minutes 47 seconds, including the review wait. Only the implementation session was writable. The [measuring probe](live-r6-metering-2026-12-16.md) stayed on its own closed Run.

| Visit | Reported output tokens |
| --- | ---: |
| Interpret brief | 2,331 |
| Draft and redraft | 2,783 |
| Design and select workflow | 3,818 |
| Implement and test | 12,686 |
| Review | 4,183 |
| **Total** | **25,801** |

All session counters agreed with the launches, resource entries and final balance. The 30,000-token allowance had 4,199 left, with no pending, unknown, reconciled, refused or unmetered attempts. There was no increase. Input totaled 6,237,764 tokens including 5,921,482 cached. Reasoning accounted for 4,444 of the reported output tokens. These are provider-reported counters. They do not measure subscription cost.

After the final worktree cleanup, the implementation session went about five minutes between recorded events. It continued in the same attempt and reported usage successfully. No retry or recovery visit was needed. The cause of the gap is unknown. A period without command progress alone would have been a poor reason to interrupt this visit.
