# ServitorCLI roadmap

15 December 2026 · [Operator intent](docs/telos.md) · [Default workflows](docs/telos-workflow.md) · [Operator guide](docs/servitor.md)

## Next up — recovery from interrupted verification

**Can Servitor finish delivery after a live verifier stalls?** [RangeFold](docs/reviews/live-rangefold-2026-12-15.md#repeat-with-the-revised-starter) completed without technical intervention. Both live runs used untimed checks. The [Markdown link checker](docs/reviews/live-markdown-link-checker-2026-12-15.md) needed a manual stop, usage reconciliation and retest.

- [ ] Exercise one controlled stall on Forge with Sol and an explicit [workflow deadline](docs/servitor.md#define-a-delivery-check) for a read-only check. Keep operator stops distinct from deadline expiry.
- [ ] Confirm the first attempt exits and any partial result is discarded. Check that the Run releases its reservation and records reported usage or an explicit gap.
- [ ] Verify a fresh session checks the same candidate within the existing grant and follow-up allowance. Confirm the delivery report retains both attempts. Independently test the commit and check worktree cleanup.

Record the Spec revision, Run, attempts and operator interactions. Count planned participation such as [prototype feedback](docs/telos-workflow.md#ask-for-prototype-feedback) separately from technical intervention.

## What works today

| Capability | Evidence |
| --- | --- |
| [Basic autonomous usage, U01–U18](docs/plans/basic-usage.md) | [Two scripted deliveries](docs/reviews/basic-usage-2026-12-15.md) exercised Setup, repair and Improvement. [Sol independently diagnosed a defect](docs/reviews/basic-usage-2026-12-15.md#independent-recovery-with-sol). |
| Live delivery with Sol | The [RangeFold repeat](docs/reviews/live-rangefold-2026-12-15.md#repeat-with-the-revised-starter) passed all six obligations after Spec approval. A clean archive passed 27 shipped tests and 127 independent cases. |
| [Run budgets and controls, R1–R5](docs/plans/budgeted-runs.md) | [Measured Runs](tests/measured-runs.t) enforce grants across launches. [Session replay](tests/codex-usage.t) checks incremental usage on resume. |
| Verification without writable scratch space | [Software delivery](workflows/software-delivery.json) carries the test run with the candidate. The [scripted trial](tests/acceptance/duplicates-provider.cjs) tests and repairs a failed submission, then checks the exact source in memory. |
| [Interrupted verification](docs/servitor.md#workflow-retry-and-recovery) | A [scripted check](tests/spec-delivery.t) wrote a passing result and then hung. Servitor discarded the result at the workflow deadline and checked the same commit in a fresh session. |
| Private checkout cleanup | The [two-revision test](tests/acceptance/duplicates.mjs) removed temporary worktrees, preserved the original checkout and kept every reviewed commit reachable. |

## Deferred work

| Work | What to investigate |
| --- | --- |
| [Self-development, R6](docs/plans/budgeted-runs.md#r6-sequence) | What should Servitor change in its own repository? Verify real usage reports and identify unmetered calls before authorizing a trial. Cross-project budgets remain deferred. |
| I1 · Prior decisions | After a retained choice, a refused edit or a grant change, which evidence can the executor reuse? Replay the same input and check each write against current authority. |
| I2 · Observation cost | Can an incremental view reproduce a full history after a cold start or changed instructions? Measure processes, artifact reads and model calls before adding a shared API. |
| I3 · Continuous workloads | When work never settles, how does scheduled reconsideration compare with waiting for quiescence? Measure delay, repeated calls and progress on unrelated work. |

I1–I3 build on the [H3 observation experiment](docs/workflow-examples/activity/README.md#reconsideration-after-ordinary-reports). Dedicated [workflow proposal and comparison work](docs/workflow-proposals.md) remains paused at M5.

## Maintaining this roadmap

Keep the next acceptance case here. For changes to executor discretion, test two legitimate approaches and one forbidden action. Preserve grants, evidence and work in flight. Commit and push each completed increment with its findings, limitations and next step. Put detailed results in [reviews](docs/reviews/) and implementation steps in [plans](docs/plans/).

The [earlier roadmap](https://github.com/RecursiveServitor/ServitorCLI/blob/c60ed5ec38e7deb745d5f044dbbbdfc55cfc9eae/ROADMAP.md) preserves the M1–M5 history, completed D–H experiments and per-milestone verification records. The [executor discretion audit](docs/reviews/executor-discretion-2026-12-13.md) explains the architectural decisions behind them.
