# CrateSplit · Large reports across live verification timeouts

22 December 2026 · Forge · [ServitorCLI d84f25c](https://github.com/RecursiveServitor/ServitorCLI/commit/d84f25c68c05e3a4b08afcba3e04d8a4ba234daf) · [Verification controls](../servitor.md#configure-delivery-verification) · [Retained evidence audit](report-handoff/audit.mjs)

**A live timeout and automatic retry preserved all 8,388,742 report bytes.** The retry verified the original candidate in 84 seconds. Implementation ran once. A second clean CLI clone recovered identical delivery and export receipts after cleanup and controller drain.

| Project setting | First review | Automatic retry | Delivery |
| --- | --- | --- | --- |
| 150 seconds, one repeat | Deadline reached | Deadline reached | Incomplete, export refused |
| 240 seconds, one repeat | Completed answer held until deadline | All five obligations passed | Verified |

## Trial design

Two clean installations used the version that [Servitor helped develop](servitor-self-development-2026-12-22.md). Each installation had a fresh remote clone, empty XDG configuration, cache and state directories, a new Workspace interview, a new Project and a separate local Specification repository. Forge already had an authenticated Codex CLI 0.173.0, Git, Node.js 24.23.0, Perl, SQLite and atd.

The brief used the [CrateSplit application requirements](cratesplit-init-2026-12-21.md#reproduction) and required a single private commit containing only `crates.mjs`. Implementation had to run the [unchanged fixture](report-handoff/fixture.sh) after committing, stage its exact bytes with `servitor executor put`, check the receipt, delete its scratch file and return the full commit and SHA-256 reference. The independent reviewer had to retrieve the report, regenerate it from the candidate and compare every byte through pipes. Inline transfer was prohibited. The 8 MiB payload exercises transport. The 134-byte header binds it to the commit and the 23/10 example.

Both Workspace interviews used Sol at medium effort. The operator approved the exact Spec preview in each Project. Reading the published snapshots through Git reproduced both previews byte for byte. The live Setup designer selected two stages and one allowed followup. Only implementation received Git write permission. Replaying each initialization before dispatch returned identical JSON. There were no manual workflow or profile edits.

The second installation used this command after saving the Workspace conversation named `pack`.

```sh
servitor project init CrateSplit --from pack --preset codex \
  --model gpt-6.2-sol --effort low --git-write \
  --setup-timeout-seconds 180 --setup-timeout-retries 1 \
  --verification-timeout-seconds 240 --verification-timeout-retries 1
```

The first installation used medium effort and 150 seconds for verification. The second brief also asked for grouped checks and concise output that kept binary data out of model context. These changes prevent attributing the difference in outcomes to any one setting.

## Exhausted allowance

Both live reviews in the first Project ran into the 150-second limit. The first call never reached the planned delay. The second ran without one. The supervisor recorded exit 124 and the deadline for each attempt. The first check was incomplete, the second unresolved. Servitor declined to export a deliverable. The implementation ran once. No one intervened between reviews.

A separate read-only Improvement assessment and investigation followed exhaustion. The controller drained with no reservations pending. The two interrupted reviews had no final usage reports. The single stored artifact remained readable after the controller drained.

## Second installation

Setup initially proposed a repair transition requiring the reviewer to provide `test_run`. The installer rejected the invalid transition. Setup corrected the workflow without operator edits. The implementation transition required `candidate` and `test_run`. Review received the stored report through the controller's delivery context.

## How the timeout was exercised

An isolated test environment placed a small launcher named `codex` ahead of the actual executable on PATH. The launcher passed every request through to the installed Codex CLI. Only the first read-only call whose result contract contained `verified`, `incomplete` and `unresolved` could claim the delay. An atomic directory creation made that a one-time event. On that call, after the real CLI returned successfully, the launcher recorded a digest of its answer and held the process open beyond the deadline. The retry executed the real CLI directly. No application, reviewer instruction, Servitor source, scheduler record or evidence file introduced the delay.

In the second installation Codex returned a proposed verified result 113 seconds into the first review. The SHA-256 digest of the final structured message matched the recorded output-file digest. Its five observations all passed. While the launcher was still open the controller reported zero completed checks and denied access to the deliverable. This exercises the boundary between a provider producing an answer and the scheduler accepting a completed attempt.

At 240 seconds Servitor killed the provider group, recorded the supervisor deadline and exit 124, and marked the first review incomplete with no accepted observations. Three seconds later the next review began in a fresh session. The retry completed in 84 seconds. It reported 62 passing behavioral probes, measured the exact length and SHA-256 digest, and matched the full retrieved stream to fresh fixture output. All five obligations passed.

The Project Run recorded eight model attempts and no pending reservations. Seven attempts reported usage. The supervisor killed the adapter before it wrote the interrupted review's final usage report. Its timeout receipt and the implementation report survived.

## Evidence checks

A separate observer hashed the 8,388,742-byte staged file during each implementation. The adapter removed the staging directory and its parent before review. The executor reported deleting its original scratch file. An independent export used for [sandboxed CLI tests](cratesplit/verify.mjs) was also removed. Both applications passed 109 valid and 53 invalid invocations under Node.js 24.23.0.

For each candidate the operator checked the report before timeout, during retry and after the controller drained. The stored digest matched the staged digest. The file's device, inode, length, modification time and change time stayed the same throughout. The retrieved bytes matched the fresh fixture output, the commit-specific header and every payload byte. Each review referenced the same implementation action, candidate and report. The retry began in a fresh Codex session with no source attempt.

Set `HOST` to a checkout containing the audit script, which was added after the trial. The [audit](report-handoff/audit.mjs) reads the delivery, submission, review and scheduler records and checks the stored artifact against the expected bytes without executing the application. It needs the retained Project and its XDG state. Use the matching command from each Project directory with the Servitor CLI on PATH.

```sh
node "$HOST/docs/reviews/report-handoff/audit.mjs" exhausted
node "$HOST/docs/reviews/report-handoff/audit.mjs" verified
```

The CLI itself can be a fresh clone of the pinned host.

As a negative control, the operator withheld only the binary artifact in a separate copy of the successful Project's state. Current delivery became incomplete. Both report retrieval and export failed. History retained the timeout and all five passing findings. Restoring those bytes through `servitor executor put` restored verified delivery and the audit passed again. The original state stayed intact.

## Retained identifiers

| Record | First installation | Second installation |
| --- | --- | --- |
| Project Run | `c8b3fb90-2a15-4723-8979-471b43bc93cc` | `0be25b5b-bff4-4c84-bdb6-f26964cee864` |
| Specification commit | `8572822c5243a3603f1b264279a3ca503b9dc394` | `11a0512277a2ef4c5c68d304d9a37ca12ecd8ba4` |
| Candidate | `c95f55deff3cc7157413d8d693db2d9e14ea35ce` | `d9f819931979b0eb119afcbbcbb63ce54a3aa933` |
| Implementation | `9252e240-113c-430f-9dd1-c311e37f5601` | `dc81d6ff-f1f0-4101-b67b-c9605d45d4af` |
| First review | `46e8058a-87ed-40d3-9c02-575964d414f6` | `293c0a8e-d2f1-49bb-8cb2-2377b3b3f1f1` |
| Retry | `37051bfd-5a4f-4f8d-b0da-04b32bb0ddba` | `5b50bdbf-c811-40a0-a151-010f20e3befa` |
| Report digest | `af62d51bb286505256e661145b1802e07478c158efb6dbb0cc7e0c0e4a7a407b` | `8d0b1d4663b9b036f88204891cb2c932e53325a9d3e75926a8bb34a6e55b81ee` |

Both candidates and the binary reports remain local to the trials. The private application repositories have no remote.
