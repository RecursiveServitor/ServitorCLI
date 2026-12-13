# Who decides what Servitor does next?

13 December 2026 · Reviewed main at `370df77` · [Operator intent](../telos.md) · [Previous audit](telos-alignment-2026-12-13.md) · [Roadmap](../../ROADMAP.md)

**Finding.** We built useful ways to act autonomously, then gave parts of the controller responsibility for choosing those ways. The clearest symptom is that a project can replace a workflow definition and still have to imitate its predecessor's vocabulary, tactics or success criteria. This affects delivery, verification, reflection, recovery, presentation and improvement. Some restrictions are local to an optional tool. Those have a much lower cost than restrictions shared by every caller.

The previous audit asked whether Servitor could take the next useful action. Add a second question. **Can an authorized executor choose a materially different useful action without a Servitor release?** It should usually be able to do that even without authoring a new workflow. Reserve durable workflow changes for coordination, explicit commitments or methods worth reusing.

## Draw the boundary at the consequence

| Owner | Responsible for | Example |
| --- | --- | --- |
| Operator or delegated project authority | Purpose, permissions, binding obligations, resource ceilings and who may revise them | Only publish to this target after the agreed evidence exists |
| Executor | Interpret intent, choose means, look for counterexamples, judge sufficiency where delegated, change course and explain significant uncertainty | Reproduce an observed failure directly, choose a different probe or propose revising a costly check |
| Selected workflow or trusted project policy | Coordinate actors, supply defaults, specify required evidence and whose judgment counts for a particular action | Require an independent review for a release, allow exploratory work to end with observations |
| Core and trusted effect adapters | Preserve facts and identity, enforce the active contract, arbitrate concurrent writes and recover across interruption | Bind an approval to the actual subject, check current permission and expected target, record the receipt once |

Ask what would break if two competent executors disagreed. If both choices respect the same mandate, leave the choice open. If a disagreement could spend a grant twice, change somebody else's work or silently waive an obligation, enforce that boundary mechanically. A domain-specific Git check can live in trusted code. Moving a switch into JSON or a new interpreter can leave the same restriction intact.

**The faster workflow example.** Suppose the project requires evidence of a particular behavior. A direct observation might replace a long suite if the delegated evaluator accepts it under that contract. If the project expressly requires the suite, its omission leaves the release unauthorized. The executor can propose changing that requirement separately. If no such obligation exists, the evaluator can recommend the shortcut, reject it or request more evidence. Preserve the observed time and missing observations in every case. A comparative recommendation and authority to publish are separate decisions. Neither elapsed time nor a check name can establish intent.

## Findings in execution order

### 1. Starting work and detecting idle time

