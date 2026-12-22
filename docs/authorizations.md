# Operator Runs

An operator Run gives an objective a durable identity and a history of operator decisions. You can create one before an interview or pin it to a published Telos Spec revision. Two Runs can use the same Spec and have independent lifecycles.

[Project defaults](#set-project-run-defaults) can create and bind a Run when you submit a brief. You can also create a Run separately, choose its mode and bind work to the returned ID. Creation alone starts no work.

| Mode | Binding on a brief | Effect on scheduled provider calls |
| --- | --- | --- |
| `measured` | `authorization_id` | Check the Run and project resource before every attempt. Wait when either refuses entry. |
| `shadow` (default) | `shadow_authorization_id` | Track usage under ordinary project controls. Calls can still cost money after a Run pause or closure. |

The mode stays fixed. Existing Runs remain in shadow mode. A mismatched binding or a request with both fields fails. Unbound launches keep their existing behavior.

**Measured spending can exceed the allocation.** A call can start with one token remaining. The provider reports its consumption afterward. Concurrent calls may each overshoot. Servitor reserves no estimated token amounts. Only scheduled provider attempts go through this check. Direct calls from project executables, local tools and effect adapters can also incur costs.

## Configure provider reports

In the provider project, map each provider to a resource in `.servitor/resources.json` and declare the counters its executable reports. Include providers used for fallback and investigation. For example, if the interview provider is named `codex` and reports output tokens, use

```json
{
  "version": 1,
  "providers": {"codex": "personal"},
  "resources": {"personal": {}},
  "reports": {"codex": ["output_tokens"]}
}
```

Merge these fields into any existing [resource configuration](resources.md). The declaration describes the provider's [usage report](resources.md#report-usage-from-an-executable). It does not collect usage or convert tokens into currency or subscription credits.

## Set project Run defaults

To give each new objective its own measured Run, add `.servitor/run-defaults.json` in the provider project. With the resource mapping above, the following file authorizes use of the available subscription quota.

```json
{
  "version": 1,
  "grants": {
    "personal": {"access": "subscription"}
  }
}
```

A subscription needs no counter limit or usage report for Run admission. Servitor still records reported usage and enforces project resource controls. The balance shows no remaining amount for an uncapped counter. It does not estimate the provider's available quota.

For a paid resource, use a grant such as `{"access":"metered","limits":{"credits":20}}`. Metered grants require at least one limit. A subscription may also have limits. Each limit is a positive whole number of up to 15 digits, measured over this Run. Map the providers to that resource in `resources.json` and declare all required counters. Keep subscriptions and paid routes on separate resources. Every provider mapped to a granted resource at creation shares that grant.

The canvas, `servitor project composer` and `servitor project brief` resolve defaults before starting work. A measured `authorization create` request without explicit allocations uses the same defaults. Without a defaults file or overrides, ordinary submissions stay unbound. Direct scheduling and low-level workflow starts still require an explicit binding to use a Run. Shadow Runs keep their observational behavior.

### Override a single Run

Supply `run_overrides` on a brief, composer submission or measured creation request. For example, to cap this brief at 5,000 reported output tokens on the subscription above, run

```sh
servitor project brief --file - <<'JSON'
{
  "id": "duplicates-trial",
  "title": "Duplicate file report",
  "brief": "Report duplicate files under a directory without modifying them.",
  "run_overrides": {
    "personal": {"access": "subscription", "limits": {"output_tokens": 5000}}
  }
}
JSON
```

An override replaces the entire grant for its resource. Other resources retain their defaults. Set a resource to `null` to remove its grant for this Run. An empty set of grants authorizes no provider calls. An explicit `allocations` array supplies the entire budget. An existing Run ID uses that Run's authority. Neither can be combined with `run_overrides`.

Inspect `source.grants` in `authorization show` for the original access, provider names, limits and origin (`project` or `run`). Use `authorization balance` for current totals after increases. Project edits affect new Runs. At each attempt the live provider mapping must still match a grant. Newly mapped providers cannot spend an existing grant.

Retry with the same brief ID or composer operation ID and identical input after an interruption. If the Run was saved before the workflow submission, the retry reuses it. Changing the objective or overrides requires a new submission ID.

## Set a budget on the canvas

Enter a brief or attach a Spec revision and describe the change. The composer shows inherited project grants. Choose **Budget** beside the workflow selector to review them. The read-only command `servitor resource defaults` prints the same grants with their mapped providers, or `{}` when the project has no defaults.

With project defaults, choose **Project default**, **Subscription**, **Metered** or **No access** for each resource. Subscription limits are optional. Metered access requires at least one limit. No access removes the grant. The composer lists inherited settings separately from overrides. Without a defaults file, the editor sets a complete explicit allocation.

1. For each limit, [configure provider reports](#configure-provider-reports) and enter a positive whole amount. Leave other counters blank. The editor groups them by resource and lists the providers that report each one. If a provider cannot report every selected counter on its resource, its calls will wait.
2. Choose **Set budget**. Check the amounts, workflow and attached revision in the composer. This selection follows the draft when you attach or detach a Spec. Use **×** on the budget summary to remove it. Replies and decisions use their existing workflow.
3. Choose **Send** to authorize a new measured Run and queue the brief. The exact text and any attached Spec revision identify the objective. **Notices** records the Run ID. Use **Runs** to inspect it or pass its ID to the [balance and lifecycle commands](#inspect-usage-and-increase-an-allocation) below.

The budget applies to this submission and the work it starts. Sending without a budget uses the project defaults when configured. Otherwise the submission is unbound. Ordinary project controls still apply and providers can incur costs.

If the connection drops, reopen **Notices** and choose **Retry submission** in the same tab. The tab saves the original requests before sending. If the workflow rejects the brief after authorization, the editor retains the Run. Restore the original text and attachment and correct the workflow selection to reuse the grant. Removing an authorized Run from the draft leaves it open. Use `authorization close` to retire it.

## Manage a Run on the canvas

Open **Runs** in the header. The picker shows each objective with a short ID. Check the full ID before editing, especially if two Runs share an objective or Spec. **View Run** on a bound workflow opens the same record.

- **Usage** groups counters by resource. A pending attempt or missing report makes the affected remainder unknown. Reported usage and any known overrun stay visible. A late report can change both after closure.
- **On the canvas** opens related briefs, workflows, Specs, Work and evidence. Links use recorded bindings, publications and executions. Sharing a Spec or depending on another workflow does not transfer spending authority.
- **Scheduled launches** lists attempts, including failed ones, with their actual providers and usage. A waiting launch shows the last refusal separately. After a configuration or balance change the controller may find a different blocker on its next check.
- **Run history** shows the order of lifecycle changes and amounts added at each revision.

For a measured Run, **Increase** adds to the selected counter. Enter only the additional amount. Use **Add allocation** to fund another resource or counter. Check the provider declarations first. Each provider using that resource must report every allocated unit. If the Run is active and dispatch is running, the controller rechecks waiting work automatically. Standalone launches require [manual resumption](resources.md#wait-for-a-resource).

**Pause Run** holds new admissions for this measured Run. Calls already admitted can finish. Adding funds leaves a paused Run paused. Choose **Resume Run** when ready. **Close Run** requires confirmation and is permanent. Shadow Runs only record lifecycle changes. Their providers can still spend.

The panel refreshes while open. Starting an edit pins the displayed revision. A competing edit causes a conflict and refreshes the panel. Review the new balance before submitting another change. If the response is lost, reopen **Runs** in the same tab and choose **Retry Run change**. This resends the original request, including its operation ID and revision.

## Start from a brief

Run the following command from the project directory.

```sh
servitor authorization create --file - <<'JSON'
{
  "operation_id": "trial-001",
  "mode": "measured",
  "objective": "Create a replaceable workflow creator for approved Specs",
  "allocations": [
    {"resource": "personal", "unit": "output_tokens", "amount": 500000}
  ]
}
JSON
```

For a published Spec, supply `spec` with the exact reference, optionally alongside an objective. Replace the example UUID and revision with values from `servitor telos spec list`.

```json
{
  "operation_id": "trial-002",
  "mode": "measured",
  "spec": "telos:spec:04fd52b3-2036-4bfc-a86d-bb7c298fbd23:1"
}
```

The revision must exist in this project. A later publication leaves the source unchanged. The reference identifies the objective and conveys no delivery approval. A measured Run without a subscription grant or allocations waits until you add funding. Each entry names one resource and one provider counter, with a positive integer amount of up to 15 digits. Each pair can appear once per creation request. Use the names from the [project meter](resources.md). The ledger accepts names independently of current configuration. Check the actual provider reports before relying on them.

The example tracks 500,000 output tokens over the lifetime of this Run. Another Run using `personal` has its own balance. Both compete for any slots configured on that resource. Even a single invocation can exceed the remaining amount.

## Bind and trace a workflow

Set the shell variable `ID` to the first example's returned `authorization_id`. Submit the brief in the same project. Run the controller with `servitor run` to advance the workflow. The `project composer` CLI also accepts the binding field.

```sh
servitor project brief --file - <<JSON
{
  "id": "creator-trial",
  "title": "Workflow creator",
  "brief": "Design a replaceable workflow creator for approved Specs.",
  "authorization_id": "$ID"
}
JSON
servitor workflow instance show --id creator-trial
servitor authorization launches --id "$ID"
```

The launch query prints one JSON line per provider attempt, including failed attempts. A launch with no attempts has a null `attempt_id`. A suspended launch can also include `wait` with its checkpoint entry, refused provider and resource, reason codes and controller ownership. This describes the retained checkpoint, including when a fallback waits after an earlier attempt. Use the returned `launch_id` with `servitor run show` or `servitor run sessions`. An empty result means no recorded launches for this Run.

Direct `telos interview start`, `workflow instance start` and `schedule` accept `--authorization-id "$ID"` for measured Runs or `--shadow-authorization-id "$ID"` for shadow Runs. Replay with the same binding. Changing or removing it conflicts. Each project validates its own IDs.

- A published Spec carries the association through its producing instance. Subscribers and children keep it through retry and recovery. A Spec reference alone or a project-wide quiescence event selects no Run.
- Workflow executors can read `authorization_id` (or `shadow_authorization_id`) in `servitor executor context` and on the instance in `servitor executor trace INSTANCE`. Returning a reference with that name cannot change the binding.
- Scheduled providers receive `SERVITOR_AUTHORIZATION_ID` for measured Runs or `SERVITOR_SHADOW_AUTHORIZATION_ID` for shadow Runs. Recursive scheduling and attempt resume look up the recorded parent or source attempt. Conflicting IDs fail before submission. An independent launch from a local tool must supply the ID explicitly. Direct calls outside the scheduler are invisible to this trace.

For a measured Run, a stage with `workflow_catalog` receives the balance that admitted each attempt. The prompt, adapter request and `servitor executor context` all show that snapshot in `workflow_catalog.run`. It includes previously settled usage and excludes the new attempt's own pending debit. Other pending attempts can still make a remainder unknown. For current spending limits, use `resources.<resource>.units.<unit>.allocated`. The resource's `grant` records the original terms.

A resumed launch keeps its ID and prepared inputs. The saved action and launch files retain the balance at preparation. Each attempt refreshes only the Run view in its copy of the catalog, including on fallback when usage changes within the same revision. Use `servitor resource usage --run LAUNCH_ID` to check the revision that admitted each attempt.

## When a measured Run waits

Each attempt needs an active Run, the original provider project root, a mapped provider and subscription access or an allocation for the selected resource. Every allocated unit on that resource must be supported, have known settled usage and have some allocation left. A fallback or recovery provider can use another resource with its own grant. A refusal consumes no attempt or resource slot.

Use `servitor status` for controller work and `servitor resource usage --run LAUNCH_ID` for the recorded reasons. Fix the cause before resuming.

| Reason | Next action |
| --- | --- |
| `unmapped`, `unsupported`, `wrong_provider_root` | Check the provider mapping, declared counters and original provider checkout. |
| `provider_not_granted` | Restore the original mapping or start a new Run that includes this provider. |
| `unallocated`, `exhausted` | Add an allocation for that resource or increase the exhausted counter. |
| `run_paused`, `run_closed` | Resume a paused Run when appropriate. A closed Run cannot spend again. |
| `run_unknown`, `run_interrupted` | Check the original attempt and [reconcile missing usage](resources.md#reconcile-a-gap) from evidence. A top-up alone cannot resolve uncertainty. |
| `unmetered_history` | Investigate the missing meter record before allowing more charges. |

Measured Runs always wait on refusal. The controller automatically rechecks parked visits, including investigations, and resumes the same launch when eligible. For a standalone launch use [manual resumption](resources.md#wait-for-a-resource). Pausing or closing prevents new entries. Already admitted work can finish and report usage. A missing report keeps the provider result intact.

## Inspect usage and increase an allocation

```sh
servitor authorization balance --id "$ID"
servitor authorization increase --id "$ID" --expected 1 --operation-id extra-001 \
  --resource personal --unit output_tokens --amount 100000
```

With the first example, the increase brings the total to 600,000. Use the current revision for a new operation. Repeating this exact command returns the original receipt. Increasing an allocation preserves a pause. A closed Run accepts no new grants.

Read `resources.personal.units.output_tokens` in the balance response. With 510,000 reported against the original 500,000 and all attempts settled, `remaining` is 0 and `overrun` is 10,000. After the increase, `remaining` is 90,000. The grant history and original usage stay intact.

- `allocated` sums grants. `reported` sums known values, including failed attempts. `reports` counts attempts that supplied this counter, including explicit zeroes. A reported counter without a grant has an allocation of zero.
- `pending` counts unsettled entries on the resource. Per unit, `unknown` counts finished entries missing that counter. Either makes `remaining` null. Any displayed overrun then reflects only known consumption.
- `unmetered_attempts` lists attributed provider attempts without a meter entry. Their cost cannot be assigned to a resource. Check these separately even when a unit has a positive balance.
- `authorization launches` includes the recorded resource, usage state and metrics for metered attempts. Use [resource reconciliation](resources.md) to supply missing counters. A late report updates the original Run even after closure or provider remapping. A grant added later includes earlier attributed usage of that resource and unit.

## Inspect and change state

This independent example assumes a new Run at revision 1 with no subsequent increases.

```sh
servitor authorization list
servitor authorization show --id "$ID"
servitor authorization pause --id "$ID" --expected 1 --operation-id hold-001
servitor authorization resume --id "$ID" --expected 2 --operation-id resume-001
servitor authorization close --id "$ID" --expected 3 --operation-id close-001
servitor authorization history --id "$ID"
```

The CLI prints one JSON receipt per line. Each receipt contains the original source and provider root, the authorization and operation IDs, revision, action, resulting state and Unix timestamps. The `spending_enabled` flag identifies active measured Runs. Entry still depends on the balance, provider and resource checks. List and show return current receipts. History returns all revisions in order. The optional `allocations` field on a receipt is the delta for that operation. Use `balance` for current totals.

- Creation starts at `active`. Pause moves to `paused` and resume returns to `active`. Closing either state is permanent.
- Choose one operation ID per intended change within the project. Retry an interrupted request with the same ID and exact inputs, including the original expected revision. This returns the original receipt even after later changes. Use show to read the latest state.
- A different request using the same key conflicts. A new operation against a stale revision also conflicts. Read the current state before deciding whether to issue another change.
- Linked Git worktrees share the ledger. The original provider checkout stays recorded on replay. A separate clone has its own scope.

## Machine invocation and exit codes

`servitor authorization` and each supported subcommand (`create`, `list`, `show`, `history`, `launches`, `balance`, `increase`, `pause`, `resume`, `close`) accept `-h` and `--help`, exiting `0` without initializing or modifying state. All commands work with closed stdin; `create --file -` with empty or closed stdin fails as invalid input.

Empty collections (`list` with no Runs, `launches` with no recorded launches) exit `0` with empty stdout, and `list` does not create the database. Failures write diagnostics to stderr and leave stdout empty:

| Exit code | Meaning |
| --- | --- |
| `0` | Success (including empty collections and idempotent replays). |
| `2` | Bad CLI syntax, unreadable `--file`, malformed JSON or invalid request fields. |
| `44` | Valid Run UUID or pinned Spec revision does not exist in this project. |
| `49` | Stale `--expected` revision or state incompatible with the requested action. |
| `73` | Operation ID already used in this project with different request data. |
| `75` | SQLite storage remained busy through the retry timeout. |

Unexpected internal or storage errors exit nonzero outside these request codes without masking the underlying failure.

The ledger shares the local scheduler database and its filesystem trust boundary. Anyone with equivalent local access can edit project state. The ID is for correlation. It is not a credential. The existing `servitor run` controller and `servitor run show` scheduled launch IDs keep their current meanings.

See the [implementation sequence](plans/budgeted-runs.md) and [lifecycle tests](../tests/authorization.t).
