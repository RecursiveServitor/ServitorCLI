# Waiting with one provider slot

16 December 2026 · [R6 investigation](executor-suspension-2026-12-16.md) · [Benchmark](../../bench/executor-wait.mjs) · [Pause and restart test](../../tests/workflow-job-wait.t)

**Let an executor finish its turn by requesting a job and a return visit.** A longer tool wait cuts repeated reads, but it occupies the provider slot throughout. Handing off the check let a second task finish during the wait in all three trials. The extra workflow steps and provider invocation made the two-task run about two seconds longer in this small example.

## Measured comparison

Run `node bench/executor-wait.mjs` on Linux. Each strategy creates a fresh project and measured Run. One provider slot is shared by two workflow instances. The first checks the same candidate with a nine-second command that prints a line and exits 7. As soon as the command starts, the driver submits the second instance. Each instance needs the same provider. A short script stands in for the provider and a local asynchronous shell stands in for the at daemon. Servitor controls the actual admissions, transitions, usage records and execution of the local stage.

Medians of three runs per strategy on Forge, in seconds except for counts.

| Strategy | Provider reads | Main provider time | Second task start delay | Both tasks done | Calls including second task |
| --- | ---: | ---: | ---: | ---: | ---: |
| Poll every second | 9 | 9.022 | 9.708 | 11.721 | 2 |
| Wait up to 15 seconds | 1 | 9.023 | 9.676 | 11.658 | 2 |
| Local stage and return | 0 | 0.038 | 1.299 | 13.651 | 3 |

- All nine executions preserved the candidate digest, exact exit status and identical output digest in transition history. The second task finished during the check only in the handoff cases. Every Run settled with zero pending attempts.
- Provider time measures time inside the main scripted provider across its visits. It excludes adapter startup, admission and settlement overhead. Start delay runs from submission of the second instance until its provider enters. Total time runs from the first controller step through observation of both terminal instances.
- Every provider call reported one synthetic credit. Reads simulate tool calls inside a provider. No live model was invoked. The comparison measures scheduling effects. It cannot establish token savings, model behavior, real provider pricing or a universal duration threshold.

## How to apply this

Keep the choice local to the work. If the executor has other useful work, it can perform it while the command runs. For a short wait where keeping the slot is acceptable, give the outer tool enough time to cover the inner read. Prefer handing back work that requires a scarce slot to be freed, durable recovery or a long wait. When a successful result determines the next step, the workflow may be able to proceed directly to verification and save the return call.

The [original continuation](../cli-reference.md#jobs-and-continuations) already runs a command and invokes a provider with its evidence. This works with delegation authority. For a workflow executor, allowing another child would leave the originating action open and would let the executor choose another provider. Preserve countdown zero.

### Proposed workflow contract

1. A workflow offers a named, project-authorized check. The executor can select that check and return its candidate and checkpoint as a complete outcome for this invocation. The task remains incomplete. The executor can also continue inline or report inability to proceed.
2. Persist the request before dispatch. Bind its stable identity to the originating action, command definition, vetted arguments, candidate, workspace and Run. Replaying a request must recover the same job. A changed request cannot reuse the same identity.
3. Settle the attempt and release provider capacity. The controller owns dispatch, command resource admission and cancellation. The workspace stays available while a command can still use it. Expose waiting, running and completion evidence to the operator.
4. Apply the result once to the originating workflow if it is still current. Preserve failure, cancellation and uncertain outcomes independently of provider exit. Use the existing Run admission rules for a return visit. A compatible session is optional. The evidence and checkpoint must suffice on their own.

The experiment used a project-defined stage. Generated workflow installation still excludes arbitrary local executors. The next acceptance case is a command that survives a lost submission reply and delivers its result exactly once. Follow it with contention, cancellation and stale-candidate cases before exposing the capability to generated workflows.
