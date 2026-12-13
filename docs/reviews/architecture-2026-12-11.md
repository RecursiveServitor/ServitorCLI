# ServitorCLI architecture audit

11 December 2026 · Forge · `56f54809310e7ef14761363c8d900e168bb4c88d`

This review follows the [December 9 review](architecture-2026-12-09.md) and the [domain contract](../ownership.md). All line references describe the audited commit. The subscription defect was reproduced with the real dispatcher and intercepted database writes. The other findings come from source and transition analysis. No throughput benchmarks or full integration run formed part of the audit.

## Implementation checkpoint · 13 December 2026

The findings below describe the original snapshot. Subsequent changes on Forge address each area to the extent recorded here.

| Finding | Change | Remaining boundary |
| --- | --- | --- |
| 1. Controller | `c02c25e` isolates scheduling and rechecks visits before preparation. [WorkflowResult](../../lib/WorkflowResult.pm) now interprets proposals and builds decision evidence. | The loop still gathers recovery evidence, launches investigations and commits recovery operations. |
| 2. Composition | `d471a29` extracts [workflow composition](../workflow-composition.md) and exercises a language-comprehension fixture. | A Perl adapter still supplies domain-specific operations. |
| 3. State semantics | `d39f693` uses pinned terminality and separates outcome, obstruction and recovery. | Outcome conventions still depend on the workflow. |
| 4. Subscriptions | `2bf3be0` preserves preparation dispositions and replay identity. | Historical receipts can only be repaired from surviving evidence. |
| 5. Negative verification | `604efc3` adds candidate-bound decisions for a fix, recheck or stop. | Existing definitions stay pinned. |
| 6. Resource admission | `5356292` shares slot and resource checks. [State-machine tests](state-machines-2026-12-13.md) cover interleavings and exposed a separate queue token reuse bug. | The bounded model assumes serialized controller steps. |
| 7. Satisfaction | `06b2dd9` requires explicit observations for new automatic assessments. | Prior assessments remain intact. |
| 8. Compensation | `1453c50` moves atomic restoration and exact replay into Workflow. | Telos admission and controller receipts still commit separately. |
| 9. Cost | `a109334` batches reads and records [benchmarks](reconciliation-2026-12-13.md). | Sustained throughput remains unmeasured. |

