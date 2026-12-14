# Budgeted Runs

14 December 2026 · [Operator guide](../authorizations.md) · [Architecture audit](../reviews/budgeted-runs-2026-12-14.md) · [Roadmap](../../ROADMAP.md) · [Existing resource controls](../resources.md)

**Status after the 14 December interview.** R1–R5 are complete. [Basic autonomous usage](basic-usage.md) takes priority over R6. The next milestone extends these contracts with project defaults, subscription quota awareness and per-Run overrides. The examples below describe the R1–R5 implementation.

## The operator's first experiment

An operator wants to find out how far Servitor can get with 500,000 output tokens. They enter a brief, select a resource and authorize a Run. The interview, planning, implementation, review and any provider-backed recovery all draw against the same allocation. The operator can see what has been accomplished, what remains available and which work is waiting. They can add funds to the same Run without repeating the interview or losing progress.

**A Run authorizes expenditure toward an objective.** It has no concurrency setting. If a rented GPU has two slots, its resource admits at most two users across competing Runs in this project. A workflow may also decide which tasks can usefully proceed together. Neither choice changes how much the operator authorized.

## Run contract

R1 implements identity and lifecycle. R2 adds opt-in attribution on existing workflows and scheduled launches. R3 records grants and calculates balances from attributed attempts. R4 enforces them for explicitly measured Runs. Existing Runs and requests that omit the mode stay in shadow mode. Use the [current CLI examples](../authorizations.md) for executable requests.

Keep the executable provider interface and project-local resource IDs. Providers report consumption per attempt through `SERVITOR_USAGE_FILE`. The current [configuration format](../resources.md) remains available during migration. The following is an illustrative **new Run request**, separate from resource configuration.

```json
{
  "operation_id": "trial-001",
  "mode": "measured",
  "objective": "Create a replaceable workflow creator for approved Specs",
  "allocations": [
    {"resource": "personal", "unit": "output_tokens", "amount": 500000}
  ]
}
```

This records an allocation of 500,000 reported output tokens **over the lifetime of this Run**. There is no calendar reset. New Runs have their own allocations. Use the actual provider's counter names. An output-token allowance makes no promise about input tokens, monetary cost or subscription balance.

| Owner | Responsibility |
| --- | --- |
| Operator | Authorize a scope, allocate resources, pause, resume, increase an allocation or close the Run |
| Run | Persist the objective, authorization changes and expenditure across workflow boundaries |
| Resource | Identify the pool and available units, enforce genuine contention limits and resource suspension |
| Workflow and executor | Decide how to pursue the objective, choose eligible providers, prioritize work and respond to scarcity |
| Servitor | Resolve authority, admit or defer dispatch, record evidence, settle usage and expose state |

### Operator actions

- **Start** from a brief before the interview, or from an existing approved Spec. Pin the source revision when one exists. Starting the same operation twice returns its original receipt. Changing the payload under the same operation ID conflicts.
- **Inspect** the objective, linked Specs, Work and invocations. Show allocated, reported and remaining quantities by resource and unit, plus pending and unknown usage. Show overrun explicitly. Give executors read access to their own allocation and reasons for waiting.
- **Pause and resume** control new expenditure for that Run. Continue collecting results and settling prior usage. Resource suspension and the existing project pause retain their own scopes.
- **Increase** an allocation by a specified delta with a unique operation ID and expected revision. Replaying a request cannot double the grant. Increasing a paused Run leaves it paused.
- **Close** retires future spending authority permanently. Preserve outstanding receipts and accept late settlement. Stopping a running process is a distinct action. A quiet project, terminal workflow or spent allocation alone cannot close a Run.

The trial will use authorization before interview, multiple linked Specs when derived from the same authorized objective, and explicit allocations for every metered resource used. A missing allocation grants nothing. Defer unlimited mode and cross-project budgets. Existing unbound projects keep their legacy behavior. The [operator guide](../authorizations.md) covers the current CLI and provider reporting requirements.

## Admission and accounting

1. Resolve the trusted Run binding for the dispatch and the actual provider's project resource. Record the resource and units at entry. An executor cannot grant authority by supplying an ID in a result or changing providers.
2. Check the Run lifecycle and relevant allocations independently of resource availability. Refuse an unmapped paid route in a budgeted Run. A provider with an incompatible reporting contract needs configuration before spending. Recheck at every attempt, including fallback.
3. At the final entry boundary serialize admission with pause, closure, allocation edits and other entrants. Record one pending attempt and acquire any resource slot. Measured mode reserves **no estimated token quantity**. A workflow scheduling decision alone does not grant entry.
4. Settle the attempt once, even on provider failure. Preserve a successful workflow result when usage is missing. Mark the affected balance uncertain until reconciliation. Charge a report to the original binding even after pause, closure or configuration changes.
5. When a counter is exhausted, defer new attempts needing that allocation. Release unused claims and scarce slots safely. Preserve the visit, prior attempts, checkpoint and evidence. A resource becoming available or a budget change makes the relevant work eligible for rechecking. Do not retry a completed action or create a recovery invocation just because admission was refused.

**Measured mode** can overshoot. With 10,000 tokens left, a call reporting 13,000 leaves an overrun of 3,000. Concurrent calls may add more. Show this limitation before authorization and while expenditure is outstanding. Even one invocation can overshoot.

**Future reserved mode** is appropriate only where the provider enforces an upper bound. Reserve that quantity atomically from the allocation before dispatch and return unused units on settlement. A slot count cannot provide this guarantee.

