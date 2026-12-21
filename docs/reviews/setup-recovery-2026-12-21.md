# Recovering a stalled Setup visit

21 December 2026 · [LastCall trial](lastcall-2026-12-21.md) · [Operator guide](../servitor.md#recover-a-stalled-read-only-stage)

LastCall required two manual interruptions. Recovering each time meant finding the numeric visit and the current controller token. The new starter options let an operator set a deadline and retry allowance before submitting work. A failed visit now supplies the whole retry command.

## Fresh checkout

On Forge I initialized an empty Git repository with an isolated state directory and ran these commands.

```sh
servitor init --preset codex --setup-timeout-seconds 150 --setup-timeout-retries 1
servitor workflow check setup
servitor workflow check telos
servitor init
servitor status
```

Setup reported 150 seconds per attempt and one automatic retry. Telos had no timed stages. Plain initialization preserved both settings and installed zero files. The controller had no actions and Git had no refs. No model ran.

## Concurrent briefs

The [integration test](../../tests/setup-recovery.t) used the starter, an asynchronous substitute for `at` and a scripted subscription provider. The controller, scheduler, supervisor, workflow transitions and usage records ran locally. All credit values were synthetic. The test stops at workflow selection.

| Step | Evidence |
| --- | --- |
| First brief | Telos and Spec each reported one credit. An approval started Setup with an eight-second deadline and one retry. |
| Second brief | Its provider confirmed the first Setup process was alive. The interview asked for clarification and its separate Run recorded one attempt. |
| Automatic retry | The supervisor stopped both silent attempts. Setup kept the same action and exhausted the allowance. |
| Operator retry | The failure event, status, action list, action details and trace returned the same command. Repeating it returned the same receipt. Setup reached `ready` with its original approval and Run. |
| First Run after recovery | Five attempts, three reported credits, two unknown reports and no pending reservations. A late report reconciled only the matching attempt. |

The [metered test](../../tests/read-only-deadline.t) withheld the first report with a three-credit limit. Remaining credit was unknown. The second launch waited without entering the provider. Reconciling the first attempt for one credit admitted that same waiting launch. The final total was two reported credits.

## Reproduce

```sh
prove tests/project-init.t tests/project-create.t tests/setup-recovery.t tests/read-only-deadline.t
```

These checks cover interrupted installation, conflicting options, concurrent replay, grant exhaustion, a provider exiting with code 124 on its own and a retry after the allowance runs out. They do not measure live model latency or test remote job cancellation.

The Forge regression run passed 2,062 checks across 34 Perl suites and all three [web initialization tests](../../tests/web/project-init.mjs).
