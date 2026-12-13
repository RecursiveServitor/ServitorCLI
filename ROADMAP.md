# ServitorCLI architecture roadmap

13 December 2026 · Baseline `63141eb` · [Operator intent](docs/telos.md) · [Alignment audit](docs/reviews/telos-alignment-2026-12-13.md)

**Goal** — From a brief through delivery and subsequent evaluation, Servitor owns the next useful action. It resolves operational obstacles, keeps unrelated work moving and asks for a preference only when the available context cannot settle a real conflict between operator objectives.

**Current milestone** — M5. Next, test whether repeated failures and operator interruptions change the evaluator's recommendation across cases. M1–M4 are complete. This roadmap is the execution order for the alignment audit. Earlier plans describe individual mechanisms and retain their historical context.

## Where the implementation stands

- [Delivery](docs/actualization.md) checks structured counterevidence before a Git write (`89133d4`). The bundled workflow can recheck one disputed candidate with fresh tester and reviewer sessions (`63141eb`). A persistent contradiction blocks that admission.
- [Quiescence and reflection](docs/plans/quiescence-and-reflection.md) stages 1–5 provide subscriptions, assessments, authorized investigations and questions, bounded recovery of selected read-only visits and provider trials. The built-in reflection policy is advisory. Its repair grant retries a read-only visit. It conveys no permission to edit a candidate.
- A delivery receipt proves what landed. Passing the written criteria alone cannot establish that the operator's purpose was met. This matters before giving any successor workflow authority to change code.

## Execution order

| Order | Outcome | Depends on | Audit findings |
| --- | --- | --- | --- |
| M1 | Evaluate against the original brief and corrections | Existing admission and reflection history | 1, 3 |
| M2 | Distinguish an actionable gap from an unresolved preference | M1 | 1, 4 |
| M3 | Repair a confirmed defect and verify its replacement | M1, M2 and existing publication guard | 2, 5 |
| M4 | Recover or change strategy when work stalls | M2, M3 | 1, 5 |
| M5 | Evaluate and reuse a better workflow | M1–M4 and existing provider trials | 6 |

### M1 · Preserve intent through evaluation

**Completed 13 December 2026.** [Missed intent](tests/missed-intent.t), [approval history](tests/telos-intent.t) and [direct publication](tests/reflection.t) cover both cases. On Forge, 270 assertions passed across eight suites including interview, ordinary delivery, quiescence, follow-ups and strategy selection. The [qualitative review](docs/reviews/intent-reflection.md) records the judgment and its limits. Recognition rates for deployed providers remain unmeasured.

1. An interview correction changes the required behavior. Every approved criterion passes, yet the delivered result misses the correction. Show that the evaluator can cite the correction and exact delivered commit, record a gap and propose a focused check without rewriting the delivery receipt.
2. A later interview or revision changes the same requirement. Replay the first assessment and prove the later answer cannot leak into it. Include a spec with no interview and report the unavailable context without inventing intent.

Trace admission → approval → proposal → brief and answers. Resolve the relevant history at the approval boundary in Telos. Preserve authorship, ordering and stable references. Extend [reflection inputs](lib/Reflection.pm) and the bundled evaluator instructions with that evidence. Use the same identity for the same inputs after restart. Keep inquiry and mutation separate.

**Exit** — Both cases pass. The assessment identifies the objective, evidence, uncertainty and next action. Repeated idle steps on identical facts do not duplicate that action. Scripted tests establish what evidence reaches the evaluator. Record a separate qualitative evaluation of whether a model recognizes the missed purpose, including any unavailable provider.

### M2 · Decide when to involve the operator