## Implementation and exit tests

| Step | Change | Evidence required before moving on |
| --- | --- | --- |
| R1 · Identity (complete) | Add a project-scoped Run ledger, lifecycle receipts and read API. Preserve scheduler terminology on the wire. | Two authorizations for one Spec remain independent. Replayed creation, pause and closure survive restart. Old project data stays readable. |
| R2 · Attribution (complete) | Bind starts, subscriptions, children, actions, launches and attempts. Expose trace and executor context. | Trace a brief through publication, child work, retry, fallback and recovery. Reject conflicting bindings. A mixed project snapshot confers no authority. |
| R3 · Allocations (complete) | Add grants and usage by Run, resource and unit. Replay past and scripted attempts in shadow mode. | Spending by A leaves B's balance intact. Resource capacity is shared. Duplicates, late reports, missing data and simultaneous edits reconcile correctly. |
| R4 · Suspension (complete) | Enable enforcement with durable waiting and resumption. | A refused attempt starts no provider and causes no Work failure. Replenishment resumes exactly once. Other eligible work progresses. Exercise pause, closure, reconfiguration, crash and denial after an earlier failed attempt. |
| R5 · Operator experience (complete) | Provide start, inspect, pause, resume, increase and close on the canvas and through the CLI. | A first-time operator completes the experiment, sees uncertainty and overrun, and can reconnect without duplicating authority. No Run-level worker count. |
| R6 · Self-development (deferred) | Use a stable controller and a separate ServitorCLI development checkout. Verify real usage reporting with a small authorized call before the experiment. | Trace a bounded attempt to develop the workflow creator from operator intent through evidence and remaining budget. Report shortcomings even if the objective is unfinished. |

### R4 sequence

1. **Complete** — Persist structured resource refusals at the meter. Cover denial before first entry and after a failed primary. Preserve the previous output and distinguish the refused candidate from chargeable attempts.
2. **Complete** — [Opt-in scheduler waits](../resources.md#wait-for-a-resource) retain the next provider, retry and session state, resolved input and job output. [Interruption and ownership tests](../../tests/admission-wait.t) cover losing responses before and after the meter commits. Standalone launches resume manually.
3. **Complete** — [Project opt-in](../resources.md#automatic-controller-resumption) parks controller actions, releases queue claims and worker slots, and keeps exclusive workspace ownership. [Controller tests](../../tests/controller-admission.t) cover drain, status, unrelated work, interrupted handoffs, stale visits and a single wake after capacity returns. [Recovery tests](../../tests/workflow-recovery.t) exercise a waiting investigator.
4. **Complete** — [Measured Runs](../authorizations.md) check the actual provider, resource, reporting contract, lifecycle and allocation at entry. Meter writes and lifecycle changes serialize through the SQLite child process. The admission transaction pins the revision and units, records the pending reservation and consumes the matching checkpoint. [Tests](../../tests/measured-runs.t) exercise missing bindings, interrupted settlement, simultaneous pause, remapping, closure, fallback and reconciliation.

### R5 sequence

1. **Complete · Project API.** The [resource catalog](../resources.md#inspect) exposes declared units per provider. The [web server](../../web/server.mjs) delegates Run inspection and lifecycle edits to the CLI. [HTTP tests](../../tests/web/authorizations.mjs) cover stale revisions, project isolation, concurrent edits, separate launch IDs and reconnects between authorization and composer submission.
2. **Complete · Authorize from the composer.** The [budget editor](../authorizations.md#set-a-budget-on-the-canvas) shows providers by resource and counter and explains overshoot. Send pins the objective and any attached Spec. [Browser scenarios](../../tests/web/canvas.mjs) cover loss of both receipts, rejected routing after authorization, an edited draft, unavailable storage and an unbound follow-up.
3. **Complete · Inspect and act.** The [Runs panel](../authorizations.md#manage-a-run-on-the-canvas) connects objectives to recorded work, evidence and launches. Lifecycle edits use the displayed revision. [Projection tests](../../tests/web/authorizations.mjs) cover independent Runs sharing a Spec and Work. [Controller tests](../../tests/controller-admission.t) distinguish a refused entry from an attempt.
4. **Complete · Scripted trial.** [Chromium scenarios](../../tests/web/canvas.mjs) submit a funded interview, exhaust one credit, reconnect, pause, increase by two, lose the receipt, retry and resume the original launch once. The proposal keeps the answer. After closure, reconciling four more credits shows a two-credit overrun. A second scenario checks independent balances on a shared resource, a stale grant and widths from 320 to 1024 pixels.

### R6 sequence

**Deferred.** This is the original experiment proposal. Reassess the objective once the default Setup workflow can create workflows itself.

1. **Prepare without spending.** Pin the controller revision and identify a separate development checkout. Trace the proposed workflow creator's interview, implementation, review, recovery and fallback routes to provider executables and reported units. Identify calls outside scheduled attempts and check report parsing with recorded or synthetic fixtures.
2. **Verify metering with operator approval.** Agree on the provider, resource, counter and amount for a small measured call. Compare its original report with the ledger. Resolve gaps before starting the development trial.
3. **Run the authorized experiment.** Record the objective, grants and provider configuration. Follow the workflow creator through publication and execution. Report work completed, evidence, waits, unmetered activity, overrun and remaining allocation even if the trial stops early.

Keep the [audit](../reviews/budgeted-runs-2026-12-14.md) as the pre-implementation baseline. Commit each increment with its tests and update the roadmap from the evidence. R6 still requires explicit authorization for real spending.
