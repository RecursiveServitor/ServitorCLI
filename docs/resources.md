# Project resources

A resource groups scheduled providers that share capacity in one project. Allocate a budget for one objective with a [measured operator Run](authorizations.md). The project assigns the resource ID. Each executable reports what one invocation consumed. Different models, reasoning settings and fallback providers can share the same resource.

## Configure

Create `.servitor/resources.json` in the project root. The following numbers are examples. For measurement alone, use an empty object for the resource settings.

```json
{
  "version": 1,
  "providers": {
    "codex": "personal",
    "codex-sol-low": "personal",
    "codex-sol-medium": "personal"
  },
  "resources": {
    "personal": {
      "paused": false,
      "max_parallel": 1,
      "max_attempts": 50,
      "limits": {"output_tokens": 100000}
    }
  }
}
```

Each provider name maps to one resource. Map all aliases and fallbacks that should count against it. Unmapped providers run without metering on the legacy path. Measured Runs and launches configured to wait require a mapping. Servitor reads the configuration at provider entry, including each retry, resume and fallback. An invalid mapping stops entry. Replace the file atomically when changing a running project.

For [measured Runs](authorizations.md#configure-provider-reports), also add a top-level `reports` object keyed by mapped provider name. Each value is a nonempty array of distinct counter names, for example `"reports": {"codex": ["output_tokens"]}`. Declare each alias separately. A measured attempt waits if the actual provider cannot report every unit allocated on its resource.

These optional project controls apply across Runs. They are independent of an operator's allocation.

| Control | Effect on new attempts |
| --- | --- |
| `paused` | Refuses entry while true. Running attempts can finish. |
| `max_parallel` | Caps simultaneous reservations across scheduled workers. |
| `max_attempts` | Caps total reservations including failed attempts. |
| `limits` | Refuses entry once any named counter reaches its threshold or an earlier completed attempt lacks a limited counter. |

For launches without a measured Run or a wait policy, a denied entry records a failed launch with the reason. It does not queue a waiter or automatically choose a different provider. Inspect the run and resolve the limit before retrying. The scheduling receipt can precede this decision.

**Reported usage sets a threshold for the next invocation.** A running invocation can exceed the remaining allowance. Concurrent attempts can each consume it. Use `max_parallel` to bound overlap. A strict spending cap requires a provider that can enforce a bound during execution.

Totals are cumulative per project root and resource ID in the local Servitor state directory. Task workspaces inherit the provider project's identity. Raising a limit preserves history. A new ID starts a separate accounting period. There is no automatic reset, subscription balance lookup or cross-project coordination. These controls cover Servitor's scheduled providers. Local workflow executors, direct subprocesses and external account activity are outside this meter. Project files and provider reports are trusted.

## Wait for a resource

Use `--wait-resource` on an individual scheduled launch to keep the current provider step when a resource refuses entry. Map every provider, including fallbacks. A measured Run enables this behavior automatically even without the flag.

```sh
servitor schedule --wait-resource --provider codex --prompt "Review the changes" --generation 1 --countdown 0
servitor monitor "$RUN_ID"
servitor resource usage --run "$RUN_ID"
servitor resource resume "$ENTRY"
```

Use the launch UUID printed by schedule for `RUN_ID`. When the state is `admission_wait`, use the current entry UUID from the monitor detail for `ENTRY`. Resolve the blocking condition first. Resume runs in the foreground from the provider project and uses the caller's ordinary environment, including provider credentials. It reacquires the workspace lock and rechecks the guard and resource. It reuses the original resolved input, completed job evidence, next provider, session context and retry delay. A further refusal parks under a fresh entry UUID. Inspect the state after the command exits. Use `servitor stop "$RUN_ID"` to retire a wait.

While parked, inputs remain in the private scheduler state directory. Keep that directory and the original workspace available. If the scheduler dies in `admitting`, the entry in its detail can be claimed after the owner has exited. Once the meter commits admission it consumes the checkpoint in the same transaction. An interrupted admitted attempt may need [reconciliation](#reconcile-a-gap). Never infer zero usage from a lost response.

### Automatic controller resumption

Set `"wait_on_refusal": true` at the top level of `.servitor/resources.json` before the controller prepares a workflow visit. The controller pins that choice with the visit. It applies to scheduled stages, their fallbacks and recovery providers. Leave the field absent or false to keep the default behavior. Map every provider you intend to use.

When a provider cannot enter, `servitor status` shows `admission_wait`, the current entry and its reason. The canvas shows “Waiting for a resource”. The queue item becomes `waiting` and releases its claim. It cannot be claimed as fresh work. The workflow retains its task workspace and exclusive resource bindings while freeing its worker slot.

`servitor run` rechecks waiting visits during ordinary controller passes. For manual stepping use `servitor step`. Once capacity returns, the controller takes a new claim and resumes the same launch in the background. The provider guard rechecks the visit and the meter decides again at entry. A second refusal returns the visit to waiting. Pausing or draining suppresses resumption. A superseded visit retires its checkpoint. Use the controller for these waits, as `resource resume` is reserved for standalone launches.

Measured Runs always enable these checks, even when `wait_on_refusal` is false. A Run pause or exhausted balance only blocks that Run. The [operator guide](authorizations.md#when-a-measured-run-waits) lists the additional reasons and how to resolve them.

## Inspect

```sh
servitor resource catalog
servitor resource list
servitor resource usage
servitor resource usage --run "$RUN_ID"
```

`catalog` reads the current configuration without initializing the meter. Each JSON line contains `resource`, `controls` and a `providers` array. Each provider has a `provider` name and its declared `reports` array. An empty array indicates no declaration. Two providers on the same resource may support different units. An unconfigured project produces no rows. The web server returns these rows as an array at `GET /api/resources`.

`list` emits one JSON line per configured resource with its controls, attempts, pending reservations, reported totals, report counts by metric and reasons for blocking. `unknown` counts missing or invalid reports. Compare each metric's report count with completed attempts to detect partial coverage. `usage` shows admitted attempts in `entries` and denied entries in `refusals`. Each refusal records the candidate `entry` ID, launch (`run`), provider, resource, time (`refused`), and `previous_attempt` within this launch (null before first entry). For project controls, the `reasons` array uses the same codes as `list` — `paused`, `max_parallel`, `max_attempts`, `interrupted`, `unknown` or `limit`. The last two include `unit`. Refusals consume no slots or attempts and survive configuration changes. Configuration errors produce no refusal receipt. With `--wait-resource`, a missing route gives `unmapped` with a null resource. Measured entries include the `authorization_id`, the `authorization_revision` in effect at admission and the `units` checked then. Filtering by run also returns totals grouped by resource, so unrelated units stay separate. Use the attempt IDs to correlate entries with `servitor run sessions`.

## Report usage from an executable

For a mapped invocation Servitor supplies `SERVITOR_RESOURCE_ID`, `SERVITOR_USAGE_FILE`, `SERVITOR_RUN_ID` and `SERVITOR_ATTEMPT_ID`. Write a single JSON object to the usage file before exiting, including on failure when usage is known. Report just this attempt's consumption, excluding earlier session history. Keep workflow output on its normal channel. For example, a provider that consumed 17 credits could write

```sh
if [ -n "${SERVITOR_USAGE_FILE:-}" ]; then
  printf '%s\n' '{"credits":17}' > "$SERVITOR_USAGE_FILE"
fi
```

Use a nonempty object of nonnegative integer counters up to 15 digits each. Use lowercase metric names beginning with a letter, followed by letters, digits or underscores, up to 64 characters. Use fixed units such as microcredits for fractional costs. The file limit is 64 KiB. Zero means known zero. Omit unknown metrics.

The bundled Codex session adapter sums integer counters ending in `_tokens` from `turn.completed` usage events. Input, cached input and output are separate counters and can overlap. Servitor assigns no exchange rate between them and subscription credits. Other adapters must supply their own usage report. Missing usage leaves the provider's original result intact.

## Reconcile a gap

A failed or interrupted invocation may have consumed resources. An interrupted reservation remains pending and holds its slot. Check the process and account evidence before supplying missing values. If an operator establishes that the attempt consumed 17 credits, they can run

```sh
printf '%s\n' '{"credits":17}' > usage.json
servitor resource reconcile "$ATTEMPT_ID" --file usage.json
```

Reconciliation records supplied counters as operator input. It cannot replace existing values or release a pending reservation while the scheduler process is alive. If a counter is still unknown, leave it unresolved. The [resource tests](../tests/resources.t) use scripted providers and a simulated scheduler.
