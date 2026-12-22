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

Each provider name maps to one resource. Map all aliases and fallbacks that should count against it. Measured Runs and explicit wait policies require a mapping. Other launches can use unmapped providers without metering. Removing a mapping from a prepared profile leaves that route blocked until it has a mapping again. Servitor reads the configuration at provider entry, including each retry, resume and fallback. An invalid mapping stops entry. Replace the file atomically when changing a running project.

For [measured Runs](authorizations.md#configure-provider-reports), also add a top-level `reports` object keyed by mapped provider name. Each value is a nonempty array of distinct counter names, for example `"reports": {"codex": ["output_tokens"]}`. Declare each alias separately. A measured attempt waits if the actual provider cannot report every unit allocated on its resource.

These optional project controls apply across Runs. They are independent of an operator's allocation.

| Control | Effect on new attempts |
| --- | --- |
| `paused` | Refuses entry while true. Running attempts can finish. |
| `max_parallel` | Caps simultaneous reservations across scheduled workers. |
| `max_attempts` | Caps total reservations including failed attempts. |
| `limits` | Refuses entry once any named counter reaches its threshold or an earlier completed attempt lacks a limited counter. |

For direct provider launches without a measured Run or a wait policy, a denied entry records a failed launch with the reason. It does not queue a waiter or automatically choose a different provider. Inspect the run and resolve the limit before retrying. The scheduling receipt can precede this decision.

**Reported usage sets a threshold for the next invocation.** A running invocation can exceed the remaining allowance. Concurrent attempts can each consume it. Use `max_parallel` to bound overlap. A strict spending cap requires a provider that can enforce a bound during execution.

Totals are cumulative per project root and resource ID in the local Servitor state directory. Task workspaces inherit the provider project's identity. Raising a limit preserves history. A new ID starts a separate accounting period. There is no automatic reset or cross-project coordination. These controls cover Servitor's scheduled providers. Local workflow executors, direct subprocesses and external account activity are outside this meter. Project files and provider reports are trusted.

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

For direct provider stages, set `"wait_on_refusal": true` at the top level of `.servitor/resources.json` before the controller prepares a workflow visit. The controller pins that choice with the visit. It applies to scheduled stages, their fallbacks and recovery providers. Leave the field absent or false to keep the default behavior. Map every provider you intend to use.

For profile-wide quota exhaustion, **Notices** shows the affected visits and next check. The [availability journal](executor.md#follow-executor-availability) lets independent consumers replay each outage and recovery.

When a provider cannot enter, `servitor status` shows `admission_wait`, the current entry and its reason. The canvas shows “Waiting for a resource”. The queue item becomes `waiting` and releases its claim. It cannot be claimed as fresh work. The workflow retains its task workspace and exclusive resource bindings while freeing its worker slot.

`servitor run` rechecks waiting visits during ordinary controller passes. For manual stepping use `servitor step`. Once capacity returns, the controller takes a new claim and resumes the same launch in the background. The provider guard rechecks the visit and the meter decides again at entry. A second refusal returns the visit to waiting. Pausing or draining suppresses resumption. A superseded visit retires its checkpoint. Use the controller for these waits, as `resource resume` is reserved for standalone launches.

Measured Runs and [executor profiles](executor.md#dispatch-an-executor-profile) always enable automatic waiting, even when `wait_on_refusal` is false. A profile exhausts all eligible alternatives before waiting. A controller restart resumes the saved visit with its completed attempts, usage and resolved input intact. A Run pause or exhausted balance only blocks that Run. The [operator guide](authorizations.md#when-a-measured-run-waits) lists the additional reasons and how to resolve them.

## Inspect

```sh
servitor resource catalog
servitor resource list
servitor resource usage
servitor resource usage --run "$RUN_ID"
```

`catalog` reads the current configuration without initializing the meter. Each JSON line contains `resource`, `controls` and a `providers` array. Each provider has a `provider` name and its declared `reports` array. An empty array indicates no declaration. Two providers on the same resource may support different units. An unconfigured project produces no rows. The web server returns these rows as an array at `GET /api/resources`.

`list` emits one JSON line per configured resource with its controls, attempts, pending reservations, reported totals, report counts by metric and reasons for blocking. `unknown` counts missing or invalid reports. Compare each metric's report count with completed attempts to detect partial coverage. `usage` shows admitted attempts in `entries` and denied entries in `refusals`. Each refusal records the candidate `entry` ID, launch (`run`), provider, resource, time (`refused`), and `previous_attempt` within this launch (null before first entry). For project controls, the `reasons` array uses the same codes as `list` — `paused`, `max_parallel`, `max_attempts`, `interrupted`, `unknown` or `limit`. The last two include `unit`. Refusals consume no slots or attempts and survive configuration changes. Configuration errors produce no refusal receipt. With `--wait-resource`, a missing route gives `unmapped` with a null resource. Measured entries include the `authorization_id`, the `authorization_revision` in effect at admission and the `units` checked then. Filtering by run also returns totals grouped by resource, so unrelated units stay separate; a valid `--run` filter with no matching records in this project succeeds with empty `entries`, `refusals` and `resources`. Use the attempt IDs to correlate entries with `servitor run sessions`.

### Machine invocation and exit status

`servitor resource` and each public subcommand (`catalog`, `defaults`, `list`, `quota`, `observe`, `usage`, `reconcile`, `resume`) accept `-h` or `--help` and exit 0 without touching state. Read commands (`catalog`, `defaults`, `list`, `quota`, `usage`) work with stdin closed and do not create the accounting database when no state exists yet. `observe` explicitly reads one JSON object from stdin.

On failure, ordinary CLI calls write diagnostics to stderr, leave stdout empty and exit with a stable status:

| Exit | Meaning |
| --- | --- |
| `0` | Success, including empty collections (`catalog`, `list`, `quota` with no configured resources, `defaults` as `{}`, `usage` / `usage --run ID` with empty arrays). |
| `2` | Invalid CLI syntax, malformed or invalid configuration, invalid `--file` or counter payload, or invalid/empty/closed stdin on `observe`. |
| `44` | Valid target not found: unknown attempt in `reconcile`, unmapped provider in `observe`, or absent admission checkpoint in `resume` (including missing database or uninitialized admission tables). |
| `49` | Conflict: in `reconcile`, attempt is still active (`pending` with a live owner) or a supplied counter was already reported; in `resume`, checkpoint is controller-owned, still actively admitting, or in an incompatible/stale state. |
| `75` | Bounded SQLite contention (`runs.sqlite3` remained locked past the timeout) on `list`, `usage`, `reconcile` or `resume`. |

## Observe provider quota

A quota observation describes the availability of one shared resource in this project. A usage report accounts for one attempt. A Run grant records permission. Each has its own evidence. An exhausted subscription says nothing about tokens consumed by the failed call, and a successful call gives no assurance that another will fit.

```sh
servitor resource quota
servitor executor quota developer
```

The first command prints a JSON line per configured resource. The second shows each route of the named executor with its resource and quota view. Both read local state without calling providers. Profiles mapped to the same resource see the same evidence. Use separate resources for independent accounts or quota buckets. An unmapped route has no quota scope.

- `state` is `available`, `exhausted` or `unknown`. Missing or expired evidence yields `unknown`, with reason `missing` or `stale`.
- `latest` holds the most recent report, its provider, resource, source (`observer` or `invocation`) and, for an invocation, the attempt ID. Timestamps are Unix seconds. Observation time determines order, with receipt order breaking ties.
- A newer inconclusive report leaves the last definitive observation in force until expiry. In that case `observation` identifies the evidence behind the displayed state. A later positive observation can clear an earlier refusal.
- `valid_until` defaults to five minutes after observation. A supplied deadline replaces that default. An earlier `reset_at` hint shortens the window. A reset prompts a new check and never implies an automatic refill.

[Executor profiles](executor.md#dispatch-an-executor-profile) skip every alias of a resource with fresh `exhausted` evidence. Missing or stale evidence permits an attempt if other checks pass. Direct provider launches retain their existing admission policy. When a profile waits, `resource usage --run RUN_ID` records the refusal reasons by provider and resource, including `unavailable` for a missing adapter and `quota_exhausted` with `recheck_at` for a known refusal. A later observation or expiry can make a route eligible on the next controller pass.

### Supply an independent observation

Pipe one JSON object of at most 64 KiB to `servitor resource observe PROVIDER`. The provider must have a resource mapping. The following example illustrates how an observer would publish a confirmed result. Use it only with actual evidence.

```sh
printf '{"version":1,"state":"available","observed_at":%s}\n' "$(date +%s)" |
  servitor resource observe alpha
```

Supply `version` 1, `state` and `observed_at`. Optional fields are `reset_at`, `valid_until` and, for an unknown state, `reason` (`authentication_failed`, `temporary_error`, `spend_control`, `unsupported` or `malformed`). Invalid reports and future timestamps fail without altering existing observations. Keep credentials and raw diagnostics out of reports.

The optional [Codex observer](../bin/servitor-codex-quota) uses Node.js and the signed-in Codex CLI. Run it from the configured provider project with Servitor's `bin` on your path.

```sh
servitor-codex-quota | servitor resource observe codex
```

This explicitly requests [account rate limits](https://developers.openai.com/codex/app-server/) without starting a model turn. It reads the `codex` bucket by default. Pass a limit ID as the first argument for another bucket and pipe the result to the corresponding provider. Either a full primary or secondary window can exhaust the subscription. Workspace spending controls and unavailable account data produce an unknown observation. The observer never forwards raw account data.

### Report quota from an invocation

Mapped providers can write a single JSON object to `SERVITOR_QUOTA_FILE`. The observation format is the same, with `observed_at` defaulting to settlement time. A provider that discovers exhaustion only when it tries to run can write the following before exiting nonzero.

```sh
printf '%s\n' '{"version":1,"outcome":"quota_exhausted"}' > "$SERVITOR_QUOTA_FILE"
```

A typed failure supplies its own state. `quota_exhausted` implies `exhausted`. `authentication_failed` and `temporary_error` imply `unknown`. A successful call that used the last allowance can report `state` as `exhausted` without declaring a failed outcome. Omit the file if there is no evidence. Continue reporting actual usage through `SERVITOR_USAGE_FILE` when known.

If the adapter can guarantee that work never started, it can add `"not_started":true` to a failed `quota_exhausted` report. Never infer this from missing output. After settling a fresh refusal, a profile can try another route for such a call, for a stage declared read-only or for a recovery investigation. A writable call without that guarantee goes through recovery before another attempt. The failed attempt and its usage remain in the history.

The bundled Codex adapter classifies recognized terminal errors from failed executions. Generic HTTP 429 responses alone do not establish exhaustion. Model output, tool output and token counts never establish quota state.

Inspect the optional `quota` field on an attempt in `servitor run sessions RUN_ID`, `servitor resource usage --run RUN_ID` or `servitor authorization launches --id UUID`. A malformed invocation report produces an unknown diagnostic and leaves usage settlement and the provider result intact. Servitor attributes quota to the resource reserved at entry even if the mapping changes during execution.

## Report usage from an executable

For a mapped invocation Servitor supplies `SERVITOR_RESOURCE_ID`, `SERVITOR_USAGE_FILE`, `SERVITOR_RUN_ID` and `SERVITOR_ATTEMPT_ID`. Write a single JSON object to the usage file before exiting, including on failure when usage is known. Report just this attempt's consumption, excluding earlier session history. Keep workflow output on its normal channel. For example, a provider that consumed 17 credits could write

```sh
if [ -n "${SERVITOR_USAGE_FILE:-}" ]; then
  printf '%s\n' '{"credits":17}' > "$SERVITOR_USAGE_FILE"
fi
```

Use a nonempty object of nonnegative integer counters up to 15 digits each. Use lowercase metric names beginning with a letter, followed by letters, digits or underscores, up to 64 characters. Use fixed units such as microcredits for fractional costs. The file limit is 64 KiB. Zero means known zero. Omit unknown metrics.

The bundled Codex adapter reads integer counters ending in `_tokens` from `turn.completed`. Input, cached input and output are separate counters and can overlap. Servitor assigns no exchange rate between them and subscription credits. Missing usage leaves the provider's original result intact.

### Antigravity session accounting

The bundled `agy` adapter takes `input_tokens` and `output_tokens` from the final `result` event. It validates the supplied counters and atomically publishes a single report before waiting for process exit. Intermediate step counts can overlap with the final totals and are ignored. A missing counter remains unknown.

The scheduler settles the attempt when the process exits or the supervisor ends it. If a deadline interrupts the CLI after it sent its final counts, the Run retains the charge and discards the interrupted answer. A retry needs its own admission against the remaining budget. If the deadline arrives before a report is available, a measured Run can still require [reconciliation](#reconcile-a-gap).

### Codex session accounting

Codex reports cumulative totals for a resumable thread. A fresh launch reports the final totals. A continuation reports the increase since the last confirmed snapshot of that thread, even when resuming an older attempt. For example, an initial 100 tokens followed by totals of 140 and 155 produce three reports of 100, 40 and 15. Streams without a resumable thread still sum individual turns.

The adapter keeps only counters in the thread's private lock file under `$XDG_STATE_HOME/servitor/session-locks` (default `~/.local/state/servitor/session-locks`). It clears the snapshot under the lock before starting a continuation. A successful metered completion establishes the next snapshot. An interruption, unmetered continuation, malformed report or counter reset can leave a gap. On the first resume without a baseline, including after upgrade, usage remains missing and a valid completion restores tracking for the following resume. A newly appearing counter is omitted until it has a baseline. An unchanged counter reports zero.

Use the same Servitor state directory for every continuation. Work done directly in Codex or through a different state directory can appear in the next increase. Earlier ledger entries are unchanged. See the [link checker trial](reviews/live-markdown-link-checker-2026-12-15.md#accounting) for an example of historical overcounting.

## Reconcile a gap

A failed or interrupted invocation may have consumed resources. When `servitor stop` confirms termination of the reservation owner during a recorded provider attempt, it closes the attempt and marks pending usage as missing. The invocation still counts. Subscription access can continue, while a grant limited by an unknown metric still requires reconciliation. An unconfirmed interruption can leave a pending reservation holding its slot. Check the process and account evidence before supplying missing values. If an operator establishes that the attempt consumed 17 credits, they can run

```sh
printf '%s\n' '{"credits":17}' > usage.json
servitor resource reconcile "$ATTEMPT_ID" --file usage.json
```

Reconciliation records supplied counters as operator input. It cannot replace existing values or release a pending reservation while the scheduler process is alive. If a counter is still unknown, leave it unresolved. The [resource tests](../tests/resources.t) use scripted providers and a simulated scheduler.

For a measured Run, reconcile each missing **limited** counter for which you have reliable evidence. If you supply only one of two missing counters, the other still blocks the waiting attempt. Inspect `servitor authorization balance --id UUID` and `servitor action show ID` to see what remains. With a running controller, the existing retry resumes automatically once the limits are known, sufficient budget remains and all other admission checks pass. No manual retry or new grant is required.

The [live Antigravity trial](reviews/cratesplit-agy-2026-12-22.md#reconciliation-before-final-usage) used a controlled pause between model calls to establish the charge independently. An arbitrary interrupted stream can omit in-flight usage. Do not treat partial step totals as a final receipt.
