# Project-owned workflow jobs

16 December 2026 · [Operator guide](../servitor.md#return-after-a-project-check) · [Test scenarios](../../tests/workflow-command.t) · [Wait comparison](executor-wait-comparison-2026-12-16.md)

A provider can finish its visit by selecting a project-defined check. Servitor runs that command on the submitted Git candidate and routes the receipt to another visit. There is no provider invocation while waiting for the build slot or the command. An ordinary inline outcome remains available.

## Execution and evidence

The project pins the program, arguments and two outcome edges when it pins the workflow policy. The job stage requires a preceding applied submission for the same Work. A synthetic candidate supplied in workflow inputs cannot replace that submission.

The local runner uses the existing launch identity, duplicate-entry lock, queue claim, workspace ownership and result publication. The command waits for the shared build/test slot before checking the executable digest, current visit, queue claim and working tree. Git checkpoints can contain uncommitted source, so the runner uses the same temporary-index snapshot as the workspace provider. The controller checks the checkpoint again before returning evidence.

A normal exit, including a failed test, follows the reported edge. The receipt contains a bounded output tail and digest. Startup failures and stale inputs take the incomplete edge. Superseding a visit cancels its job and retires the action. The existing unknown-outcome recovery path still handles a lost local runner. A return visit goes through provider admission again.

## Verification on Forge

The new suite passed eight subtests with 57 assertions. Fourteen related suites passed 456 top-level tests. The trial used a scripted provider with synthetic credits, real shell processes and temporary Git worktrees. It consumed no live model budget.

| Case | Observation |
| --- | --- |
| Authority | Static checks rejected a relative program, a reference supplying arguments, a bypass of the shared slot and a missing candidate. Generated installation rejected the command declaration. |
| Contention and restart | A separate lock holder kept the job waiting. The implementation attempt settled. Fresh controller processes observed one command and a retained workspace owner. |
| Failure and Run pause | Exit 7 reached the return visit with the original Work, Run, candidate and output digest. The Run pause held the return attempt until resume. A compatible session handle was offered. Two provider calls were charged. |
| Startup failure | A missing interpreter took the incomplete path. A program that ran and returned 127 kept its exit code. |
| Cancellation | A cancelled waiter never executed. A running check with a descendant that ignored termination was cancelled. Neither case called the provider back. |
| Obsolete evidence | An edited candidate or changed executable prevented entry. An edit after result capture but before checkpoint produced stale evidence and no ordinary return. |

## Remaining scope

The initial stage is for trusted foreground tools in a managed Git task workspace. It does not sandbox commands or supervise deliberately detached services. The synthetic trials cover controller restarts, not host loss or live model willingness to choose this outcome.

The [software delivery starter](../../workflows/software-delivery.json) uses executor-retained commits. Before extending the feature to Setup, demonstrate an isolated checkout of that exact commit with cleanup and cancellation. Then allow generated stages to reference a project-granted check by name. Keep the grant separate from the ability to design a workflow. Preserve independent delivery verification.
