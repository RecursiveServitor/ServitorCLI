# CrateSplit · Project initialization without profile edits

21 December 2026 · Forge · [ServitorCLI ecc055a](https://github.com/RecursiveServitor/ServitorCLI/commit/ecc055a7e094a94a02ea60cde10882741fe5fc54) · [Initial provider settings](../servitor.md#choose-the-initial-project-route)

**The first candidate reached verified delivery with no profile edits.** Only implementation received Git write permission. The [export](cratesplit-init/crates.mjs) passed 324 independent sandboxed executions across two Node versions.

## What changed

In the [first CrateSplit trial](cratesplit-2026-12-21.md), I edited the default Project route in `.servitor/executors.json` before starting. This repeat supplied those same settings on the command line. I reused the original two operator messages and the [independent Node harness](cratesplit/verify.mjs). Sol conducted another interview and generated a fresh specification and delivery workflow.

I cloned the remote commit into a new private directory with empty XDG configuration, state and cache locations. Forge supplied Git 2.47.3, Perl, SQLite, Node 24.23.0, atd and an authenticated Codex CLI 0.173.0. The independent lower-bound run used the separate Node 22.24.0 installation from the first trial. The trial covered a fresh Servitor installation on an already provisioned machine.

## Reproduction

The initial message in `idea` was

> I pack mail-order items. I need a single offline file crates.mjs run as node crates.mjs ITEMS CAPACITY with Node 22+, no dependencies. Print one line exactly like "full=2 loose=3 crates=3" for 23 items and capacity 10. Full counts completely filled crates, loose counts leftover items, and crates is total containers needed, including a partial one if needed. No extra container for an exact multiple. No file writes or network. Ask me to settle the input limits, zero and error behavior before drafting.

Telos asked about input ranges, zero and failure handling. I used the original `reply`.

> Use exactly two arguments, canonical ASCII decimal integers (no leading zeros except "0", no sign, spaces or other characters). ITEMS 0 through 1000000, CAPACITY 1 through 1000000 inclusive. Zero items means all three counts zero. Success writes exactly the format given with one LF, empty stderr and exit 0. Any invalid input or wrong argument count writes exactly "Invalid input" followed by one LF to stderr, empty stdout and exit 2. That settles all choices. Please draft now.

```sh
servitor workspace init --model gpt-6.2-sol --effort medium
servitor workspace telos --id pack --file idea
servitor workspace telos --id pack --expected 1 --file reply
servitor workspace telos --id pack --expected 3 --save
servitor project init CrateSplit --from pack --preset codex \
  --model gpt-6.2-sol --effort medium --git-write \
  --setup-timeout-seconds 150 --setup-timeout-retries 1
```

The sequence numbers above belong to this interview. Use the actual returned values on a new run.

The creation receipt and the installed profile both contained one Codex route with the chosen model, medium effort and the boolean Git grant. Repeating the command returned byte-identical JSON. Changing only `--git-write` to `--no-git-write` failed with a creation request conflict, empty stdout and the original profile intact. There was still one Project Run and no provider launches.

I checked the Telos, Spec, Setup and Improvement workflows before running `servitor start` from the Project directory. Their routes carried the model and effort without Git write permission. I reviewed the proposal and submitted the approval through the CLI against the exact decision subject and visit.

The decision preview, stored publication and document from `project open` were byte-identical. Git history and the Workspace agreed on revision 1 at `d04db5c42137d61e2de2233edd1e123aa1f47556` and digest `sha256:5ca63005cf712252317f682455a5afac1097f75251f4927e710bb382faf71edb`. Both Git reads left approval unverified.

## Which launches received the grant

I checked `servitor workflow check implementation` and the controller's recorded `actual_executor_route` for every provider visit. Setup installed and selected a workflow with a Git commit requirement for implementation. The local capability probe reported `git_commit` as `exercised`. Both design visits finished within the 150-second limit.

| Visit | Calls | Model | Effort | Git write granted |
| --- | ---: | --- | --- | --- |
| Telos interpretation | 1 | gpt-6.2-sol | medium | No |
| Specification draft | 1 | gpt-6.2-sol | medium | No |
| Setup design | 2 | gpt-6.2-sol | medium | No |
| Implementation | 1 | gpt-6.2-sol | medium | Yes |
| Independent review | 1 | gpt-6.2-sol | medium | No |

The script checked the actual route on all six launches. Improvement never ran. The Project’s executor profile retained SHA-256 `7db660bcc3203d210bb121ff49312bd4d40e6b84b481a5afe953990846b1ff03` after publication, delivery and another creation replay. The final replay returned the same Project, specification, brief, initial route and Run. Only the specification state changed from draft to published.

## Verified output

Servitor declined an early export and created no output directory. Implementation then submitted commit `39bbcfeb3d0f7d8eaff12d6a83bfc47131d1a878` on `private/crates-initial`. The separate reviewer reported 116 probes and passed all eight obligations. Coverage included file layout, runtime constraints, the six examples, boundaries, invalid ranges, malformed representations, argument count and exact output. I drained the controller once the delivery was verified.

```sh
servitor project deliveries
servitor project deliverable
servitor project deliverable --open ../review
servitor project deliverable --export ../release
```

The detached review checkout had a clean index, no remote and the verified commit as HEAD. The receipt's guarded Workspace mapping resolved the private branch to that same commit. The export held only the 657-byte [crates.mjs](cratesplit-init/crates.mjs). Its bytes matched the committed blob and the review checkout. SHA-256 was `73900af6d8a0a114d35da149572163fe5f227e7e072de10f56d52d56efd58838`. Neither trial repository was pushed.

I ran the original trial’s Node harness against the candidate and then against the exported program in a read-only sandbox. For each of Node 22.24.0 and 24.23.0, the export passed 109 valid cases and 53 invalid cases with exact stdout, stderr and exit status. To repeat from the ServitorCLI checkout with either Node version and the Codex CLI on Linux, run

```sh
node docs/reviews/cratesplit/verify.mjs docs/reviews/cratesplit-init/crates.mjs --sandbox
```

## Evidence retention

The implementation reported that its Node harness hit a subprocess permission error. The implementation and review executors used temporary Python harnesses. The delivered program and the separate replay used only Node. The implementation's `test_run` was an absolute path in the temporary trial directory. Review had access to that file and produced separate observations. The path alone would not preserve the original 59,338-byte log after cleanup.

I extracted the argument vectors and process results, checked every reported tuple against its expectation and reproduced all 142 on the export with Node 24.23.0. The [case records](cratesplit-init/cases.jsonl) preserve the arguments, stdout, stderr and exit codes for all 19 valid and 123 invalid cases. The original log's SHA-256 was `32b171b31f4ad949dbec3c6b11bf641125a42f618af850ddea84269ed548eaf5`. These cases overlap with the independent harness and are counted separately.

## Comparison

| Measure | First trial | CLI settings |
| --- | ---: | ---: |
| Manual profile edits | 1 | 0 |
| Approval to acceptance | 242 seconds | 281 seconds |
| Verified obligations | 7 of 7 | 8 of 8 |
| Independent sandboxed export checks | 324 of 324 | 324 of 324 |
| Workspace provider attempts | 2 | 2 |
| Project provider attempts | 6 | 6 |
| Project input tokens reported | 754,734 | 649,679 |
| Project cached input tokens reported | 570,779 | 483,456 |
| Project output tokens reported | 14,996 | 13,919 |

Both Runs ended with zero pending provider attempts. The obligation breakdown was generated afresh. The two samples show that the manual edit was avoidable. They do not establish a performance difference.

The regression run passed 747 tests in 11 suites. A separate [capability scenario](../../tests/direct-verification.t) passed all 25 assertions, including a blocked implementation without a suitable route, recovery under the original Run and a read-only verifier.

The next acceptance case should check whether test evidence can be recovered after the original scratch directory disappears. Preserve the link to the exact candidate and keep the reviewer’s own observations separate from implementation reports.
