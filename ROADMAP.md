# ServitorCLI roadmap

15 December 2026 · [Operator intent](docs/telos.md) · [Default workflows](docs/telos-workflow.md) · [Operator guide](docs/servitor.md)

## Next up — a second Spec in the same project

**Can Setup adapt an existing workflow when the operator changes the objective?** The [basic usage acceptance case](docs/basic-usage.md#acceptance-case) calls for a second approved revision. The [scripted trial](tests/acceptance/duplicates.mjs) covered that path. Try it live with Sol in the existing DepartureCard project.

- [ ] Attach the first Spec to a new brief. Ask for a narrower screen and a changed timetable. Preserve the approved feedback loop and agree on the new constraints in revision 2.
- [ ] Check how Setup evaluates the installed workflow. It may reuse, adapt or replace it. Verify the revised output against the new requirements and feedback, including removal of obsolete departures.
- [ ] Compare both delivery records, artifacts and Run balances. The first version must remain retrievable with its original evidence and usage. Charge the amendment to its own Run.

Count planned participation separately from the technical interventions needed to keep execution moving.

## What works today

| Capability | Evidence |
| --- | --- |
| [Basic autonomous usage, U01–U18](docs/plans/basic-usage.md) | [Two scripted deliveries](docs/reviews/basic-usage-2026-12-15.md) exercised Setup, repair and Improvement. [Sol independently diagnosed a defect](docs/reviews/basic-usage-2026-12-15.md#independent-recovery-with-sol). |
| [Prototype feedback](docs/telos-workflow.md#ask-for-prototype-feedback) | The [live departure board trial](docs/reviews/live-prototype-feedback-2026-12-15.md) preserved an open review across a restart, rejected a stale selection and delivered the chosen revision byte for byte. |
| Live delivery with Sol | The [RangeFold repeat](docs/reviews/live-rangefold-2026-12-15.md#repeat-with-the-revised-starter) passed all six obligations after Spec approval. A clean archive passed 27 shipped tests and 127 independent cases. |
| [Run budgets and controls, R1–R5](docs/plans/budgeted-runs.md) | [Measured Runs](tests/measured-runs.t) enforce grants across launches. [Session replay](tests/codex-usage.t) checks incremental usage on resume. |
| Verification without writable scratch space | [Software delivery](workflows/software-delivery.json) carries the test run with the candidate. The [scripted trial](tests/acceptance/duplicates-provider.cjs) tests and repairs a failed submission, then checks the exact source in memory. |
| [Interrupted verification](docs/servitor.md#workflow-retry-and-recovery) | In a [controlled live Sol trial](docs/reviews/live-verification-deadline-2026-12-15.md), Servitor discarded a passing result at the deadline, recorded usage and verified the same commit in a fresh session. The [scripted test](tests/spec-delivery.t) covers missing usage. |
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