[Project selection](../../lib/ProjectWorkflows.pm#L102) already lets projects select artifacts and pin running definitions. [Subscription sources](../../lib/SubscriptionSources.pm#L10) cover Spec publication and project quiescence. Yet [the step loop](../../servitor#L1734) reconciles delivery specially, and [idle handling](../../servitor#L1698) gives reflection follow-ups a dedicated turn before quiet subscriptions. [Quiescence](../../lib/Quiescence.pm#L21) builds Telos and reflection facts and filters recovery rounds. That filter can hide an opportunity before an observer gets to judge it.

Keep the scheduler's knowledge of eligible work, pending effects, wakeups and deduplication. Retain protection against observers waking themselves indefinitely. Let selected observers decide which recorded facts deserve another look. Demonstrate a second observer on the existing trigger before extending subscription infrastructure. An idle project may be blocked, complete or waiting for information.

### 2. Verification and operator involvement

[VerificationDisposition](../../lib/VerificationDisposition.pm#L9) correctly obtains intent from the admission. It also removes both investigation and inference after either is used on a candidate and suppresses repeat tradeoff questions. [WorkflowResult](../../lib/WorkflowResult.pm#L14) selects specialized result handlers. These are real restrictions for callers opting into the disposition. A first investigation can uncover exactly the information needed for a subsequent inference.

Preserve the approved conversation, the answer to an existing question and actual spending limits. Let the executor investigate again, infer a reversible choice, or ask about a newly discovered conflict within its mandate. Keep a conservative preset. Missing permission remains a separate condition. A genuine unresolved tradeoff between operator objectives warrants an operator question. Mere uncertainty can be recorded alongside best-effort progress.

### 3. Delivery, review and repair

[Git publication](../../lib/WorkflowPublication.pm#L46) identifies test and review by their location in a particular transition history. The same code also checks candidate and Work identity. [Dispatch](../../lib/WorkflowDispatch.pm#L33) interprets named states and a dispute edge to force fresh sessions. [Repair](../../lib/Actualization.pm#L520) checks authority, target and defect provenance, then limits attempts to one and authors the successor instructions.

Keep the existing release guarantees for everyone selecting that policy. Separate how the policy identifies valid evidence from how a Git update is authorized and reconciled. A renamed stage must still establish the same authorized provenance. A matching label or an executor's assertion cannot substitute for it. Let the selected process require independence and the dispatcher enforce it. Where delegated, let the executor decide whether to repair, decompose, gather evidence or stop. A single authorized attempt stays a hard limit until the grant changes.

### 4. Recovery and repetition

[Recovery dispositions](../../lib/WorkflowRecovery.pm#L34), [controller instructions](../../servitor#L1024) and [receipt checks](../../servitor#L1285) cover different decisions. A retry of a known failed computation, a new approach to the same objective and a second external write with unknown prior outcome have different consequences.

Keep durable operation identity, bounded observation, live grant checks, pause and drain, and independent progress. The current observation delays are a reasonable operational default. Leave diagnosis and the next safe method to the executor. A lost acknowledgement must survive a change of strategy or workflow without turning into permission to repeat a write. Preserve the conservative pre-write crash behavior until the adapter can distinguish absence from uncertainty.

### 5. Reflection makes judgments before and after the executor

[Reflection](../../lib/Reflection.pm#L130) constrains proposal kinds. [Follow-up admission](../../lib/ReflectionFollowup.pm#L48) limits repair, replan and improve to recoverable subjects. Its reuse key for those operations combines subject, operation and grant. This can conflate a new method with a replay. [Provider trials](../../lib/ReflectionStrategy.pm#L79) count exact answers and select only a perfect, strictly better alternative. This is a legitimate benchmark with a specific objective.

Separate replay of a committed request from judgment that two investigations would be redundant. Keep duplicate delivery of one request harmless. Let an authorized workflow decide whether a materially different investigation is worthwhile under the remaining budget. A successful but expensive workflow is a valid improvement opportunity even when no failure qualifies for recovery.

### 6. M5 and project selection

The [proposal command](../../lib/WorkflowProposal.pm#L35) asks for Work, failure, benefit, cases and evaluator. [Comparison](../../lib/WorkflowComparison.pm#L81) supports a restricted local executor shape. The [bundled delivery workflow](../../workflows/telos-delivery.json#L63) uses providers and cannot run unchanged through that path. [Assessment](../../lib/WorkflowAssessment.pm#L39) binds case evidence and grants while leaving the verdict open. This optional tooling already supports conflicting judgments. The earlier reflection trial still has its own scoring rule. There is no single mandatory M5 loop.

Keep these tools available when their assumptions fit. Stop extending a dedicated improvement lifecycle until an ordinary workflow has tried to make a useful change. An executor may learn enough from one trace to propose a reversible edit. Another may need paired trials. Neither judgment grants permission to edit project configuration.

[Registry selection](../../lib/ProjectWorkflows.pm#L102) and [current delivery authorization](../../lib/Actualization.pm#L166) must be exercised together. A pinned instance can retain its historical policy while losing permission to act. Rollback means restoring an earlier selection for future starts under current authority. Past effects, evidence and spending remain. Test ordinary project edits first. Document any missing concurrency or recovery guarantee before adding a primitive.

### 7. Status and operator controls

[WorkflowStatus](../../lib/WorkflowStatus.pm#L6) reads terminality from a pinned revision but uses conventional state names to infer success. [Graph projection](../../lib/telos-graph#L164) and [web actions](../../web/server.mjs#L176) know particular domain paths. Unknown is an appropriate fallback when a workflow has supplied no disposition. Expose a declared outcome and available authorized actions when present. Keep lifecycle, satisfaction of intent and permission to proceed distinct. A display label cannot safely answer all three.

## Evidence and limits

Three read-only Perl probes at `370df77` exercised individual functions on Forge. These characterize coupling. They do not establish an end-to-end bypass.

| Probe | Change only this input | Observed |
| --- | --- | --- |
| `WorkflowPublication::evidence` with testing → reviewing → integrating, report and approved verdict for c | Rename reviewing to audit in both edges | Original accepted, renamed rejected. Control with the original names and a stale test candidate also rejected |
| `VerificationDisposition::context` with no admission, candidate c and one prior edge for c | Change the prior edge from investigate to inspect | Both infer and investigate disappear only for investigate. This synthetic history tests name sensitivity, not reachability in the preset |
| `WorkflowStatus::project` with terminal set | Change done to shipped | Both terminal. Outcome changes from succeeded to unknown. This probe concerns projection only |

**Regression baseline.** 521 assertions passed across 14 suites. Reproduce from the repository root in Bash.

```bash
prove -j 3 tests/{workflow-publication,verification-disposition,workflow-result,workflow-dispatch,workflow-composition,controller-schedule,recovery-disposition,workflow-replay,workflow-proposal,subscription-sources,git-publication,reflection-strategy,reflection-followup,effect-recovery}.t
```

This was a source review with targeted regressions. It did not exercise live providers, cross-project selection changes or a full comparison sandbox. Existing tests establish behavior, including behavior we may want to make optional. Project configuration alone cannot contain an executable sharing the controller's OS permissions. Assess the actual trust boundary before delegating edits to grants or trusted policy.

## Migration rule

Start with two legitimate methods under the same authority and one forbidden action. Run them through public entry points. Keep the existing method and its failure fixtures working. Trace the first place the alternative is refused or loses information. Change only that boundary. Keep historical visits, receipts and pending effects interpretable under their original revisions. If both methods already work safely, document the route and move on. New commands, configuration keys, event systems and decision languages each need evidence of a concrete missing capability.
