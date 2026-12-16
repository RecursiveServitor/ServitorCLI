# ServitorCLI roadmap

16 December 2026 · [Operator intent](docs/telos.md) · [Default workflows](docs/telos-workflow.md) · [Operator guide](docs/servitor.md)

## Next up — integrate the delivery history filter

The [self-development trial](docs/reviews/live-r6-development-2026-12-16.md) produced verified commit `2f32a4a` on a private branch in the isolated clone. The trial covered local delivery. The main CLI still has the original filters.

- [ ] Once integration is authorized, compare the candidate's four changed files with current main and apply the reviewed change. Preserve unrelated work and keep trial configuration local.
- [ ] Run the independent history check, the two-revision acceptance scenario and focused regressions against the integrated tree. Update the operator walkthrough to use the new filter.

## What works today

| Capability | Evidence |
| --- | --- |
| [Basic autonomous usage, U01–U18](docs/plans/basic-usage.md) | [Two scripted deliveries](docs/reviews/basic-usage-2026-12-15.md) exercised Setup, repair and Improvement. [Sol independently diagnosed a defect](docs/reviews/basic-usage-2026-12-15.md#independent-recovery-with-sol). |
| [Prototype feedback](docs/telos-workflow.md#ask-for-prototype-feedback) | The [live departure board trial](docs/reviews/live-prototype-feedback-2026-12-15.md) preserved an open review across a restart, rejected a stale selection and delivered the chosen revision byte for byte. |
| Amending a delivered Spec | [Setup adapted the installed workflow](docs/reviews/live-spec-amendment-2026-12-15.md) for a narrower screen and a replacement timetable. Both revisions retained separate artifacts, evidence and Run balances. |
| Live delivery with Sol | The [RangeFold repeat](docs/reviews/live-rangefold-2026-12-15.md#repeat-with-the-revised-starter) passed all six obligations after Spec approval. A clean archive passed 27 shipped tests and 127 independent cases. |
| Budgeted self-development | [Servitor developed a CLI filter](docs/reviews/live-r6-development-2026-12-16.md) within one measured Run. All six obligations passed with 4,199 of 30,000 output tokens left. |
| Live Run metering | The [one-call Sol probe](docs/reviews/live-r6-metering-2026-12-16.md) matched all five counters and closed with 993 of 1,000 output tokens unused. |
| [Run budgets and controls, R1–R5](docs/plans/budgeted-runs.md) | [Measured Runs](tests/measured-runs.t) enforce grants across launches. [Session replay](tests/codex-usage.t) checks incremental usage on resume. |
| Verification without writable scratch space | [Software delivery](workflows/software-delivery.json) carries the test run with the candidate. The [scripted trial](tests/acceptance/duplicates-provider.cjs) tests and repairs a failed submission, then checks the exact source in memory. |
| [Interrupted verification](docs/servitor.md#workflow-retry-and-recovery) | In a [controlled live Sol trial](docs/reviews/live-verification-deadline-2026-12-15.md), Servitor discarded a passing result at the deadline, recorded usage and verified the same commit in a fresh session. The [scripted test](tests/spec-delivery.t) covers missing usage. |
| Private checkout cleanup | The [two-revision test](tests/acceptance/duplicates.mjs) removed temporary worktrees, preserved the original checkout and kept every reviewed commit reachable. |

## Deferred work

| Work | What to investigate |
| --- | --- |
| Cross-project budgets | R6 uses a single project. Sharing a resource across projects will require separate admission and accounting checks. |
| I1 · Prior decisions | After a retained choice, a refused edit or a grant change, which evidence can the executor reuse? Replay the same input and check each write against current authority. |
| I2 · Observation cost | Can an incremental view reproduce a full history after a cold start or changed instructions? Measure processes, artifact reads and model calls before adding a shared API. |
| I3 · Continuous workloads | When work never settles, how does scheduled reconsideration compare with waiting for quiescence? Measure delay, repeated calls and progress on unrelated work. |

I1–I3 build on the [H3 observation experiment](docs/workflow-examples/activity/README.md#reconsideration-after-ordinary-reports). Dedicated [workflow proposal and comparison work](docs/workflow-proposals.md) remains paused at M5.

## Maintaining this roadmap

Keep the next acceptance case here. For changes to executor discretion, test two legitimate approaches and one forbidden action. Preserve grants, evidence and work in flight. Commit and push each completed increment with its findings, limitations and next step. Put detailed results in [reviews](docs/reviews/) and implementation steps in [plans](docs/plans/).

The [earlier roadmap](https://github.com/RecursiveServitor/ServitorCLI/blob/c60ed5ec38e7deb745d5f044dbbbdfc55cfc9eae/ROADMAP.md) preserves the M1–M5 history, completed D–H experiments and per-milestone verification records. The [executor discretion audit](docs/reviews/executor-discretion-2026-12-13.md) explains the architectural decisions behind them.
