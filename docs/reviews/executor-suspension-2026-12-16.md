# Waiting for commands without repeated model calls

16 December 2026 · [R6 trial](live-r6-development-2026-12-16.md) · [Executable experiment](../../tests/workflow-job-wait.t) · [Command receipts](../plans/agent-ergonomics.md)

**Use a longer tool wait for short commands and a workflow transition for durable waits.** The current controller can release the provider, observe a local executor and return to the same workflow with evidence. A return visit gets a fresh admission decision. No new runtime behavior shipped with this investigation.

## What happened in R6

The [Run](live-r6-development-2026-12-16.json) recorded one implementation attempt. The repeated waits happened inside that Codex session, where the controller sees one provider process. I inspected the implementation session on Forge, grouped tool calls by type and associated each with the next increase in cumulative usage. Each row counts calls made by the model. A single process check can read several processes.

| Implementation activity | Calls | Input | Cached input | Output |
| --- | ---: | ---: | ---: | ---: |
| Outer tool wait | 40 | 3,098,989 | 3,091,951 | 1,844 |
| Tool call containing a process read (`write_stdin`) | 9 | 683,443 | 677,466 | 1,094 |
| Other tools | 23 | 1,336,795 | 1,267,106 | 8,098 |
| Remaining usage update | — | 82,832 | 82,829 | 1,650 |

Three reads of the running `tests/spec-delivery.t` process asked for 30 seconds each. Their enclosing tool calls yielded after one second. Matching the returned cell IDs to subsequent waits gives **10, 10 and 11** one-second waits on those three calls. This accounts for 31 of the 40 outer waits. The executor also did useful work while tests ran. Keep the ability to start a command and work on something else.

The 49 calls associated with waiting account for 2,938 of 12,686 implementation output tokens and 3,782,432 input tokens, including 3,769,417 cached. Only 13,015 of those input tokens were uncached. These are associations. Some reads fetched useful results, and a resumed visit would also consume tokens. Actual savings require a comparison run. The separate five-minute gap after cleanup has no established cause. Silence alone gives no evidence that a visit can be safely replayed.

## What works today

Run `prove -v tests/workflow-job-wait.t`. The test uses a temporary project, a scripted provider, a local shell in place of the scheduler and a measured Run with two synthetic credits. Each `step` starts a new controller process.

1. The provider returns a candidate and requests a check through an ordinary workflow outcome. The attempt settles for one credit.
2. A project-defined local executor starts once. Three further controller steps see the outstanding work without invoking the provider. The controller still checks local state.
3. Pause spending, then release the check. The child exits 7. The wrapper succeeds in reporting that exit as evidence. The return visit parks in `admission_wait` with one credit left.
4. Resume spending. The same workflow receives the original candidate and exit 7 in a different attempt under the same Run. Total usage is two credits. The check ran once.

Both cases passed all 15 assertions. One offered the original session handle to the adapter. The other continued with workflow references alone. Both rejected a nested `job | schedule --continue` at countdown zero. The related five suites passed 94 top-level tests, including the two subtests above.

The experiment proves a handoff **between visits**. It uses a symbolic candidate, a controlled child process and a scripted provider. It does not test a real model's choice to yield, an interrupted machine, a live Codex session resume, job cancellation or an actual Git workspace lease. The final state acknowledges receipt of a failing test. A delivery still needs its own successful verification.

## Why these boundaries matter

- [Local runner](../../lib/ServitorRunner.pm) detaches the wrapper, fences launch and publishes a result. A missing result after the runner disappears yields an unknown state. A wrapper that exits nonzero gives an executor error. Report ordinary test failures explicitly so the workflow can repair them.
- [Dispatch](../../lib/WorkflowDispatch.pm) can find an applied attempt on the same instance and visit with matching work, candidate, provider, route and role binding. [Provider loop](../../lib/provider-loop) checks adapter identity. [Codex](../../lib/codex-session) starts another invocation for session resume. Carry the checkpoint and evidence in the workflow even when the previous session is available.
- [Controller dispatch](../../servitor) starts workflow providers at countdown zero. [Schedule](../../schedule) pairs a job with another provider invocation and runs the command before that provider's admission check. Increasing the countdown grants delegation and leaves the original visit unresolved. Freezing a process also leaves its attempt open and gives no durable result.
- [Generated workflows](../../lib/WorkflowCatalog.pm) may use granted profiles and decisions. They cannot install arbitrary local executors. The test uses a project-owned policy. A local command needs its own authority and resource controls. A Run pause controls provider spending. It allowed the already running local check to finish.
- Operator interviews and prototype feedback remain deliberate workflow decisions. Waiting on a test needs no operator decision. A technical failure should route to repair or an explicit incomplete outcome.

## Next comparison

1. **Measure the cheap change first.** On a fixed candidate, start the same test and let the executor continue independent work. Once only the test remains, compare short polling with a bounded wait whose outer deadline covers the inner read plus overhead. Record tool calls, elapsed time, output, cached and uncached input, result fidelity and time occupying a provider slot. Keep provider-specific instructions in the adapter or trial configuration.
2. **For waits that need to survive restarts or release capacity**, compare the same command in a project-owned local stage. Preserve the workspace and immutable candidate. Route success directly to verification where possible. Return failure evidence to implementation. Measure the extra admission, prompt and session costs. Include a second eligible task to demonstrate actual capacity release.
3. **Before exposing this to Setup**, implement the [receipt and command-only acceptance cases](../plans/agent-ergonomics.md). Allow selection of a project-granted check by name with validated inputs. Pin its definition, candidate, workspace, Run and originating visit. Use the existing build/test slot. Persist an idempotent request, bounded output reference, exit status and distinct cancellation or unknown outcome. Recheck applicability before consuming the result. Prove a duplicate wake, cancellation while queued, interrupted execution, a stale candidate and a paused or exhausted Run cannot cause duplicate work or unauthorized spending. Show queued, running and returning states in the trace.
4. Consider a general mid-visit suspension protocol only if those paths leave a measured gap. It would need a cooperative yield with a durable continuation, settled usage, released capacity and a separately admitted return. A session handle alone cannot supply that contract.
