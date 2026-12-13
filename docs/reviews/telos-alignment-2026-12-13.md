# Architecture audit against the Servitor thesis

13 December 2026 · Forge · `47e02f023ea75bd39558b9bb53794a811c56701f`

[Current roadmap and execution order](../../ROADMAP.md) · [Operator intent](../telos.md) · [Earlier architecture review](architecture-2026-12-11.md) · [Domain ownership](../ownership.md)

## Judgment

**Servitor can complete a delivery while still knowing that the operator's problem is open. Who owns the next move?** The default workflow assigns responsibility to a delivery batch. Once that batch settles, the system can retain accurate evidence of a shortfall without scheduling anyone to act on it.

The most important missing capability is continued responsibility for the outcome across workflow boundaries. Assign that responsibility to a replaceable **reflection workflow**. Telos retains intent and evidence. The controller detects a scheduling condition and delivers an event. A project chooses what to do with it. The controller already offers useful guarantees for this design, including pinned inputs, conditional publication, independent recovery verification and durable receipts.

This review covers the bundled interview and approval-driven delivery path. A project can supply other policies. Findings about defaults are not limits on what an arbitrary executable can do. Priorities reflect impact on the interview goals. Proposed behavior below is design advice.

## Design revision · 13 December 2026

The findings below still describe the audited commit. The [implementation plan](../plans/quiescence-and-reflection.md) revises the proposed owner of the next move. Stages 1–5 now provide quiescence subscriptions and an opt-in reflection workflow. The publication check in finding 2 also runs when reflection is disabled.

Use project quiescence as the first trigger. An empty dispatch queue can coexist with running executors. Conversely, an open question or parked failure can leave the project quiescent even though the controller reports `waiting`. Detect whether anything is running or eligible after reconciliation. Deliver the event once per relevant state to each interested subscription. A reflection that finds nothing to do must be able to finish without waking itself.

Reflection compares outcomes with the original purpose, investigates uncertainty and chooses follow-up work. It may change its own strategy under delegated authority. It can leave an assumption visible without asking a question. Only an unresolved tradeoff between operator objectives warrants an alignment question. Other projects can subscribe maintenance or review workflows to the same event.

Quiescence is an opportunity to think, never evidence of satisfaction. A continuously busy project may never reach it. A later progress-based trigger could invoke the same workflow. Contradictions found before an external write still need a synchronous policy check. Reflection after delivery cannot undo publication.

## 1 · Critical — Delivery can end the pursuit of an unmet objective

The [delivery fixture](../../tests/intent-delivery.t) deliberately assigns both `outputs` and `usage` but reports only `outputs`. Lines 312–323 confirm integration, missing evidence for `usage`, a warning and a single batch. This is good evidence accounting. The warning has no owner.

[Actualization](../../lib/Actualization.pm) lines 491–529 assess the integrated commit and settle the admission as `delivered` even with remaining gaps. [The controller](../../servitor) lines 1587–1592 select queued and blocked admissions. The subscription reuses an existing batch (Actualization lines 540–543). The continuous single-spec path is separate (lines 610–625). Simply requeuing the same admission risks replaying the completed batch.

**Change.** Preserve the receipt. Give each outstanding objective a durable next disposition, such as a targeted check, a new approach, a pending preference, or a documented limit with a condition for reconsideration. Have the reflection workflow record that disposition against its input snapshot. Repeated idle steps must not create work. A one-time delivery request does not imply indefinite monitoring of unrelated future commits.

## 2 · Critical — Contradictory evidence can pass publication

**Reproduced on Forge at the audited commit.** In a disposable copy of [the fixture](../../tests/intent-delivery.t), I changed the mock tester's `outputs` observation at line 139 from `pass` to `fail` with detail `Counterexample for outputs`. The top-level success outcome and affirmative mock review were unchanged. The delivery branch advanced. The subsequent assessment said `unsatisfied`. Five more controller steps left the admission delivered, one batch and zero open decisions. This tests a contradictory provider response, not a defect in the fixture's generated files.

To reproduce the original behavior, use the audited commit. On current `main`, run `prove tests/contradictory-delivery.t tests/intent-delivery.t` to compare a disputed candidate with a delivery that leaves an obligation open.

