# Agent ergonomics

ServitorCLI should let an agent dispatch work, lose its local context, and recover the same job, outcome, and reason for waiting from durable records. Keep the existing commands and the distinctions between Work, workflow visits, queue claims, jobs, runs, and provider attempts. Compose their records for inspection where an agent currently has to join them by hand. [Ownership contract](../ownership.md)

The observations below were checked against `c5558ee`. The three P1 findings were reproduced with disposable state, a mock scheduler, and a mock provider where needed. The dated updates below distinguish shipped behavior from remaining work.

## P1 · Complete submission receipts

**Shipped 16 December 2026.** [Job receipt tests](../../tests/job-receipt.t) reproduce a lost scheduler reply and let the replay start first. Both submissions now use the same persisted job ID, and the original cannot enter twice. See the [CLI contract](../cli-reference.md#scheduled-dispatch-receipts).

Previously, replay could omit the job ID or allocate another one for an ambiguous submission. A subscriber could then wait for a result under the wrong ID. The [scheduler](../../schedule) now recovers the original ID before resubmitting. A conflicting request fails without changing the receipt.

## P1 · Inspect command results and continuation runs

**Command result lookup shipped 16 December 2026.** [Run inspection](../../run) exposes the job ID, state, exit and available evidence separately from provider completion. It accepts a launch key without a cached receipt. The tests cover a command exiting 7 followed by a successful provider, a silent successful command followed by a failed provider, a pending job and a lost runner. The 15 related suites passed 431 checks.

**Launch discovery shipped 16 December 2026.** [Run listing](../cli-reference.md#find-scheduled-launches) recovers outstanding launches by project and direct parent. [Fresh-process tests](../../tests/run-list.t) discard receipts, recover a command exit of 7 and a provider exit of 0, and identify an unavailable result after the runner disappears. Project ownership survives worktree cleanup.

## P1 · Replay queue settlement

**Shipped 16 December 2026.** [Queue settlement](../cli-reference.md#recover-a-lost-queue-settlement-reply) accepts a project-scoped operation ID on `complete`, `fail` and `release`. A successful change and its receipt commit together. The [recovery tests](../reviews/queue-settlement-2026-12-16.md) cover lost replies, conflicting reuse, concurrent calls, rollback and a newer owner. The controller retains the operation ID with each new queue submission.

## P2 · Resource-managed commands from workflow executors

**Project-owned check shipped 16 December 2026.** A leaf executor can return a declared outcome and end its visit. A [job stage](../servitor.md#return-after-a-project-check) runs the pinned command on the submitted Work candidate. The controller admits any provider return under the original Run. This covers the acceptance case below for project-authored Git workflows. Setup can also select a [named check](../servitor.md#grant-setup-a-check-on-a-retained-commit) for a retained Git commit.

`job` serializes a command for `schedule --continue`. Controller-launched scheduled executors have a zero countdown, which makes the continuation route unavailable to them. The project-owned stage uses the existing local runner and shares the `build-test` resource with scheduled jobs. [Job interface](../../job) · [Controller dispatch](../../servitor)

**Named checks shipped 16 December 2026.** The [retained commit trial](../reviews/retained-checks-2026-12-16.md) exercised an inline result and a return visit. Setup used a project grant scoped to one selection. Attempts to replace the command or borrow another selection's grant failed.

**Live comparison completed 16 December 2026.** [Sol resumed the same session](../reviews/live-executor-wait-2026-12-16.md) after the named check. Another task finished while the check ran. The return call forwarded a passing receipt.

**Direct verification shipped 16 December 2026.** [The starter comparison](../reviews/direct-verification-2026-12-16.md) used four provider visits with direct verification and five with a callback. The workflow can route exit zero, nonzero and incomplete results separately. The verifier checks the original submission and retains its own repair route.

**Acceptance.** From a zero-countdown workflow executor, submit a test command under `build-test` while another task holds the slot. The command waits for the slot, runs once, and records the result against the right visit without invoking a continuation provider. Exercise cancellation and confirm that a workspace in use remains available until the command settles.

## P2 · Explain blocked work

**Shipped 16 December 2026.** [Trace a Work revision or instance](../cli-reference.md#explain-blocked-work) to find the pinned visit, controller action, launch, unmet inputs and evidence references. The trace uses the same prerequisite projection as the canvas. A recorded interview or feedback request identifies the operator. Technical recovery stays with Servitor.

[Focused checks](../../tests/work-trace.t) cover transitive failures, prototype feedback, old revisions, project isolation and read-only inspection. Integration cases exercise the [preparation retry](../../tests/servitor-schedule.t), [shared job slot](../../tests/workflow-command.t) and [suspended return](../../tests/workflow-job-wait.t).

All 682 checks passed across 16 suites. Two additional probes ran on Forge with disposable state. Answering an interview during inspection advanced the visit from 1 to 2. The trace discarded the obsolete question and exited 75 with empty stdout. A fresh query showed visit 2. Holding an exclusive workflow database lock through the SQLite timeout also returned 75 with empty stdout. Inspection succeeded after release.

## P2 · Predictable machine invocation

**Scheduled launch inspection shipped 16 December 2026.** With closed stdin, root `schedule --json` defaults to generation 0. [Run inspection](../../run) supports subcommand help and distinguishes invalid arguments (2), unknown IDs (44), busy storage (75) and successful empty queries (0). On Forge, 744 checks across 22 suites passed, including 74 launch discovery checks. A separate probe held an exclusive SQLite lock through the timeout. The list command exited 75 with empty stdout.

Give machine mode explicit noninteractive defaults. Make help succeed at each supported command level, provide stable error codes for invalid input, missing records, conflicts, and busy storage, and document the empty-result contract. Preserve established JSON-lines output and keep human diagnostics off machine stdout.

**Acceptance.** Invoke the machine-oriented commands with stdin closed. Exercise help, successful empty queries, malformed input, missing records, stale state, and busy storage. Verify that a caller can classify each case without parsing a prompt or an English diagnostic.

## Implementation order

1. Complete. Recover the same job ID and exact command exit code after the caller loses its response.
2. Complete. Recover queue settlements with the original operation ID.
3. Complete. Find outstanding launches from a fresh caller by project and parent.
4. Complete. Explain blocked work from the existing workflow, queue, job and controller records.
5. Finish predictable machine invocation across the remaining command families, preserving existing consumers.
