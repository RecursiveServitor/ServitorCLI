# Quiescence trigger and reflection workflow

Stages 1–5 implemented · [Current roadmap](../../ROADMAP.md) · 13 December 2026 · baseline `2f40fa8`

[Servitor's purpose](../telos.md) · [Alignment audit](../reviews/telos-alignment-2026-12-13.md) · [Domain ownership](../ownership.md)

## Decision

When the project has no running or eligible work, give subscribed workflows a chance to act. Ship reflection as an ordinary, replaceable workflow. The core can run the same trigger for maintenance or a custom review without understanding their goals. No second controller, mandatory inference provider or new Telos polling loop.

The first useful result is a project that delivers a candidate, notices that evidence for the usage message is missing, obtains it without operator intervention and then becomes quiet. The original delivery receipt never changes. A project with no subscription behaves as it does today.

## 1. Define the scheduling condition

| Condition | Meaning | V1 behavior |
| --- | --- | --- |
| No eligible work | No ordinary operation can advance now. A worker may still be running. | Necessary but insufficient. |
| Quiescent | No eligible operation and no execution or handoff in flight within the project. | Offer a durable event if the relevant state is new. |
| Stalled | Outstanding objectives have made no meaningful progress over an interval. Work can still be active. | Separate future trigger. No timer in v1. |

Scope is the controller's project key across checkouts. Include controller-managed local and scheduled attempts, recovery, pending launches, workspace writers, delivery, composer, subscription starts and effects. Unrelated standalone jobs outside the project controller are outside v1. Quiescence says nothing about whether an objective is met.

Add a pure classifier to [ControllerSchedule](../../lib/ControllerSchedule.pm). Pass it explicit observations and return a disposition with reasons. Keep the existing CLI meanings of `idle` and `waiting`. Neither is a sufficient predicate. Today `decide` sets its waiting flag even for parked failures.

| Observation at the end of a pass | Result |
| --- | --- |
| Busy lock, paused, stopping, draining or drained | Suppress generation and new dispatch. Resume reassesses current state. |
| Failed observation, inconsistent reads, uncertain live runner or unknown writer ownership | Defer and expose the reason. Never infer quiet from a read failure. |
| Runnable visit, due retry that can advance, unconsumed normal event, ready composer command or pending reconciliation | Ordinary work wins. |
| Running provider, detached local process, launch awaiting receipt, active recovery, effect in progress or writer draining | Defer, even if the queue is empty. |
| Only parked failures, unmet dependencies with no runnable prerequisite, pending operator answers or exhausted alternatives | Eligible for reflection. Include the obstruction and scope in the snapshot. |
| Only a future backoff remains | Eligible once for that stable obstruction. Preserve its scheduled retry. Reflection must not bypass backoff or duplicate the attempt. |
| Empty project, no purpose or substantive activity yet | No initial event. Allow first assessment when a configured project already contains substantive work. |

A known unresolved external outcome is useful input once no writer can still act. Reflection may seek observations and pursue unrelated work. Existing reservations and recovery rules continue to govern the disputed effect.

**Controller integration.** In [servitor](../../servitor) `step`, offer quiescence immediately before the final fallback, after the error checks, cleanup, due retries, preparations, subscription reconciliation, delivery and immediate actions. A pass that committed a change ends first. Account for silent writes such as ignored subscription receipts and cursor advances. Return explicit progress from those paths or reread their heads before emitting. Reuse runner probes from drain where applicable. A parked row alone cannot prove its runner has exited. Skip extra probes and snapshot construction entirely without subscribers. Keep one durable operation per step and the existing sleep on quiet polls.

## 2. Make the event replayable without creating a loop

Use this subscription in a selected workflow artifact.

```json
{
  "subscriptions": [{
    "id": "reflect",
    "event": "project.quiescent",
    "version": 1,
    "require": ["snapshot"],
    "inputs": {"snapshot": "snapshot", "basis": "digest"}
  }]
}
```

The envelope carries `id`, project-local `sequence`, `type`, `version`, `snapshot` (an immutable reference) and `digest`. Use a versioned canonical encoding and SHA-256. Store the snapshot with the event. Pass references through normal workflow inputs. Never reconstruct the original input by reading today's mutable heads.

**Separate activity from material change.** A reflection run counts as running. Its launch, retries, logs, status transitions, assessment of its own run and completion do not by themselves change the next input digest. Record trigger ancestry on instances and derived operations. Keep two views:

- The scheduler sees all activity, including work generated by subscribers.
- The material projection includes ordinary project inputs, decisions and relevant outcomes. It excludes trigger bookkeeping for **all** quiescence subscribers so two observers cannot wake each other.

Start with stable, sorted references to current intent and clarification revisions, approved scope, ordinary workflow outcomes and unresolved blockers, Work and obligation fingerprints, applicable evidence, relevant target commits, operator responses and authorized policy changes. Scope targets to active objectives. Exclude timestamps, poll counts, retry deadlines, row ordering, run UUID churn and unrelated branch changes. Include new independent evidence even when its verdict is unchanged. An unanswered question created by reflection is recorded for deduplication but does not wake its author. Its answer does.

Use a neutral projection interface for domain contributions. Telos supplies versioned references and evidence. The scheduler never parses acceptance criteria. Persist prior reflection rationale for the next assessment without treating each new rationale as a material change. A derived check can wake reflection through a genuinely new observation, changed candidate or stable new blocker. Repeated equivalent attempts and paraphrases cannot. Compare normalized subject, evidence source, strategy and failure class, not model prose.

**Delivery identity.** Persist at most one logical delivery per project, selection, subscription ID, pinned subscription digest and material digest. Use that identity for deterministic event/instance binding across retries. A return to an identical snapshot reuses its disposition. A new operator instruction or explicit reassessment request carries a new durable input identity. Changing a subscriber's policy permits a fresh assessment by that subscriber alone. Enabling one on an already quiet project offers the current snapshot once, without replaying prior history.

## 3. Extend the existing dispatcher

[ProjectWorkflows](../../lib/ProjectWorkflows.pm) currently validates only `telos.spec.published`. Its activation frontier and event reader both use Telos publication sequences. Avoid sharing a numeric cursor across those sources.

1. Introduce a source registry keyed by event and version. Move field validation, frontier lookup and event reads for publications behind it unchanged. Pin the source with each subscription. Close the old source at its own frontier when changing type. Keep compatibility replay restricted to its original publication source.
2. Add a versioned migration from controller schema 7 in [servitor.sql](../../lib/servitor.sql) and update initialization in `servitor`. Support fresh installation and upgrade without replaying the existing composer column additions. Preserve old subscriptions, cursors and receipts. Use project-scoped snapshot rows keyed by digest, event rows keyed by project and sequence, and a unique delivery binding as above. Reference existing receipt keys. Index pending work and inspect query plans.
3. Under the existing project step lock, collect heads, build a candidate snapshot and recheck the heads. Commit the snapshot, event and eligible subscriber bindings together in controller SQLite. Use the existing receipt and policy-pinning path for starts. A subscriber joining later can receive a new offer for the same snapshot. Existing bindings suppress duplicate delivery. Never create an empty event on every poll.
4. Give ordinary work priority over starting pending quiet subscribers. Recheck eligibility and basis before each start. A pending quiet receipt must not make its own start ineligible. Serialize subscribers in stable order for v1. If material inputs changed, mark unstarted offers obsolete using an ignored receipt with an inspectable reason. If only activity changed, defer. A subscriber failure retains its binding and uses ordinary recovery. It cannot manufacture a new event for itself or starve later subscribers.
5. On restart, reconcile a start already committed in Workflow **before** suppressing stale offers. Reuse the pinned definition, instance ID and operation identity. Recheck input versions and current project authority again before committing any proposed operation. There is no cross-database atomic snapshot. A stale analysis can remain historical but cannot launch obsolete work or settle newer intent.

Expose source, digest, snapshot, subscriber, receipt, launch and suppression reason through `project subscriptions` and event inspection. Keep empty polling cheap by comparing version markers before loading full histories. Invalidate those markers on relevant external changes, including target movement. Measure repeated quiet steps with and without subscribers.

## 4. Ship reflection as project policy

[Reflection](../../workflows/reflection.json) is selectable as `builtin:reflection` or copied under another name. Enable it explicitly through project configuration for the initial rollout. Resolve the evaluator through the project's provider configuration. Use the existing workflow definition, role, result contract, decision, recovery and effect mechanisms. A renamed copy must work without checks against the built-in name.

**Assess.** A read-only activity receives the basis and evidence references. Resolve the original brief, relevant corrections and priorities, spec and Work revisions, candidate and delivery receipts, observations and omissions, unresolved decisions, failed approaches and previous dispositions. Distinguish an operator statement from an inference. Ask what the operator can now do, which purpose remains unmet even if every criterion passed, what can be inferred and what would actually require a preference.

**Propose.** Return a versioned structured assessment with the basis digest, objective references, evidence references, rationale, provisional assumptions, reconsideration conditions and zero or more scoped proposals. Each proposal identifies its subject, operation, expected inputs, expected benefit and a stable deduplication key. The evaluator may recommend several independent responses in one assessment.

| Response | Required evidence and behavior |
| --- | --- |
| Rest | Explain sufficient satisfaction or a current limit and what could change the judgment. Keep unknown criteria visible. Never convert the assessment into fabricated test evidence. |
| Investigate | Name the gap and the observation that could resolve it. Start one authorized check against the pinned subject. |
| Repair or replan | Identify why the current approach failed and what changes. Use existing recovery for a retry or a successor workflow for a new strategy. Retain prior attempts and receipts. |
| Improve strategy | Propose a versioned workflow, role or provider change with evaluation cases. This can include the reflection workflow itself. Evaluate in isolation under current permissions before selecting the successor. |
| Ask | Identify competing operator objectives, options, consequences, prior context and why precedence cannot be inferred. Bind the question to the affected subject and deduplicate existing questions. Keep unrelated work moving. |

**Validate and act.** Use a policy-bound result interpreter in [WorkflowResult](../../lib/WorkflowResult.pm) to parse proposals. Resolve references against the snapshot, check applicability and reject unsupported operations. Bind proposed work to named, authorized project workflows or existing operations. A model output cannot grant a new permission, supply arbitrary executable code for immediate dispatch, overwrite approved intent, or turn an uncertain write into a retry. If access is missing, seek an authorized alternative and record the precise limitation separately from preference questions.

Persist accepted proposals and their individual application receipts. Derive operation IDs from the assessment identity and normalized proposal key. Apply one at a time through the ordinary controller. Recheck each proposal's dependencies and deduplicate already active work. A completed sibling proposal must not invalidate unrelated proposals merely by changing controller bookkeeping. Split independent questions into separate decision visits so one answer never gates the entire batch. If a preference changes, invalidate only dependent proposals. Resume from receipts after interruption.

**Finish.** Persist a disposition per objective with links to the original purpose, evidence, uncertainty, question or successor work, and the condition for reconsideration. Finish the reflection instance once its dispositions are durable. A follow-up owns its work and later contributes observations. The reflection workflow never waits for the project to become quiescent inside its own running activity.

**Bound non-progress.** Track attempted strategies per objective and relevant external basis across successive reflections. Suppress equivalent proposals even if their text or launch IDs differ. Apply project-configured limits on repeated approaches and inference spend. A new self-authored policy revision cannot reset its own budget. On exhaustion, park the affected tactic with evidence and a wake condition. Continue other objectives. Do not invent a tradeoff to justify asking the operator.

## 5. Implement in reviewable increments

| Order | Change | Exit condition |
| --- | --- | --- |
| 1 | Extract source-specific validation and cursors. Add schema upgrade tests. | Existing publication, renamed delivery, activation and replay suites pass unchanged on fresh and upgraded stores. |
| 2 | Implement the scheduling classifier and durable event source. Use a deterministic no-op subscriber. | One logical start across repeated steps, controller restart and crash cuts. No provider required for the classifier. |
| 3 | Add the reflection artifact, snapshot reader, typed proposal validation and disposition inspection. Initially record recommendations only. | A copied workflow reaches a reasoned rest. Uncertainty remains visible without an open decision. |
| 4 | Enable authorized investigation and scoped questions. | Missing `usage` evidence causes one check. Independent work continues during a genuine tradeoff. An answer reopens only affected work. |
| 5 | Enable recovery, successor planning and evaluated strategy changes. | A transient failure recovers, a repeated failure changes strategy, and an ineffective change cannot loop or silently weaken acceptance. |

The contradictory-report publication check in [audit finding 2](../reviews/telos-alignment-2026-12-13.md) now runs independently of reflection before a fresh Git publication. A failed assigned criterion blocks the write even after reviewer approval. The bundled workflow can [recheck a disputed candidate once](../actualization.md) before quiescence. A delivery subscription can separately [authorize one repair of a confirmed defect](../actualization.md#repairing-a-confirmed-integration-defect). Reflection's read-only retry grant does not authorize implementation. Keep the existing pre-write checks and reservations throughout rollout. Disabling a subscription stops new offers. Reconcile already started work under its pinned policy and current authority. Never discard an outstanding effect receipt.

### Progress on 13 December

Stage 1 is complete. [SubscriptionSources](../../lib/SubscriptionSources.pm) defines fields, preparers and cursor semantics for each event version. [Controller schema 8](../../lib/servitor-v8.sql) adds snapshots, events and subscriber bindings. The internal `offer_quiescence` operation records them with receipts in one transaction. [Source tests](../../tests/subscription-sources.t) cover upgrades, source changes, late subscribers, project isolation and interrupted writes.

Stage 2 now runs in the controller. After ordinary work has had its turn, [the classifier](../../lib/ControllerSchedule.pm) distinguishes parked work from active execution. [Quiescence](../../lib/Quiescence.pm) reads the project’s controller, Workflow and Telos state and relevant delivery targets. Snapshot version 1 holds sorted tuples in `facts` and Git commit IDs in `targets`. A recursive query excludes subscriber workflows and their children from ordinary visit history. Their activity still participates in scheduling.

An offer and each subsequent start take separate steps. Recheck active visits, material inputs and writer ownership before dispatch. Recover an already committed start using its pinned inputs even after the snapshot changes. Inspect `servitor project subscriptions` for the snapshot, digest and disposition. An obsolete unstarted offer is ignored with a reason.

[Controller integration tests](../../tests/quiescence.t) exercise two terminal subscribers, a late subscriber, pause, retirement, publication priority, a pending decision, a workspace writer, interruption after start and failure after policy pinning. Run `SERVITOR_QUIET_POLLS=200 prove tests/quiescence.t` for the extended restart check.

Limits for the next increment include full projection reads on quiet polls and a possible change after the final observation. A continuously busy project may never trigger. A missing target or uncertain runner defers dispatch. Stage 3 provides advisory reflection. [The evaluator contract](../../lib/Reflection.pm) resolves exact spec and Work revisions in one query and binds them to stable fact IDs. The last applied assessment is context only. Each accepted disposition includes its objective, evidence references, rationale, uncertainty, assumptions, reconsideration condition and recommendations. An empty proposal list records rest. An invalid assessment fails its visit and remains available for diagnosis. No proposal runs or creates a decision in this increment.

### Original intent in reflection

[TelosIntent](../../lib/TelosIntent.pm) resolves the exact project, spec revision and target from each delivery fact. The admission identifies the interview, approval operation and approved proposal digest. The approval transition must bind that digest. Only earlier turns are eligible. The delivered commit stays at index 4 of the delivery tuple even if the current branch moves.

- A spec fact links to the matching delivery through `content.intent.delivery`. A direct publication without an admission reports `status: unavailable`. Never infer what the operator said from an interpreter draft.
- On a delivery, `content.intent.turns` lists fact IDs in order. Resolve each in `data.reflection.facts` to read `content.sequence`, `kind`, `author` and `text`. Sequence zero is the brief. The bundled conversation uses `questions`, `answer`, `draft` and `changes`. Project workflow replies use the recorded operator decision text. Arbitrary custom reference names are outside this mapping.
- Cite a turn as evidence and the delivery as the objective when an approved criterion lost a requirement. Include only relevant turns in follow-up inputs. An investigation can establish the gap without editing the spec or revoking the delivery.

These are resolved inputs to an assessment. They do not add a transcript to every quiescence poll or cause a new wake-up by themselves. Earlier actions retain their recorded inputs. See [M1 evaluation](../reviews/intent-reflection.md).

### Enable and inspect reflection

Install an executable adapter named `reflection` under `.servitor/providers/` that honors `SERVITOR_READ_ONLY=1`. The provider receives project content, including pinned specifications, Work instructions and interview text from admitted deliveries. An authorized investigation can also receive interview turns cited in proposal inputs. Choose a provider authorized for that content. Add the selection to the existing `workflows` map in `.servitor/workflows.json`. A minimal registry looks like this.

```json
{"version":1,"workflows":{"review":"builtin:reflection"}}
```

Run `servitor workflow check review` to validate the selection. Use the ordinary controller. To choose another provider directly, copy the artifact into the project, edit the assessing stage's provider and select the relative path. The interpreter is selected by `reflection.v1`, independent of the workflow name.

| Command | What it shows |
| --- | --- |
| `servitor project followups` | Proposal, originating action, subject, workflow instance, start disposition and reason |
| `servitor project reflections` | Applied assessments with action, instance and snapshot references |
| `servitor project snapshot --ref snapshot:DIGEST` | Original project-scoped snapshot after digest verification |
| `servitor action show ACTION` | The provider's pinned fact map under `data.reflection.facts` and any validation failure |
| `servitor project subscriptions` | Offers, starts and stale receipts |

[The deterministic test](../../tests/reflection.t) uses a project adapter and a simulated evaluator. It checks the read-only request, advisory investigation, a renamed copy reaching rest, reference validation, snapshot integrity and project boundaries. It does not evaluate model judgment.

### Stage 4 — authorized follow-ups

The built-in selection stays advisory. To authorize work, copy [reflection.json](../../workflows/reflection.json) and select the copy. Add this field inside `policy.states.assessing`. Omit either permission to keep that operation advisory.

```json
"followups": {"investigate":"checker","ask":true}
```

Install the named provider and run `servitor workflow check` with the selection name. The provider must enforce read-only execution and be authorized to receive the supplied project data. The scheduler signals read-only execution. An arbitrary adapter can ignore the signal.

[Follow-up dispatch](../../lib/ReflectionFollowup.pm) writes proposal receipts with the assessment transition in [controller schema 9](../../lib/servitor-v9.sql). Earlier advisory assessments are never replayed as grants. The controller checks the current subscription digest and material state before starting an independent workflow and again before requesting a decision or dispatching a check. A committed workflow start survives a lost receipt. Removing a grant prevents a fresh launch. Work already dispatched and questions already shown retain their history.

- **Investigate.** The checker receives the subject, scoped inputs, requested observation and pinned targets. It returns `observed` with `source`, `report` and a verdict of `pass`, `fail` or `inconclusive`. A target-bound report must cite a pinned commit. The resulting observation informs the next assessment. Formal acceptance and the original delivery receipt stay unchanged.
- **Ask.** The evaluator identifies a conflict, explains why precedence cannot be inferred and supplies distinct choices with consequences. Each question uses the normal Workflow decision protocol. Its answer wakes reflection. Uncertainty alone creates no question. Whether the stated conflict is genuine still depends on evaluator judgment.
- **Reuse.** The controller compares objective, operation, provider or grant, sorted ordinary input IDs and relevant investigation targets. Restating a proposal under a new key does not repeat it. Checks with the same scope and provider share one start, even if the requested method changes. Stage 5 adds strategy selection for opted-in failed visits.

[Follow-up tests](../../tests/reflection-followup.t) cover a lost start receipt, an open question alongside a running check, repeated proposals, response replay and withdrawal after a queue claim. [Intent delivery](../../tests/intent-delivery.t) checks the omitted usage criterion against the delivered tree and links negative evidence to a repair recommendation. These fixtures exercise provider contracts with deterministic responses. Without further grants, repair, replanning and policy changes remain recommendations.

### Stage 5 — recovery and provider selection

[Strategy selection](../../lib/ReflectionStrategy.pm) is enabled at two levels. In the **original workflow**, opt a scheduled provider stage into recovery by setting its `recovery` field to the following object.

```json
{"read_only": true, "reflect": true}
```

In a **copy of reflection**, add the desired grants to `policy.states.assessing.followups`. Use adapter names available in the project and evaluation cases that measure the task. This classification example assumes both providers can answer exactly with `positive` or `negative`.

```json
{
  "repair": true,
  "replan": "fallback",
  "improve": {
    "candidate": "challenger",
    "cases": [
      {"input": "Classify the sentiment of 'loved it'.", "expected": "positive"},
      {"input": "Classify the sentiment of 'hated it'.", "expected": "negative"}
    ]
  }
}
```

Each grant is independent. Run `servitor workflow check` with each selected workflow name before enabling the controller. An unconditional fallback must differ from the trial candidate. The evaluator sees the available operations and a `recoverable` fact with the instance, visit, current provider, round, pinned policy digest and stage. It cannot supply an adapter, an answer key or a replacement transition contract.

| Recommendation | Controller behavior |
| --- | --- |
| Repair | Retry the same provider once after a settled failure with no earlier attempt. |
| Replan | Send the failure, proposed change and expected benefit as `successor_plan` to the configured fallback on the original visit. |
| Improve | Run the original provider and challenger on the same inputs in separate read-only workflow visits. Select the challenger only if it answers every case correctly and strictly outscores the original. |

The budget is one same-provider retry and one provider change per visit. A change consumes the remaining budget even when selected first. The controller commits the replacement launch ID, retry history, budget and proposal receipt together. It checks the current visit, policy, selected subscription and material state again before launch. The original outcome and evidence requirements remain in effect. Workspace writers, unsettled effects, publication and resumed sessions are excluded. Existing manual recovery remains available.

Inspect `servitor project followups` for the target instance, trial instance and selection reason. Use `servitor action list --instance ID` to inspect prior attempts. Ties, malformed answers, failed trials and partial improvements retain the original strategy. The trial disposition participates in the next assessment while duplicate proposals reuse the previous trial.

[Deterministic tests](../../tests/reflection-strategy.t) cover transient recovery, repeated failure, fallback, strict improvement, a tie and withdrawal after a queue claim. Trial requests omit the production references, expected answers and baseline output. The adapter still owns filesystem isolation. Project files can contain the answer key, so these checks measure behavior with trusted adapters. They do not prove a provider cannot access the fixtures.

**Scope.** This implementation changes the strategy for one visit. It never rewrites project policy, changes acceptance criteria or grants future visits a new default. General successor workflow generation, evaluated edits to roles or definitions, and promotion across visits remain future work.

### Required tests

- **Scheduling matrix.** Extend [controller-schedule.t](../../tests/controller-schedule.t) with running-but-empty, only parked actions, unresolved operator decision, pending launch, retries before and after deadline, silent reconciliation, read errors, pause, drain, and two projects sharing one state directory. A busy project may never trigger. Document this limit.
- **Replay.** Extend [subscription-dispatch.t](../../tests/subscription-dispatch.t). Interrupt after event commit, after policy pin, after instance start and after an operation succeeds before its receipt. Restart each time. Assert one logical start per binding, one follow-up per operation, independent publication cursors and no lost pending work.
- **No amplification.** Two subscribers complete in either order. Run 100 unchanged steps, restart, and repeat. No new events, attempts or provider calls. Alter only timestamps and logs, then add one independent observation. Only the latter should wake subscribers. Repeat with identical failures under new run IDs.
- **Staleness.** Submit a brief between detection and dispatch. Move the target or answer a question during evaluation. Withdraw authority before an effect. Old analysis may be inspected but cannot advance the changed subject. Reconcile an already committed write before deciding what remains.
- **End to end.** Extend [intent-delivery.t](../../tests/intent-delivery.t) with a fixture provider and the original missing-`usage` result. Preserve the delivered commit. Run a focused check once and link its evidence. On success settle the remaining gap. On failure propose a repair. On inconclusive evidence retain uncertainty and try a distinct permitted approach or rest with a reason. Repeat with an incomplete spec whose explicit criteria all pass.
- **Operator boundary.** Test an inferable preference, a harmless ambiguity, a missing capability and two genuinely competing objectives. Only the last creates an alignment question. Verify a duplicate assessment reuses that question, an unrelated task proceeds and an answer survives restart.

### First implementation checkpoint

Demonstrate the generic trigger with two simple subscribers before adding intelligence. Then demonstrate the missing-`usage` scenario with a deterministic evaluator. Measure duplicate starts, provider calls while unchanged, unresolved objectives without dispositions, operator questions and time to the next useful action. Scripted fixtures validate the mechanics. Evaluate judgment separately against operator-reviewed scenarios.