The [combined tester prompt](../../workflows/telos-delivery.json) line 66 instructs the provider to fail on counterevidence. [Publication admission](../../lib/WorkflowPublication.pm) checks candidate, report, verdict and Work bindings. [ObligationEvidence](../../lib/ObligationEvidence.pm) originally interpreted observations only after publication. An accurate post-publication assessment comes too late to challenge that decision.

**Implemented since the audit.** The [regression test](../../tests/contradictory-delivery.t) combines pass and fail observations with a successful test outcome and affirmative review. Before updating the branch, Servitor checks the pinned report against the original admission manifest. A failure for an assigned criterion blocks the delivery and identifies the criterion. A previously landed write still reconciles. Missing evidence alone leaves a criterion open.

The bundled workflow now [rechecks the same candidate](../../tests/resolved-delivery.t) once in fresh tester and reviewer sessions. Each disputed ID needs explicit passing evidence. A second contradiction blocks the admission. Older pinned workflows without the return transition still block immediately.

**Implemented in M3.** A project can [authorize one repair](../actualization.md#repairing-a-confirmed-integration-defect) after a combined test reports a reproducible mismatch. The successor starts from the failed commit. Publication requires a changed descendant, passing regressions and fresh review. The [integration fixture](../../tests/repair-success.t) injects interruptions after Work creation and the Git update. A contradiction alone does not establish a conflict between operator preferences.

## 3 · High — The interview narrows purpose before the final judgment

[Interview policy](../../workflows/telos-interview.json) lines 18–52 retain conversation history and bind approval to a proposal. [Delivery admissions](../../lib/telos.sql) retain interview and approval identities. But the [delivery subscription](../../workflows/telos-delivery.json) lines 33–44 passes the spec and admission. Planning and review prompts at lines 57 and 76 focus on gaps, Work and the specification. There is no required comparison with the original purpose. A faithful implementation of an incomplete draft can therefore pass every assigned check.

**Implemented in M1.** [Reflection now receives citable interview turns](intent-reflection.md) bounded by the approval for each admitted delivery. A later revision cannot change that history. This supplies evidence for judgment. The existing approval and implementation policies still determine what can change.

**Original recommendation.** Resolve the admission back to the brief and relevant answers. Give an independent evaluator the original objective, subsequent corrections, candidate, evidence, and residual uncertainties. Ask what the result lets the operator do, what still frustrates that purpose and why. Preserve the distinction between an operator correction and a model inference. Propose new checks or a successor specification when the representation is wrong. Keep earlier decisions bound to their actual inputs.

**Test.** The brief asks for unattended operation. The approved criteria cover successful execution only. A forced provider outage leaves an operator-only retry. A passing happy path must still produce a finding about unattended recovery.

## 4 · High — Escalation follows workflow states rather than unresolved preferences

At the audited commit the interview asks when ambiguity changes observable behavior and always offers draft review. Verification-only failures offer fix, recheck or stop ([delivery policy](../../workflows/telos-delivery.json), lines 117–160). A broken test environment and a genuine product conflict can therefore both consume operator attention. Approval may also grant real publication authority. Removing every approval would silently widen that authority.

The scheduler already isolates some waiting. [WorkflowComposition](../../lib/WorkflowComposition.pm) lines 70–100 dispatch ready siblings. The [verification fixture](../../tests/intent-delivery.t) lines 258–277 demonstrates beta starting while alpha waits and gamma stays dependent. [WorkflowStatus](../../lib/WorkflowStatus.pm) lines 24–55 project obstruction and recovery. No equivalent durable record describes an uncertain interpretation that permits work.

**Implemented in M2.** [Verification diagnosis](../actualization.md#when-verification-finds-a-problem) now separates a technical check, a provisional inference, a preference conflict, an operational limit and a request for edit authority. The bundled interview and reflection prompts use the same distinction. The controller bounds repeated checks and questions. A model still has to judge whether a conflict is genuine. The fixtures exercise routing with scripted results.

**Original recommendation.** Record the uncertainty, supporting context, provisional choice, affected objectives and what would overturn it. Infer precedence from the broader intent first. Only request a preference when viable alternatives sacrifice different operator objectives and context cannot decide. Gate the smallest affected commitment. A permission request should name the unavailable authority. An operational limit should name what was tried and what could unblock it.

| Situation | Expected action |
| --- | --- |
| Output layout unspecified and easy to revise | Choose a consistent layout, record the assumption and continue. |
| A test runner fails to start | Diagnose or substitute a permitted runner. Preserve uncertainty about the test result. |
| Verification-only authority excludes edits | Recheck independently. Seek specific permission only if the necessary repair exceeds delegated authority. |
| Offline use and immediate global consistency conflict during a partition | Check prior priorities. If unresolved, explain the loss on each side and ask which behavior matters more. Continue unrelated work. |

## 5 · High — Recovery can diagnose a problem and still leave execution to the operator

[WorkflowRecovery](../../lib/WorkflowRecovery.pm) lines 59–101 separates findings from independent evidence. Keep that boundary. In [the controller](../../servitor) lines 1032–1059, a verified retry becomes `failed` with event `retry_verified`, while a permitted verified resume can restart immediately. [ControllerSchedule](../../lib/ControllerSchedule.pm) parks failed actions. At the batch level, combined test failure and review rejection lead to terminal `blocked` states (delivery lines 6–22), even though ordinary implementation children can loop through repair.

**Change.** Give an authorized recovery policy the next move. Retry a transient failure when independently safe. If the same cause recurs, change strategy or gather discriminating evidence. For an unknown external write, continue observation and independent work without duplicating the effect. Exhausting a retry budget establishes a limit on that tactic. It does not create an operator preference.

## 6 · High — Strategy can be configured, but learning has no owner

[ProjectWorkflows](../../lib/ProjectWorkflows.pm) lines 156–184 and 509–510 pin configured policies. [Actualization](../../lib/Actualization.pm) lines 310–343 admits a generated plan and lines 726–759 execute its manifest. This is meaningful autonomy within a strategy. I found no default loop that compares approaches, revises a workflow after repeated failure and evaluates whether that revision helped.

**Change.** Treat a strategy revision as ordinary Work. Record the failure pattern, proposed change, expected improvement and evaluation fixtures. Start a successor plan under the same purpose and delegated permissions, carrying forward only applicable evidence. Retain the old policy and receipts. Compare completion quality, repeat failures, cost and operator interruptions. Reject an apparent improvement that merely removes checks or suppresses questions. Make successful improvements reusable and reversible.

## Original recommended sequence

1. **Keep the prepublication fix independent.** Reject contradictory structured evidence before the disputed write. Missing evidence remains a separate case.
2. **Prove generic quiescence.** Have a simple subscriber finish without producing another wake-up. Exercise restarts, blocked visits, multiple subscribers and new work arriving during dispatch.
3. **Prove reflection against one unmet objective.** Extend the missing-`usage` case. Preserve the delivery receipt, initiate one focused check and compare the result with the original brief. A subsequent reflection should be able to conclude that no further work is justified.
4. **Exercise autonomous adaptation.** Recover from a transient failure, replace a repeatedly failing strategy, and isolate a genuine tradeoff. Require progress on unrelated work. Evaluate a successor reflection policy against these same cases before reusing it.

The [implementation plan](../plans/quiescence-and-reflection.md) describes the delivery order, interfaces and acceptance tests. It supersedes the earlier recommendation to put ongoing orchestration in Telos.

## Validation boundary

On Forge, 475 assertions passed across 12 existing suites. The separate modified fixture passed 35 assertions characterizing the audited behavior, including the contradictory publication. These tests use scripted providers and temporary repositories. They demonstrate routing, persistence and recovery behavior. They do not measure a model's ability to infer preferences or judge satisfaction.

Existing suites run with `prove -j 4` under `tests/` were `intent-delivery`, `workflow-recovery`, `telos-interview`, `verification-decisions`, `workflow-composition`, `obligation-evidence`, `recovery-disposition`, `project-workflows`, `controller-schedule`, `workflow-result`, `subscription-dispatch` and `delivery-admission` (all `.t`).