**Completed 13 December 2026.** On Forge, 559 assertions passed across 15 suites. Scripted providers exercised [investigation](tests/verification-investigate.t), [inference from a correction](tests/verification-infer.t), [a scoped question](tests/verification-tradeoff.t) and [unavailable authority](tests/verification-limit.t). [Verification diagnosis](docs/actualization.md#when-verification-finds-a-problem) retains one automatic check and one preference question per Work candidate across restarts. The tests establish routing and authority boundaries. Real-world classification still depends on provider judgment. Standalone revision-two definitions and existing pinned batches retain their policy.

**Acceptance cases.** In [verification decisions](tests/verification-decisions.t), simulate an unavailable test dependency with an authorized alternative. Expect investigation and no operator question. Pair it with a real choice between two requested outcomes where the interview gives no precedence. Expect one scoped question, even across restart. Add an earlier correction that settles the same choice and expect the workflow to proceed with a recorded inference instead.

Use the M1 evidence in the interview, verification and reflection policies. Record the provisional choice, consequences and evidence that would change it. Route technical obstacles to investigation or recovery. Report missing authority with the operation it prevents. Preserve explicit approval and permission boundaries.

**Exit** — In [verification decisions](tests/verification-decisions.t) and [reflection follow-ups](tests/reflection-followup.t), an inferable choice proceeds with a stated assumption. A genuine tradeoff produces one question explaining what each option sacrifices. Only the affected commitment waits. An unrelated item completes. Restart does not ask twice. A missing grant never becomes a preference question.

### M3 · Repair a confirmed defect

**Completed 13 December 2026.** [Opt-in repair](docs/actualization.md#repairing-a-confirmed-integration-defect) creates one successor Work item for a reproducible mismatch. On Forge, 564 assertions passed across 17 suites. [Restart tests](tests/repair-success.t) interrupted Work creation after its commit and Git publication before its receipt. [Confirmation](tests/repair-confirmed.t), [repeat failure](tests/repair-repeat.t), [revocation](tests/repair-revoke.t), [moved target](tests/repair-moved.t) and [no grant](tests/repair-ungranted.t) cover the boundaries. Scripted providers ran a real consumer against exported Git commits. The controller checks evidence consistency and relies on providers to run and report the checks honestly.

**Acceptance case.** Extend [the delivery fixture](tests/intent-delivery.t) so each child passes its own check but the assembled consumer produces the wrong output. Run the consumer against the exact combined commit and preserve the failing command, expected result and observed result before introducing repair. Keep the existing contradictory-report case separate. Conflicting testimony alone warrants investigation. A reproducible failure within the approved objective can justify implementation work.

1. Preserve the failed candidate, original report, counterexample, affected obligations, approval, target base and attempt lineage. Let a workflow with explicit implementation authority create one successor Work item. Reuse normal workspace and checkpoint handling.
2. Require a distinct candidate, a passing regression check and fresh combined verification and review. Bind every receipt to its actual candidate. Check the current approval, target, permissions and reservation before publishing. Preserve the original failure history.
3. Start with one repair attempt per failed candidate lineage. A repeated failure, unchanged output or revoked grant records a specific limit and leaves unrelated work eligible. A new commit ID alone must not reset the budget.

**Exit** — Demonstrate failure → repair → verified delivery without an operator question. Interrupt after successor creation and after the Git write. Each replay yields one successor and one publication. A moved target, withdrawn permission, unresolved counterexample or stale review prevents a fresh write. Keep [recheck](tests/resolved-delivery.t), [persistent failure](tests/contradictory-delivery.t) and [legacy fallback](tests/legacy-dispute.t) passing for workflows without repair authority.

### M4 · Recover without repeating uncertain effects

**Completed 13 December 2026.** [Effect recovery](tests/effect-recovery.t) demonstrates one adapter invocation of `apply` and one write across restarts, a lost acknowledgement, an unavailable destination and a stale absence. Three delayed observations can recover the receipt automatically. Exhaustion retains the reservation. An explicit Retry checks once. A crash immediately before invocation can therefore leave a genuinely absent result parked.

[Strategy tests](tests/reflection-strategy.t) show independent work finishing before a read-only retry and before a change of provider on recurrence. [Scheduling tests](tests/controller-schedule.t) show due receipt checks taking precedence over ready work. Keep reflection at quiescence. Revisit a separate trigger if continuously busy projects need bounded time to strategy change. See [recovery](docs/plans/workflow-recovery.md). On Forge, 453 tests passed across 13 suites including targeted reruns. Providers and the external destination were scripted. The outage fixture advanced persisted deadlines directly.

**Exit** — A transient failure recovers, a repeated cause changes strategy within budget, and a lost acknowledgement causes no duplicate write. Independent work progresses in all three cases. Unchanged evidence creates no retry loop. Extend [effect recovery](tests/effect-recovery.t) and [strategy tests](tests/reflection-strategy.t).

### M5 · Make improvement reusable and reversible

**First increment · 13 December 2026.** [Paired replay](lib/WorkflowReplay.pm) gives a trusted runner separate copies of one case and its grants. A separate evaluator receives both results. The returned JSON-compatible receipt includes the case, policies, runner, results, evaluator and assessment. The pair digest identifies what was compared independently of who evaluated it. [Tests](tests/workflow-replay.t) demonstrate opposite judgments on identical facts. The engine assigns no meaning to a check name, a score or a verdict.

[Delivery replay](tests/DeliveryReplay.pm) uses the [confirmed defect fixture](tests/repair-confirmed.t). The reviewer approves a commit whose consumer prints `wrong`. The independent recheck establishes the consequence. Trusting approval alone would let that commit through. Reading the consumer result directly catches the defect in one check. Both alternatives accept the repaired commit. The same shortcut can look attractive on the repaired case alone. Compare across cases before adopting anything.

**Verification.** On Forge, 155 assertions passed across five suites covering workflow replay, confirmed repair, contradictory delivery, obligation evidence and reflection strategy. The delivery fixtures ran scripted providers and a real consumer in temporary Git repositories.

**Limits.** This replays the decision after review using scripted policies, including the production observation check. It measures checks executed. It does not measure elapsed time, run arbitrary successor workflows, persist receipts or change project defaults. JSON copies isolate data only. Callbacks are trusted and responsible for external isolation. The existing publication guard remains in force.

**Preference replay · 13 December 2026.** [The fixture](tests/PreferenceReplay.pm) captures the actual diagnosis input in [the unresolved tradeoff](tests/verification-tradeoff.t) and [the corrected interview](tests/verification-infer.t). It compares the baseline with five alternatives. Choosing brevity silently loses detail. A prior operator correction makes that loss acceptable when the two objectives conflict. Asking again then costs an interruption. In the unresolved case the same question is justified and unrelated work finishes. Replaying after the operator chooses brevity returns identical receipts for the earlier decision.

The scripted evaluator prefers a short summary with separate diagnostics in both histories. This example assumes a separate channel is available. The tested project uses read-only diagnosis. It never deploys that proposed output change. The real workflow supplies the interview, failure report, diagnosed commit, routing and independent completion. Alternative behaviors and the evaluator's knowledge of precedence are fixture inputs. These tests do not measure model judgment.

[Replay](lib/WorkflowReplay.pm) freezes the proposal set before execution and shares one baseline observation across alternatives. Each evaluator invocation gets an independent pair. The project still owns the criteria for comparing them.

**Verification.** On Forge, 253 assertions passed across workflow replay, verification tradeoff, verification inference, confirmed repair and obligation evidence.

**Missed intent · 13 December 2026.** [The delivery fixture](tests/missed-intent.t) passes every approved criterion. The operator also requested `usage.txt`. [The replay](tests/IntentReplay.pm) uses the first reflection's facts, approved criteria and investigation grant. It records a decision from the written criteria alone and two read-only checks of the delivered commit. The later investigation confirms the file was missing. The scripted evaluator rejects closing the objective and finds that the tree and archive checks both identified the gap on this commit.

[Export controls](tests/intent-replay.t) test the same methods when the file is tracked. An archive can omit it under `export-ignore`. Treating that omission as proof of absence from the repository now loses the comparison. Finding the path still leaves documentation quality open. The fixture evaluates the repository contents, so an objective about a distributed archive would need a different judgment.

[Capture and assessment](lib/WorkflowReplay.pm) can run separately. The test restores a JSON capture after the branch moves and another interview drops the requirement. The same evaluator and evidence reproduce the original judgments without executing the policies again. A digest detects accidental changes. The test uses temporary storage and trusted callbacks. Durable project history and evaluation by a deployed model remain open.

**Verification.** On Forge, 233 assertions passed across missed intent, the export controls, workflow replay, confirmed repair and the verification tradeoff.

**Repair replay · 13 December 2026.** [The fixture](tests/RepairReplay.pm) replays decisions around one recorded repair submission. It preserves the failure report, the repair grant digest and target, and the authority and tip observed before publication. The alternatives propose actions only. The original controller supplies the actual delivery outcome.

- [No grant](tests/repair-ungranted.t) rules out starting repair. [Revocation](tests/repair-revoke.t) and [target movement](tests/repair-moved.t) prevent publication even when the replacement consumer produces the expected output.
- [Repeated failure](tests/repair-repeat.t) exposes a shortcut that would publish a changed descendant with the same unresolved defect. An independent export reproduces both the original and the replacement behavior.
- [Confirmed repair](tests/repair-confirmed.t) and [recovery across interruptions](tests/repair-success.t) expose what stopping early would forgo. A separate strategy runs the consumer from a private Git index and keeps the fresh review and authority checks. It reaches the same decisions as the report-based strategy in these cases.

The scripted evaluator compares these decisions with observations from temporary Git repositories. The replay uses the recorded candidate. It does not generate competing edits or grant a new publication path. The delivery rules remain outside the replay engine.

**Verification.** On Forge, 292 assertions passed across eight suites. After adding direct verification, the three scenarios already running at the time (no grant, repeated failure and revocation) passed a separate rerun with 107 assertions.

**Lost acknowledgement · 13 December 2026.** [The controller test](tests/effect-recovery.t) supplies the original effect intent. [The replay](tests/EffectReplay.pm) gives each strategy a temporary destination, loses the first acknowledgement and exposes one observation at a time. Both outages start with an unavailable read followed by stale absence. The third read either recovers the receipt or exhausts the observation budget. The evaluator receives the call and write logs after capture.

- Bounded observation leaves one write and lets independent work proceed. Parking immediately misses an obtainable receipt when reads recover. Waiting globally delays independent work.
- Repeating the operation after stale absence returns a matching receipt on both simulated destinations. One records two writes. The other suppresses a duplicate with the same operation ID. On the latter, the scripted evaluator prefers retry during persistent read failure only when given the fixture's deduplication guarantee. Reassessing the same evidence without that guarantee leaves the strategy unproven.

The comparison uses the real adapter invocation and receipt matching code with scripted decisions and local files. The independent action is represented by a separate receipt in replay and a completed workflow in the controller test. The live controller still observes uncertain writes without repeating them. These fixtures finish M1–M4 scenario coverage for M5. Project evaluation and adoption remain open.

**Verification.** On Forge, 308 assertions passed across eight suites covering effect recovery, workflow replay, publication, scheduling, reflection strategy, workflow recovery, intent replay and recovery disposition.

**Durable proposals · 13 December 2026.** [The CLI](docs/workflow-proposals.md) links a proposal to an ordinary Work revision and its source Spec. [Submission](lib/WorkflowProposal.pm) retains the motivation, expected benefit, named cases and declared grants. It uses [static workflow validation](lib/WorkflowCheck.pm) for the current selection, candidate and evaluator, including their children. A project-scoped operation ID identifies a single committed snapshot. Retrying an identical request reads the original receipt before resolving mutable sources. A conflicting request fails.

[The interruption fixture](tests/workflow-proposal.t) kills the submitting process after commit and before the reply. A revised Work, edited live selection and removed candidate, evaluator and executor files leave the receipt unchanged. Concurrent identical requests converge. Recording the proposal does not activate the workflow or authorize execution. Executable digests identify content but do not preserve binaries or remote provider behavior.

**Verification.** On Forge, 349 assertions passed across nine suites including proposal recovery, migration from controller schema 9 to 10, workflow checking, project selection, replay, Telos, strategy selection and recovery.

**Local execution and recovery · 13 December 2026.** [The comparison runner](lib/WorkflowComparison.pm) binds a case and a Git commit to the proposal digest with an explicit local grant. It verifies both sides before dispatch and rechecks the grant before each visit. Local executors receive private checkouts and state inside separate Bubblewrap environments. The runner uses the workflow CLI for transitions and shares [visit reference resolution](lib/WorkflowDispatch.pm) with the controller. It retains a combined replay capture under the project, proposal operation and case.

[The integration test](tests/workflow-comparison.t) writes identical paths on each side and reads them in a second visit. It tests changed executor bytes, unavailable isolation, a missing grant, project separation and a lost reply after commit. A retry returns the saved evidence with the grant and executors removed and the active selection changed. Interruption before the combined commit can require repeating both isolated runs.

**Verification.** On Forge, 465 assertions passed across 12 suites, including schema migration to 11. The integration run used a temporary Debian Bubblewrap package. [Execution requirements and limits](docs/workflow-proposals.md#run-a-local-comparison) include local executor stages only, no external effect adapters and no live Work handoffs. The runner records refs and transitions. It does not retain temporary trees or assess outcomes.

**Assessment of stored cases · 13 December 2026.** [The pinned evaluator](lib/WorkflowAssessment.pm) runs in an empty disposable workspace with a read-only evidence file. Its [separate grant](docs/workflow-proposals.md#assess-the-stored-cases) covers the proposal, assessment ID and every capture digest. A new named judgment preserves earlier assessments. The engine retains terminal state, refs, transitions and provenance. The evaluator supplies the recommendation and its meaning.

[The integration test](tests/workflow-comparison.t) compares two alternatives that each cut six executor visits to four across two cases. The scripted evaluator prefers the candidate that still detects mismatched input. It rejects the equally short alternative that reports success on both inputs. This measures visits in one fixture. Elapsed time, deployed model judgment and general applicability remain unmeasured.

The test removes both compared executors, revises the Work and changes the live selection before assessment. It then kills the CLI after commit and removes the evaluator and grant. Retrying recovers the original judgment. Fresh assessment requires new authority and cites identical evidence. No assessment activates a policy.

**Verification.** On Forge, 471 assertions passed across 12 suites, including the upgrade to schema 12, with a temporary Debian Bubblewrap package for the isolation tests.

**Remaining sequence**

1. **Broaden the evaluation.** Pair a recurring technical failure with an unresolved operator tradeoff and a correction that establishes precedence. Keep the candidate's apparent savings constant. Compare observed outcomes, repeated failures, cost and interruptions. Have the evaluator cite the cases that limit its recommendation. Show a replacement evaluator can reach a different conclusion from equivalent evidence without changing the engine. Keep the original assessment accessible.
2. **Adopt and roll back.** Apply a selection only under current project authority and against the expected predecessor. Test stale selection, withdrawn grants, project isolation, restart and rollback across an in-flight visit. Preserve earlier receipts and instance policies. Plan the next horizon before closing M5.

**Exit** — Demonstrate that the evaluation workflow detects a missed defect and a sacrificed preference, can prefer a genuinely better method, and can itself be replaced. Prove adoption and rollback without changing existing visits or widening grants.

## How to continue

1. Read the current milestone, linked audit findings and relevant implementation plan. Compare them with the branch and recent commits. Resume the first unmet acceptance case. A new operator instruction takes precedence.
2. Keep the current milestone, next case and verification evidence here in the same commit as the work. On completion, advance the pointer and record remaining limits. Commit and push each completed increment.
3. Fix a newly discovered prerequisite or regression in scope and explain the dependency. Queue unrelated findings below with evidence, impact and a proposed milestone. Change the order only when the goal, dependencies or evidence change. Record why.
4. At each milestone boundary, review the remaining sequence against the operator's intent. Before M5 closes, use the results to plan the next horizon. If no useful action remains, record why and what would reopen it.

## Deferred findings

No additional findings queued at this baseline. The open audit findings are mapped above.
