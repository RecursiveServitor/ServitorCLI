# CrateSplit delivery with Gemini Neon Medium

22 December 2026 · Forge · [Trial host f87c0ec](https://github.com/RecursiveServitor/ServitorCLI/commit/f87c0ec3fd72bc5bc57ca860a8e9d61005527e56) · [Cleanup fix 6175f5a](https://github.com/RecursiveServitor/ServitorCLI/commit/6175f5a26408c18059ad02a2cc4bef166f95df8d)

**One implementation survived a 180-second review timeout.** The automatic retry verified the same commit and all 8,388,742 report bytes in a fresh session in 75 seconds. The Workspace and Project used only Antigravity CLI 1.6.1 with `gemini-4-neon-medium`. All eight scheduler attempts recorded this route. Only implementation received Git write access.

## Clean installation

An earlier [installation](https://github.com/RecursiveServitor/ServitorCLI/commit/ca7d7b9281e3881db31ff936dd626b8927b09631) stopped before delivery. A headless command was denied during Project interpretation. We drained that controller, enabled the Servitor command for read-only Project planning and started over in a fresh remote clone with empty XDG configuration, cache and state directories. The machine already had an authenticated agy CLI. A test stub blocked Codex launches.

The trial used the [same CrateSplit requirements and binary fixture](cratesplit-live-timeout-2026-12-22.md#trial-design) as the prior trial. The brief specified the agy adapter, quoted Bash commands and private scratch under `TMPDIR`. After saving the Workspace conversation as `pack`, the operator created the Project with these settings.

```sh
servitor workspace init --preset agy
# Conduct and save the Workspace interview as pack before Project creation.
servitor project init CrateSplit --from pack --preset agy --git-write \
  --setup-timeout-seconds 220 --setup-timeout-retries 1 \
  --verification-timeout-seconds 180 --verification-timeout-retries 1
```

Project initialization replay returned identical JSON. A separate Workspace reopened the local Specification repository from Git and reproduced the 13,275-byte approval preview exactly. Setup generated and installed the workflow without manual edits. The Git probe exercised a disposable commit. The submitted private branch contained only `crates.mjs`. Its working tree had no application changes. Servitor's own untracked configuration remained outside the commit. There was no application remote.

## What the timeout tested

The isolated launcher forwarded each request to the real agy executable. For the first read-only contract with `verified`, `incomplete` and `unresolved` outcomes, it streamed the real answer through and delayed process exit. An external observer matched the attempt ID to the trial database and disarmed the delay before the retry. This deliberately tested interruption after an answer was produced. It gives no estimate of typical timeout frequency.

| Time from first review launch | Observation |
| --- | --- |
| 63 s | Gemini returned a proposed pass. While the process stayed open, Servitor showed zero accepted checks and refused export. |
| 180 s | The supervisor ended the process group with exit 124. The first check was incomplete, with no accepted observations. |
| 182 s | A fresh review began under the same authorization and retained the original submission. |
| 257 s | The retry passed all three obligations covering Git and code constraints, report handoff and CLI behavior. |

The retry reported 46 passing CLI cases. A separate [test runner](cratesplit/verify.mjs) passed 109 valid and 53 invalid invocations on Node.js 24.23.0. The Project Run finished with seven attempts, six token reports, one unknown usage record for the interrupted call and no pending reservations. The Workspace interview was a separate Run.

## Evidence after cleanup

An observer hashed the staged report during implementation. The implementation scratch directory, the report staging directory, the attempt spool and the independent application export were removed before the first review began. Before timeout, while the answer was held, during retry and after drain, the report's device, inode, size, modification time and change time were unchanged. Each retrieval matched the staged digest, the 134-byte commit-specific header, all 8 MiB of payload and fresh [fixture output](report-handoff/fixture.sh).

The interrupted reviewer on f87c0ec left its private temporary directory behind because the process group was killed. The operator checked the marker against the attempt ID and removed the directory before the final audit. The [follow-up fix](https://github.com/RecursiveServitor/ServitorCLI/commit/6175f5a26408c18059ad02a2cc4bef166f95df8d) puts managed structured prompts and scratch inside the scheduler spool. A [forced-deadline regression](../../tests/read-only-deadline.t) used the real supervisor and adapter with a simulated CLI to verify automatic cleanup and retention of the session identifier.

A second clean clone at 6175f5a reproduced the delivery and deliverable receipts byte for byte, ran the [audit](report-handoff/audit.mjs) and exported the exact application file. In a disposable copy of the state, withholding the report changed delivery to incomplete and blocked retrieval and export. The timeout receipt and all three passing observations remained. Restoring the original bytes with `servitor executor put` restored verified delivery. The original state passed the audit again.

Run `node "$HOST/docs/reviews/report-handoff/audit.mjs" verified` from the retained Project with its XDG state and `servitor` on PATH. The application and report remain private to the trial.

| Record | Identifier |
| --- | --- |
| Project Run | `b56227b6-5174-4533-95ff-a56797d8427c` |
| Specification commit | `f1bd440e6611d011aeff7f0162f4be4f2f29a497` |
| Candidate | `5541018b73fe5d5ee3d3d97715b546b41f3c796e` |
| Implementation | `da77d869-91f8-4bfd-a9eb-938b86d1642e` |
| First review | `3a08318a-6047-476b-b7fe-3fb03969cc49` |
| Retry | `db52f3ee-904f-40d9-85d5-65be2eafc643` |
| Report SHA-256 | `a231be505ff07c191b32487e5eeb03155cd632b063957d6d7722d16f989974ad` |

## Follow-up · Metered verification after a timeout

A [follow-up trial at 3ceffd6](https://github.com/RecursiveServitor/ServitorCLI/commit/3ceffd6b435f069d8df7fee8cb85b2f87919d451) verified that a final token report survives a deadline even when the answer is discarded. The earlier trial's unknown usage remains unchanged.

A fresh remote clone, empty XDG directories and a local copy of the candidate isolated this trial from the previous Run. Local fixtures selected the existing workflow and submitted the retained commit with a regenerated report matching the original digest. Only the two independent reviews used live Gemini Neon Medium sessions. Both shared a dedicated measured resource with limits of 150,000 input tokens and 40,000 output tokens.

| Attempt | Input tokens | Output tokens | Scheduler outcome |
| --- | ---: | ---: | --- |
| First review | 30,367 | 7,485 | Timed out at 150 seconds, exit 124 |
| Automatic retry | 29,285 | 7,211 | Verified in 76 seconds, exit 0 |
| Run total | 59,652 | 14,696 | Two reports per counter, no unknowns |
| Remaining | 90,348 | 25,304 | No pending reservations |

The trial launcher forwarded the live stream and saved the final counters separately for comparison. It held the first process past the deadline and allowed two seconds on retry to record the comparison data. The first proposed answer arrived while the attempt was pending. Servitor had the complete usage receipt, showed no accepted checks and refused export. After the deadline, the Run charged the first attempt once and admitted a fresh review under the original grant without reconciliation or a top-up. The scheduler removed both private scratch directories and their parent spools.

The retry passed all three obligations. The report's identity, timestamps and 8,388,742 bytes stayed unchanged. The exported application matched the retained commit. Increasing the expected input count by one in a separate copy made the audit fail on the first attempt.

The [audit](report-handoff/audit.mjs) can check both raw counter pairs against the individual receipts, total charges, unknown counters and remaining budget. Run it from the retained metered Project with its XDG state. Set `HOST` to a ServitorCLI checkout containing the updated audit.

```sh
node "$HOST/docs/reviews/report-handoff/audit.mjs" verified --agy-usage \
  <(echo '{"usage":{"input_tokens":30367,"output_tokens":7485}}') \
  <(echo '{"usage":{"input_tokens":29285,"output_tokens":7211}}')
```

| Record | Identifier |
| --- | --- |
| Measured Run | `781e1c4c-6b63-4edb-abb1-e5ba21dd9ce8` |
| Timed-out attempt | `61a8d3c4-6ecf-478a-bf71-0f24bd5b634c` |
| Retry attempt | `e5b1550d-c61e-41af-8cd5-3d37e51b98c5` |

## Reconciliation before final usage

On 22 December 2026 a [fresh clone at dc76e67](https://github.com/RecursiveServitor/ServitorCLI/commit/dc76e6751f97d88244ce700082614c03d01f8a92) repeated the metered replay with the same private candidate, 8,388,742-byte report, limits and one permitted repeat. Local fixtures selected the workflow and submitted the candidate. Both reviews used Gemini Neon Medium through agy 1.6.1.

**The original retry resumed automatically when the last missing counter was reconciled.** The controller ran continuously. The test required no manual retry, quota increase or effective change to the implementation.

### Establishing the first charge

A trial-only launcher asked the first reviewer to check a readiness gate before examining the application. After the first model response completed and the terminal tool entered the gate, the launcher suspended its own agy child with `SIGSTOP`. The external observer checked the process state and released the terminal gate. The CLI stayed stopped until Servitor's supervisor killed the group at 150 seconds with exit 124.

The redacted trace contained a session start, one user input, one completed model response with 20,150 input and 301 output tokens, and an active tool. No other model call began. The observer checked that the trace stayed unchanged and no terminal result, usage file or answer appeared before termination. The session identifier matched the interrupted scheduler attempt. The completed response counters supplied the operator's reconciliation evidence in this controlled case. In a separate control and the successful retry, completed response counts agreed with the respective CLI totals. An arbitrary mid-generation timeout can leave unobserved consumption. Servitor continues to treat such usage as unknown.

### Admission and settlement

| Intervention | Observed behavior |
| --- | --- |
| Supply input usage while active | Rejected because the attempt was still active. |
| Wait for deadline | Both limited counters were unknown. The automatic retry entered `admission_wait` with no provider attempt. |
| Reconcile input only | Input balance became 129,850. Output remained unknown. The waiting action recorded `admission_changed`. |
| Submit input a second time | Rejected as already reported. No additional charge. |
| Reconcile output | The same admission entry recorded `admission_resuming`. A fresh live session verified the delivery in 57 seconds. |

| Review | Input tokens | Output tokens | Evidence |
| --- | ---: | ---: | --- |
| Interrupted | 20,150 | 301 | Operator reconciliation |
| Retry | 27,328 | 7,686 | Final agy result |
| Total | 47,478 | 7,987 | Two attempts, one reconciled, none pending or unknown |
| Remaining | 102,522 | 32,013 | Original allocation unchanged |

Export was blocked while usage was missing, partially supplied and during retry. Both scratch directories and their parent spools were removed automatically. The retry passed all three obligations, including 51 CLI cases. The report's file identity, timestamps and contents remained unchanged through reconciliation and drain. The export matched the committed application. Changing the expected reconciled input by one token in a separate evidence copy made the audit fail.

The [regression test](../../tests/read-only-deadline.t) covers the partial and complete reconciliation paths. From the retained Project with its XDG state, run the [audit](report-handoff/audit.mjs) with the operator record and the captured retry counters. It checks the admission history, attempt identities, charge sources, Run balance and delivery evidence.

```sh
node "$HOST/docs/reviews/report-handoff/audit.mjs" verified \
  --agy-reconciliation ../first.reconciled ../gate/retry.native
```

| Record | Identifier |
| --- | --- |
| Measured Run | `57535427-297e-4e11-aeb3-e54724073dc4` |
| Timed-out attempt | `a998d339-b4ea-464a-8108-d769ad2c052b` |
| Suspended and resumed action | `1883d16e-8002-4525-8635-e140ff9f5ab6` |
| Retry attempt | `ba16ad9d-8529-491c-b1e4-2600edda547c` |