[Result interpretation tests](../../tests/workflow-result.t) cover a renamed interview, malformed proposals, retry under a pinned policy, and recovered evidence. A delivery review now requires draft and criteria from the same transition. Older project copies need the [policy binding](../servitor.md#interpreting-results) to reject malformed proposals before advancing.

[WorkflowDispatch](../../lib/WorkflowDispatch.pm) selects the provider, candidate verification requirement, publication base and first workspace inputs. Dispatch and retry share the stage-to-provider mapping. Legacy batches reuse their observed history. Legacy children read their batch history directly. Project copies and admitted deliveries keep their pinned provider selection. The controller still commits new workspace bindings alongside the action and leaves existing task workspaces intact.

[Dispatch tests](../../tests/workflow-dispatch.t) distinguish the planning snapshot used for publication, the current base used by delivery work, and the initial base used by standalone implementation. They also cover missing project checkpoints and provider overrides.

[ExecutionResult](../../lib/ExecutionResult.pm) now derives the executor contract from the transition requirements and checks submitted and recovered results. [Contract tests](../../tests/executor-contract.t) distinguish the checkpoint-supplied candidate from references the executor must return. [Dispatch](../../lib/WorkflowDispatch.pm) selects the newest eligible session in one pass. Automatic continuation now checks the actual provider even without roles, skips verifier-supplied results and clears the previous attempt binding when a retry changes provider. Explicit scheduler continuation is unchanged.

[WorkflowPublication](../../lib/WorkflowPublication.pm) builds effect requests, selects publication evidence and checks receipt requirements before reservation. [A local adapter regression](../../tests/effect-recovery.t) reproduced a destination write followed by an unsatisfiable transition. Preparation now blocks that configuration. An older pending action observes the destination before checking whether a new write is permitted. [Publication tests](../../tests/workflow-publication.t) cover candidate changes, Work revisions, planning snapshots and retry evidence.

[GitPublication](../../lib/GitPublication.pm) shares observation, fast-forward eligibility and receipt construction between execution and recovery. The controller acts on explicit states instead of matching exception text. Previously a failed ancestry command could look like negative evidence and either release the reservation or authorize a retry. [Git publication tests](../../tests/git-publication.t) cover failed observations, concurrent movement and a lost acknowledgement after a successful conditional update.

[WorkflowRecovery](../../lib/WorkflowRecovery.pm) decides how to act on a finding and independent evidence. The controller performs the selected operation. Previously the investigator and verifier could agree on a newer workspace revision and resume it even when the failed attempt recorded a different checkpoint. Resume now requires the original revision on an open, unowned task workspace. [Recovery disposition tests](../../tests/recovery-disposition.t) cover stale revisions, unsettled attempts, verifier disagreements, destination observations and reserved decisions.

[WorkflowDispatch](../../lib/WorkflowDispatch.pm) plans retirement using the outgoing queue token and execution identity, then clears launch-specific state for retry, verified resume and reassignment. The previous workspace revision now belongs to attempt history. A verified checkpoint is carried separately as an opening requirement. Reassignment drops stale retry tokens while preserving the claim and execution. [Replacement tests](../../tests/attempt-replacement.t) cover those distinctions and effect identity. [Interrupted delivery retry](../../tests/actualization.t) checks that the original failure reason and checkpoint survive replay.

[LaunchEligibility](../../lib/LaunchEligibility.pm) checks ordinary local and scheduled launches against the current visit, claim and controller action. The action and task workspace share a single SQLite read. Recovery runs check their own investigation identity. [Delayed launch tests](../../tests/servitor-schedule.t) reproduced two cases where a valid queue token outlived permission to enter. The old guard accepted the launch after the workspace owner changed and while the controller was reassigning the action.

These reads span independent stores. They catch changes visible at entry and cannot revoke a running process. Next, trace the interval between the last check and process start, including how cancellation and workspace draining interact with the writer lock.

## Assessment

Preserve the domain model. The main risk is that decisions about the same facts are spread across the controller, delivery implementation, recovery code, and graph projections. The December 9 review identified composition as the principal gap. Subscriptions, child materialization, dependencies, and combined verification now provide a working example from which to extract a reusable composition engine.

| Concept | Meaning |
| --- | --- |
| Specification | Admitted intent at a revision |
| Obligation | What must be established |
| Work | Instructions and criteria for a task |
| Workflow and visit | A procedure and one occurrence of a state |
| Action | The controller's reconciliation of a visit |
| Queue entry | A dispatchable unit with a claim |
| Run and attempt | Execution history, including actual provider |
| Workspace | Mutable working state belonging to a task |
| Candidate | Immutable proposed result |
| Decision | Judgment about a particular subject |
| Effect | Operation on the external world |

Task-owned workspaces make executor replacement feasible. Evidence bound to immutable subjects limits what a passing test establishes. Stable operation identities allow recovery to check what already happened. Keep these properties, SQLite, Linux, the independent CLI components, and the provider adapters.

## 1. Controller responsibilities — high

The 1,935-line `servitor` executable owns policy validation, provider selection, workspace lifecycle, scheduling, recovery, publication, and domain interpretation. In particular, lines 489–518 select delivery-specific provider and candidate behavior, 575–605 choose workspace initialization, and 1638–1646 interpret interview proposals. Adding a workflow family can require changes to the common controller.

Constrain the controller to observing state, selecting eligible operations, recording intent, executing or reconciling operations, and recording observations. Register domain-specific operations behind that boundary. A research workflow should be able to supply a new interpretation of results without changing the execution loop.

## 2. Composition is embedded in delivery — high

Publication subscriptions are general. A renamed delivery artifact still relies on privileged semantics. `lib/Actualization.pm:86–93` recognizes definitions or delivery roles, 147–176 checks authorization, 187–204 combines Git candidates, 290–339 validates plans, 380–430 handles retries, 458–503 interprets status and satisfaction, 522–562 prepares subscriptions, and 623–754 drives child lifecycles.

| Delivery implementation | Reusable operation |
| --- | --- |
| Planning result and manifest | Propose and admit a decomposition |
| Materialization | Instantiate children with stable identities |
| Requires, resources, parallel limit | Admit eligible children |
| Integrated commit | Bind a child result |
| Combine candidates | Aggregate results using project policy |
| Combined verification | Evaluate the aggregate |
| Obligation assessment | Interpret evidence in the domain |

Extract child identity, dependency satisfaction, admission, and joining first. Leave merge strategy and judgments with the project. Test the boundary with an independent domain such as multiple models interpreting a Favn example followed by a synthesis of their observations. That exercise needs fan-out and aggregation without any Git integration.

## 3. State semantics have multiple owners — high

The delivery artifact declares `blocked` terminal for a batch and nonterminal for a child. `lib/Actualization.pm:341–344` treats both as terminal, then line 712 explicitly keeps waiting for blocked children. The graph derives blockage in `lib/telos-graph:337–401`. The client classifies state again in `web/public/app.js:574–644`.

Represent lifecycle, progress, outcome, obstruction, recovery availability, and semantic role independently. Derive terminality from the pinned workflow definition. A specification may be current with unresolved obligations. A task may remain open after an execution fails. Give the UI these facts so visibility filters can operate without inferring domain semantics from state names.

## 4. Subscription dispositions can be overwritten — high, reproduced

In `lib/ProjectWorkflows.pm:461–500`, a Perl return inside block eval exits that block. The dispatcher interprets its result as start success or failure. Probes supplied preparation results and intercepted the ensuing SQL.

| Preparation | Intended result | Observed behavior |
| --- | --- | --- |
| Wait for delivery lane | Pending | Blocked |
| Skip without receipt | Ignored | Ignored then blocked |
| Existing instance | Started with original identity | Started then blocked |
| Skip with satisfaction receipt | Ignored and return receipt | Ignored then started with a spurious planning event |

The first terminal update clears detail. A subsequent blocked retry can then fail decoding NULL before entering the exception handler. Separate successful control flow from exceptions. Give wait, ignore, existing, start, and error distinct handling. Test durable rows and emitted events, including interruption and replay.

## 5. Negative verification has no automatic remediation — high, inferred

In `workflows/telos-delivery.json:109–118,141–164`, verification-only failures and rejections lead to a blocked child whose only outgoing edge is cancellation. `lib/DeliveryRetry.pm:16–23` requires executor error. The parent waits at `lib/Actualization.pm:712`. A successful investigation establishing an unmet requirement can therefore suspend delivery until intervention.

Distinguish inability to execute, inconclusive evidence, confirmed failure of a criterion, and satisfaction. Feed negative evidence into a planner or an explicit operator decision. Test a verify-only child that establishes a missing feature while other children remain eligible.

## 6. Resource and retry admission diverge — medium, possible collision

Normal admission checks capacity and exclusive resources in `lib/Actualization.pm:690–704`. Retry checks capacity in `servitor:1244–1252,1378–1379`. Ordinary unsettled attempts retain their resource claims. A legacy blocked child can leave the active set and later be restored through DeliveryRetry. A sibling may have acquired its resource meanwhile. No collision was reproduced.

Use one admission decision for dispatch, resume, retry, and reassignment. Test two children sharing a resource with spare worker capacity and a retry between release and reacquisition.

## 7. Satisfaction is coarser than evidence — medium

`lib/TelosObligations.pm:150–162` binds evidence to the exact source and obligation fingerprint and distinguishes stale from missing evidence. `lib/Actualization.pm:488–503` assesses obligations assigned to plan items after overall delivery succeeds, citing the workflow. A broad approval can therefore cover a criterion the report never addressed.

Record which observations justify each assessment, including the candidate and assessment policy. Allow many-to-many links and contradictory observations. Test a passing aggregate report that omits one assigned criterion. The operator should be able to trace every satisfaction claim to its supporting evidence.

## 8. Recovery duplicates execution responsibilities — medium

`lib/DeliveryRetry.pm:100–132` writes compensating visits directly to the workflow database. The guards and replay identity are valuable. Move the atomic compensation primitive behind the workflow engine while leaving selection of compensation with delivery policy. Route replacement attempts through ordinary admission, workspace handling, and observation, retaining the previous attempt and checkpoint.

## 9. Reconciliation cost — medium, unmeasured

`servitor:1738–1794` loads active actions, inspects visits through subprocesses, scans historical metadata, reconciles subscriptions and delivery, and examines cleanup under a project lock. One successful operation generally restarts this process. Measure before optimizing.

| Fixture | Measure |
| --- | --- |
| 10,000 completed visits | Idle step latency |
| 100 runnable children | Time to dispatch eligible work |
| 100 suspended actions | Cost of detecting no progress |
| 1,000 historical deliveries | Time to admit a new delivery |
| Interruptions between durable writes | Time and steps to converge |

[Forge measurements and follow-up changes, 13 December 2026](reconciliation-2026-12-13.md) cover these fixtures, including an interruption after queue submission.

## Recommended sequence

1. **P0** Fix subscription dispositions and define what follows negative verification.
2. **P1** Unify admission and establish explicit state semantics. Extract composition and progressively isolate decision logic.
3. **P2** Link assessments to observations, encapsulate workflow compensation, and establish benchmarks and state-machine property tests.

A useful target is `decide(snapshot) -> proposed operations`. Each proposal names its authority, observed inputs, preconditions, completion evidence, and recovery identity. Revalidate preconditions before committing intent. Start with one coherent observation per step and keep serialization until measurements justify changing it.

Test that exclusive resources never overlap, dependents require applicable predecessor results, replay preserves receipts, stale attempts cannot settle replacements, negative evidence cannot establish satisfaction, and cancellation cannot silently become success. These properties can be exercised independently of provider execution. A typed interpreter could eventually host decision functions without becoming a prerequisite for this refactoring.

[State-machine checks and queue fix, 13 December 2026](state-machines-2026-12-13.md) cover competing claims, stale completions, recovery admission and cancellation.
