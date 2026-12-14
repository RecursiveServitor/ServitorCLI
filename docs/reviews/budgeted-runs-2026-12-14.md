# Architecture audit of budgeted Runs

14 December 2026 · [Source baseline bd4977a](https://github.com/RecursiveServitor/ServitorCLI/tree/bd4977a) · [Implementation plan](../plans/budgeted-runs.md)

**Verdict.** Reuse the provider reporting protocol and attempt records. Introduce a separate operator authorization with durable links to execution. The present system cannot safely represent independent budgets for two objectives sharing a provider. The largest migration risk is that denying a launch currently looks like execution failure.

## Findings from the public paths

### 1. Three identities already have different lifetimes

[The recorder](../../lib/record) creates a scheduled `runs` row with parent, root and generation. [The scheduler](../../schedule) can invoke a provider several times within that row. Each retry and fallback gets a new attempt ID. The [controller](../../servitor) has a separate action per workflow visit, and action replacement or recovery can change the launch ID. In particular, see `action_run_ids`, the recovery launch near line 1031 and scheduled dispatch near line 1458.

Use these names in the new API and documentation.

| Identity | Lifetime and purpose |
| --- | --- |
| Operator Run | One authorization, spanning potentially many workflows and scheduled launches |
| Action | A controller visit identified by project, instance and sequence |
| Scheduled launch | The legacy run ID, used by schedule, monitor, stop, sessions and continuations |
| Invocation | One concrete provider attempt, including one that fails |

A scheduler root can capture recursive delegation but cannot join independent controller launches or infer who pays for event-driven work. Keep `SERVITOR_RUN_ID`, `run show`, `resource usage --run` and existing keys compatible. Use distinct names such as `authorization_id` and `launch_id` in new records. The bare `servitor run` already drives the controller. A separate command family such as `servitor authorization` avoids a flag-day rename.

### 2. Scope and storage disagree

[ProjectScope](../../lib/ProjectScope.pm) uses the Git common directory or a directory identity, with an inherited controller scope for workspaces. [Provider discovery](../../lib/provider-adapters) resolves a checkout, with a special override for a managed workspace. [Resource accounting](../../lib/resource) keys historical rows by that provider root. Two linked worktrees can share a controller identity and still resolve different configuration paths. A moved checkout also makes an automatic historical path join unsafe.

Use the controller project key for new Run ownership. Record the chosen project configuration root and each attempt's resolved provider and resource. Require an explicit binding for ambiguous roots. Test a linked worktree, a managed task workspace, recovery outside the checkout and two unrelated projects with the same resource name. Leave historical path-scoped usage intact.

The controller owns `servitor.sqlite3` at schema 12, [workflow instances](../../lib/WorkflowStore.pm) live in `workflow.sqlite3`, [Telos](../../telos) uses `telos.sqlite3`, and [Runs](../../lib/Runs.pm) exposes `runs.sqlite3`. There is no single transaction covering all four.

**Recommended placement.** Keep authoritative Run state, grant operations, launch bindings and attempt charges together in `runs.sqlite3`. This lets the final check, lifecycle revision check and admission record use one short SQLite write transaction. Put the workflow origin binding next to the controller's durable start receipts in a versioned controller migration. Carry the same operation ID across stores. Record intent before dispatch, reconcile unfinished links on restart, reject a conflicting replay and never enter a paid provider with only half a binding. Do not rely on the current usage file lock alone to serialize future lifecycle writes.

### 3. Bind at creation and follow the cause of the work

| Boundary | Evidence and required change |
| --- | --- |
| Canvas and direct entry | [Web routes](../../web/server.mjs) delegate composer submissions to the CLI. [ProjectWorkflows](../../lib/ProjectWorkflows.pm) stores composer operations before starting an instance. Bind the authorization before acknowledging submission. Cover direct brief, interview and existing-Spec entry too. Include the binding in replay comparisons. |
| Spec publication and subscriptions | Subscription receipts are keyed by subscription and event sequence. The prepared detail can be cleared after start. Persist the causal binding independently through event production, preparation and restart. Registering a workflow creates no spending grant. |
| Delivery reuse | [Actualization](../../lib/Actualization.pm) can reuse an existing batch by admission in `prepare_subscription`. A second Run targeting the same Spec must not take over that batch. Distinguish replay of the same authorization from a new pursuit. Test delivery, Work and target identity collisions before allowing overlapping starts. |
| Work and composition | [Work items](../../lib/telos.sql) reference Spec revisions. `materialize_work` passes parent, Work and Spec to a child. Bind the child through its creation receipt. Keep Work state with Work. Reassignment and retry preserve the original authorization. A Work or Spec reference alone grants nothing. |
| Launch, resume and recovery | Bind action and launch before submission. Include the binding in the scheduler launch digest and validate against the durable parent on recursive delegation. A session handle permits context reuse only. Check actual provider selection anew on fallback. Recovery uses its own launch and can itself cost money. |
| Reflection | [Quiescence](../../lib/Quiescence.pm) observes facts from the whole project. A snapshot can cover several Runs. Require a preauthorized source or an explicit operator allocation for paid reflection. Never select the latest, cheapest or largest balance implicitly. |

A provider-supplied reference, environment variable or model response may identify a Run for inspection. Only a trusted, persisted dispatch association can authorize spending. Do not let a missing association on a managed descendant silently select legacy mode.

### 4. A resource slot and a budget have separate owners

[WorkflowComposition::available](../../lib/WorkflowComposition.pm) checks workflow worker capacity and conflicting ownership of named resources. [The scheduler](../../schedule) also serializes `build-test` jobs separately. [The usage meter](../../lib/resource) checks `max_parallel`, `max_attempts`, `paused` and cumulative metric limits together. These controls answer different questions.

- Keep actual provider capacity and pool availability on the resource. Two Runs using the last GPU slot must contend for it even if each has ample budget.
- Keep dependency order, useful parallelism and shared-file conflicts in project workflows. Do not copy the delivery workflow's `parallel` setting into a Run.
- Put operator spending allocations on the Run. Spending by A cannot reduce B's allocation. Capacity release changes neither balance.
- Preserve old project thresholds as independent legacy restrictions for configured projects until explicitly migrated. Never silently turn historical consumption into a new debit, reset an old cap, or multiply an old allowance by the number of Runs.

The existing `_begin` path skips unmapped providers and counts pending attempts as slots. A pending attempt reserves no token quantity. The existing `_finish` accepts per-attempt counters separately from workflow output. Extend the latter with immutable attribution and idempotent settlement. Keep known zero, unknown, pending, reconciled and overrun distinguishable. Make explicit what a resource can report before accepting an allocation in its units.

### 5. Refusal currently becomes a failure

[Schedule](../../schedule) records `starting` before the provider gate. Its job continuation may run a command before entering the provider loop. After the launch guard, a denied `_begin` records `failed` before a new provider attempt exists. [Controller handling](../../servitor) near lines 1479–1499 maps that to a failed action or a task failure checkpoint when no attempt exists. If earlier attempts exist, the same branch can request recovery for the prior failure.

**Required change.** Add a durable, typed reason for waiting that identifies the denied entry and required allocation or resource. Check early enough to avoid needless claims and recheck at actual entry. Preserve any completed job output and prior attempt evidence. Do not replay a job, retry an uncertain effect, or discard a real earlier failure when a fallback cannot enter. On re-entry obtain a fresh launch identity where required and revalidate the original visit, claim and workspace.

[ControllerSchedule](../../lib/ControllerSchedule.pm) distinguishes failed, parked, retrying and in-flight work. Update readiness, quiescence, drain, status and canvas projections together. A waiting authorization should neither monopolize queue ownership nor wake repeatedly. Continue receipt observation, settlement and unrelated eligible work. Keep a project pause separate from Run pause and from resource suspension.

### 6. The current meter has a coverage boundary

The scheduled provider path is the only one gated by `lib/resource`. The [local runner](../../lib/ServitorRunner.pm) and [effect adapters](../../lib/ProviderCommand.pm) can launch arbitrary processes. The [activity selector](../workflow-examples/activity/Selector.pm) already calls Codex directly. Such calls bypass the meter, even if they happen inside a workflow.

For the first trial, route paid calls through the metered dispatcher, including any calls made by the workflow creator. Provide a supported way for project tools to request such dispatch. Surface unmetered execution in the trial review. A trusted executable with ambient credentials can still spend outside Servitor. A strict guarantee against that requires external isolation or provider-enforced controls. No amount of Run metadata can enforce it on its own.

## Evidence and limits

Two disposable probes used a local executable provider, a synchronous replacement for `at` and a temporary state directory.

1. With one unit available, two independent scheduler roots used the same project resource. The first consumed one unit and finished with one attempt. The second returned exit 1, recorded `failed` with `Resource trial blocked: limit units` and had zero attempts. This confirms today's project-wide accounting.
2. With zero units, a one-stage project brief advanced through queue claim and `launch_dispatched`. The next controller step returned `attempt_failed` and state `failed`. The provider's entry marker was absent. The path after an earlier failed attempt and the task checkpoint path were reviewed in source only.

Existing regression coverage passed on Forge at the baseline, **346 checks across 12 suites**. Reproduce from the repository root with Bash.

```bash
prove -j 3 tests/{resources,schedule-receipt,provider-resume,provider-sessions,workflow-dispatch,workflow-composition,quiescence,subscription-dispatch,servitor-recovery,workspace-controller,controller-schedule,task-workspace}.t
```

These checks characterize the current implementation. No new authorization behavior was enabled or tested. No paid provider, production account, real scheduler timing or live self-development trial was involved.
