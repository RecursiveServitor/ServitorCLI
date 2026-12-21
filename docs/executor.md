# Executor API

A workflow executor can invoke the CLI from any language. Servitor sets `SERVITOR_CLI` to the absolute path of the launcher for controller-dispatched local executors and scheduled workflow providers. Their helpers can use it without consuming the request on stdin. Pass the environment through to tools that need it.

| Command | Input | Successful stdout |
| --- | --- | --- |
| `servitor executor resolve NAME` | Project profile and resource configuration | A read-only [route preview](#preview-an-executor-profile) with `selected` and `excluded` |
| `servitor executor quota NAME` | Project profile, resource mappings and recorded observations | All routes with their [quota evidence](resources.md#observe-provider-quota) |
| `servitor executor availability` | Provider project | One JSON line per [active quota outage](#follow-executor-availability) |
| `servitor executor events [--after CURSOR]` | Last processed sequence, initially 0 | Up to 100 availability records, oldest first |
| `servitor executor recheck` | Current mappings, waiting launches and local evidence | Refreshed active outages |
| `servitor executor context` | Current dispatch environment | The same JSON request supplied to the visit |
| `servitor trace --instance INSTANCE` | Workflow instance ID or `--work REF` instead | One [current inspection](cli-reference.md#explain-blocked-work) with blockers, pending questions and evidence references |
| `servitor executor trace INSTANCE` | Workflow instance ID | One JSON object with `instance`, `definition` and `history` |
| `servitor executor put` | Bytes on stdin | One JSON object with `ref` and `bytes` |
| `servitor executor get REF` | A ref returned by put | Exact bytes, including any original final newline |

Failures exit nonzero and report diagnostics on stderr. Only `context` requires a dispatch. A separately scheduled child job has its own inputs and does not inherit the parent's visit request. Outside dispatch, use the CLI from the project directory.

## Follow executor availability

The controller records an outage when a waiting visit has fresh exhaustion evidence for every provider in its saved profile. Aliases share a resource. One exhausted route, a Run pause, a budget limit or a busy resource alone cannot establish an outage. The canvas reads the active records into **Notices**. A page reload restores one notice per affected executor.

```sh
servitor executor availability
servitor executor events --after 0
servitor executor recheck
```

Each event contains `sequence`, `project` (provider root), `executor`, `event`, `cause`, `at`, `resources` and `affected`. Each affected entry identifies a scheduler `launch_id` and, when available, its workflow `instance` and `authorization_id`. Times are Unix seconds.

| Event | Consumer action |
| --- | --- |
| `exhausted` | Open one notice for the project and executor. `recheck_at` is the earliest evidence expiry. |
| `updated` | Replace that notice's details when affected work, resources or the next check changes. |
| `recovered` | Close the notice. Fresh positive evidence ended the outage. Other admission checks still apply. |
| `cleared` | Close the notice because evidence expired or the wait ended. Availability may still be unknown. |

For a separate consumer, persist the last successfully handled sequence per project and pass it to `--after`. Continue until the command emits no lines, then poll again later. Sequences can have gaps. Use the project and sequence to deduplicate a replay after interruption. The journal and active projection update together. Readers neither acknowledge nor remove events for other consumers.

A running controller maintains the projection without an open browser. Use `recheck` to refresh it manually. It reads local evidence without calling a provider or dispatching work. To supply new evidence, [publish an observation](resources.md#supply-an-independent-observation). Expiry lets the controller reassess the route without assuming the subscription refilled.

## Preview an executor profile

Use a profile to describe an ordered set of provider configurations. A provider name identifies a project or bundled executable. Multiple profiles may choose different settings for the same provider. Use `executor_profile` on a workflow stage to select one.

Save the following as `.servitor/executors.json` in the project.

```json
{
  "version": 1,
  "executors": {
    "developer": {
      "providers": [
        {"provider": "alpha", "model": "fast", "effort": "medium"},
        {"provider": "beta", "model": "general"},
        {"provider": "gamma"}
      ]
    }
  }
}
```

Replace the example provider names with installed adapters. Profile and provider names use lowercase letters and digits with single hyphens or underscores between groups. Each profile needs at least one route. Each route requires `provider` and accepts optional nonblank strings `model` and `effort`. Values are provider-specific. Use the [workflow capability check](servitor.md#check-delivery-capabilities) to inspect stage-specific Git and browser requirements. The generic profile preview omits those grants. Keep credentials outside profiles. Preview output includes the settings.

Use [resources.json](resources.md#configure) for shared resources. For example, with the following mapping a pause on `personal` affects both `alpha` and `beta`.

```json
{
  "version": 1,
  "providers": {"alpha": "personal", "beta": "personal", "gamma": "other"},
  "resources": {"personal": {"paused": true}, "other": {}}
}
```

```sh
servitor executor resolve developer
```

The preview chooses the first installed route whose resource is unpaused. For the example with all three installed, `selected` is the route for `gamma` and `excluded` contains the first two routes with reason `paused`. A missing executable contributes reason `unavailable`. Selection stops at the first eligible route. If every route is excluded, the command succeeds with `selected: null` and explains each exclusion. Invalid configuration or an unknown profile fails.

The preview reads project files and checks executables without invoking providers or creating controller state. An unmapped route has no resource field. The preview makes no claim about quota, available slots, Run authorization or successful provider startup.

### Check a profile in a workflow

Use this form for a stage under `policy.states`, with `finish` declared as a transition from that state.

```json
{"executor_profile": "developer", "outcomes": {"ok": "finish"}}
```

Use [`servitor workflow check SELECTION`](servitor.md#check-a-workflow-before-submission) to validate **every** referenced adapter, including fallback routes and profiles on child workflows. The stage report includes `executor_profile` and ordered `routes`. A paused resource is valid. Do not mix the profile with a direct provider, provider reference, local executor, decision, effect or publication on the same stage. The existing `executor` field still names a local executable. Only local executables support `--probe`.

## Dispatch an executor profile

The controller saves the ordered routes and their settings with each visit. The prepared route is a preference. Profile edits apply to future visits. Retries, restarts and admission waits keep the original list. A recovery investigation can have its own profile. Profile launches ignore legacy provider fallback environment variables.

Before each attempt Servitor checks the launch guard, then tries the saved routes in order against current adapter availability, resource controls, Run grants and [quota evidence](resources.md#observe-provider-quota). Only the first eligible route reserves capacity. For example, if `alpha` and `beta` share an exhausted subscription, Servitor skips both and checks `gamma`. When no route qualifies, the controller [parks the visit and rechecks it automatically](resources.md#automatic-controller-resumption). A failed invocation that may have changed the project requires recovery before switching.

The bundled `codex` adapter accepts a route such as `{"provider":"codex","model":"gpt-6.2-sol","effort":"medium"}`. Choose values supported by your installation. The adapter passes the model and reasoning effort to Codex and rejects conflicts with fixed presets.

Project adapters receive the selected settings as JSON in `SERVITOR_EXECUTOR_ROUTE` and as `executor_route` in `servitor executor context`. For example, with `alpha` available and unpaused, the request above selects

```json
{"profile":"developer","provider":"alpha","model":"fast","effort":"medium"}
```

Apply the supplied settings when invoking the provider. Reject unsupported settings explicitly. Omitted settings use adapter defaults. Session reuse requires a matching route, including the profile, model and effort, as well as a compatible executable. Changing effort alone starts a fresh session.

Inspect `executor_routes` in `servitor executor trace INSTANCE`. Each recorded attempt includes the launch ID, attempt ID and actual settings. Before entry or for older receipts the trace shows the prepared route. Recovery investigations appear separately with `recovery: true`. Use `servitor run sessions RUN_ID` for the settings and quota report of each attempt. `servitor run show RUN_ID` shows the latest route.

## Write a tool and hand its output to another visit

This example assumes a local stage whose project maps `ready` to a transition accepting a `report` ref. It uses Bash and jq. Only the final result goes to the executor's stdout.

```bash
set -euo pipefail
cli=$SERVITOR_CLI
visit=$("$cli" executor context)
instance=$(jq -er '.instance' <<<"$visit")
report=$("$cli" executor trace "$instance" |
  jq '{steps: [.history[].name], revision: .definition.revision}' |
  "$cli" executor put | jq -er '.ref')
jq -cn --arg ref "$report" '{outcome:"ready", refs:{report:$ref}}'
```

A later executor receiving that ref can retrieve it and run any project-supplied program on it.

```bash
set -euo pipefail
ref=$("$SERVITOR_CLI" executor context | jq -er '.refs.report')
"$SERVITOR_CLI" executor get "$ref" | ./tools/interpret-report
```

The report can equally be a patch, archive, proposed workflow, new checker or uninterpreted binary. Decide which tools to trust and run in the project. Storage never executes the content or activates a change. The [integration fixture](../tests/executor.t) uses two strategies and a separate project program that decides whether to publish a result. Its requirements are private to that program.

## Compose with existing operations

- Read the launch's `instance`, `sequence`, `visit`, `refs` and `launch_id` from context. Optional fields depend on the [dispatch contract](servitor.md#policy-and-executor-contract). A trace is a fresh read. Its instance contains the initial refs and observed head. Its definition is pinned to the instance revision. History contains applied transitions through that head, ordered by sequence. For a launch-time view of transitions, keep entries at or below the request sequence.
- Discover other runs with `servitor workflow instance list`. Inspect attempts and failures with `servitor action list --instance ID` and `servitor action history ACTION`. A trace excludes pending attempts, controller policy, and provider logs.
- Use [existing commands](cli-reference.md) for Work, queue submissions, workflow definitions, instances, transitions and decisions. Return the normal visit result for controller-managed transitions. No separate registration of an analysis method or artifact type is required.

## Change a project's workflow selection

The [selection example](../tests/workflow-selection.t) runs with `prove tests/workflow-selection.t`. It builds two ordinary workflows in a temporary Git repository. The project keeps both definitions and their executables available. Its own editor reads a proposal with `executor get` and changes `entry_points.brief` in `.servitor/workflows.json`. A single render and a repeated render are equally valid choices to Servitor.

The editor locks cooperating writers, checks the expected registry digest and current edit permission, and replaces the registry by renaming a file in the same directory. It includes a project-owned edit ID derived from the previous digest and proposal ref in that same write. If the editor dies before the rename, the previous selection remains. If it dies afterwards, retry recognizes the applied operation. Restoring the previous choice creates a new edit ID, so a delayed request based on the original registry is stale even after restoration. Git retains the baseline.

A brief already admitted keeps its definition and policy. A new brief sees the current selection. The example changes only the entry point. Overwriting or removing the files an earlier visit still needs can prevent it from running. Restoring the selection also leaves publication history and permissions alone. After a lost acknowledgement the adapter can report the original receipt even when further writes have been disabled.

The file lock coordinates only participants following this protocol. The example tests process interruption on a local filesystem. It makes no claim about power loss, arbitrary concurrent file edits or hostile code. The grant files simulate separate authorities. In a deployment, put permission checks where the actual writer can enforce them. Projects can use their own configuration management and decision criteria.

## Storage and trust

Artifacts live in the project's local controller state under the active XDG state directory. A task checkout uses the dispatch's project scope. Identical bytes produce the same `sha256:` ref. Each project must store its own copy. A ref alone carries no permissions, author identity or verdict. The CLI checks the digest on retrieval. Publishing identical bytes is safe to retry. References in workflow history outlive temporary workspaces.

Putting bytes writes persistent state even if the visit later fails. There is no automatic garbage collection, remote replication or access isolation between processes running under the same OS account. Store only material the project permits. Environment variables route requests and do not enforce permissions. A sandboxed or remote provider needs access to the launcher, request and state to use this local API. A project that needs enforcement against untrusted executors must control who can write the target or invoke the effect.
