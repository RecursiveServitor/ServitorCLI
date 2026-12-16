# Agent ergonomics

ServitorCLI should let an agent dispatch work, lose its local context, and recover the same job, outcome, and reason for waiting from durable records. Keep the existing commands and the distinctions between Work, workflow visits, queue claims, jobs, runs, and provider attempts. Compose their records for inspection where an agent currently has to join them by hand. [Ownership contract](../ownership.md)

The observations below were checked against `c5558ee`. The three P1 findings were reproduced with disposable state, a mock scheduler, and a mock provider where needed. The dated updates below distinguish shipped behavior from remaining work.

## P1 · Complete submission receipts

**Shipped 16 December 2026.** [Job receipt tests](../../tests/job-receipt.t) reproduce a lost scheduler reply and let the replay start first. Both submissions now use the same persisted job ID, and the original cannot enter twice. See the [CLI contract](../cli-reference.md#scheduled-dispatch-receipts).

Previously, replay could omit the job ID or allocate another one for an ambiguous submission. A subscriber could then wait for a result under the wrong ID. The [scheduler](../../schedule) now recovers the original ID before resubmitting. A conflicting request fails without changing the receipt.

## P1 · Inspect command results and continuation runs

**Command result lookup shipped 16 December 2026.** [Run inspection](../../run) exposes the job ID, state, exit and available evidence separately from provider completion. It accepts a launch key without a cached receipt. The tests cover a command exiting 7 followed by a successful provider, a silent successful command followed by a failed provider, a pending job and a lost runner. The 15 related suites passed 431 checks.

**Remaining acceptance case.** From a fresh caller without saved launch IDs, find outstanding runs by project and parent. Confirm that the listing respects project scope. Inspect each command result and provider attempt independently.

## P1 · Replay queue settlement

After a successful `queue complete`, repeating the write with the original claim token fails with `No matching current claim`. The current row can help reconstruct what happened, but the caller has to perform another read and interpret the outcome. [Queue settlement](../../queue) · [Workflow operation receipts](../../workflow)

Give `complete`, `fail`, and `release` an operation ID and a durable receipt. Apply the settlement and write the receipt in the same transaction. An identical replay returns that receipt. Conflicting reuse and a stale claim should produce distinct results. Replaying a prior release after the item is claimed again should return the old receipt without touching the newer claim.

**Acceptance.** Lose the response after each of the three settlement operations. Recover the original receipt from a new caller, try replaying a changed payload, and verify that an old token or replay cannot settle a new claim.

## P2 · Resource-managed commands from workflow executors

**Project-owned check shipped 16 December 2026.** A leaf executor can return a declared outcome and end its visit. A [job stage](../servitor.md#return-after-a-project-check) runs the pinned command on the submitted Work candidate. The controller admits any provider return under the original Run. This covers the acceptance case below for project-authored Git workflows. Setup can also select a [named check](../servitor.md#grant-setup-a-check-on-a-retained-commit) for a retained Git commit.

`job` serializes a command for `schedule --continue`. Controller-launched scheduled executors have a zero countdown, which makes the continuation route unavailable to them. The project-owned stage uses the existing local runner and shares the `build-test` resource with scheduled jobs. [Job interface](../../job) · [Controller dispatch](../../servitor)

**Named checks shipped 16 December 2026.** The [retained commit trial](../reviews/retained-checks-2026-12-16.md) exercised an inline result and a return visit. Setup used a project grant scoped to one selection. Attempts to replace the command or borrow another selection's grant failed.

**Live comparison completed 16 December 2026.** [Sol resumed the same session](../reviews/live-executor-wait-2026-12-16.md) after the named check. Another task finished while the check ran. The return call forwarded a passing receipt.

**Direct verification shipped 16 December 2026.** [The starter comparison](../reviews/direct-verification-2026-12-16.md) used four provider visits with direct verification and five with a callback. The workflow can route exit zero, nonzero and incomplete results separately. The verifier checks the original submission and retains its own repair route.

**Acceptance.** From a zero-countdown workflow executor, submit a test command under `build-test` while another task holds the slot. The command waits for the slot, runs once, and records the result against the right visit without invoking a continuation provider. Exercise cancellation and confirm that a workspace in use remains available until the command settles.

## P2 · Explain blocked work

A queued dependent can report `ready: false` and prerequisite IDs. To find the reason it is waiting, an agent has to look up those entries and may also need the workflow, action, and run records. [Queue reads](../../queue) · [Controller inspection](../../servitor)

Provide a read-only trace from a Work ref or workflow instance. Include the pinned revision, active visit, current action or run, unmet prerequisites with their states, and evidence references. Use the existing records as the source for each fact. Make it clear when progress requires operator action, an outstanding dependency, or a retryable preparation fix.

**Acceptance.** Query a blocked dependent, an interview awaiting an answer, and a workflow visit with a preparation blocker. Each result names the reason, the relevant record, and any recorded action available to resolve it.

## P2 · Predictable machine invocation

With closed stdin, root `schedule --json` stops at the `Generation:` prompt unless the caller supplies a generation. `run show --help` exits `255`, as does an unknown run. An empty queue lookup instead returns success with empty stdout. [Scheduler argument handling](../../schedule) · [Run argument handling](../../run) · [Queue output](../../queue)

Give machine mode explicit noninteractive defaults. Make help succeed at each supported command level, provide stable error codes for invalid input, missing records, conflicts, and busy storage, and document the empty-result contract. Preserve established JSON-lines output and keep human diagnostics off machine stdout.

**Acceptance.** Invoke the machine-oriented commands with stdin closed. Exercise help, successful empty queries, malformed input, missing records, stale state, and busy storage. Verify that a caller can classify each case without parsing a prompt or an English diagnostic.

## Implementation order

1. Complete. Recover the same job ID and exact command exit code after the caller loses its response.
2. Add replayable queue settlement. Reuse the operation-receipt pattern already used for workflow transitions.
3. Build the read-only trace using the queue receipts and existing workflow job records. Fold explicit machine-mode and help behavior into the CLI changes, preserving existing consumers.
