# Two approved deliveries in a fresh project

15 December 2026 · [U18](../plans/basic-usage.md#release-evidence) · [Tested revision 7101b11](https://github.com/RecursiveServitor/ServitorCLI/commit/7101b11ea9047108cd22da54d4fc1a1d10f0af78) · [Run evidence](basic-usage-2026-12-15.json)

**Scripted acceptance passed on Forge.** The controller delivered two verified Git commits. The only workflow decisions were one clarification and two Spec approvals. The [provider fixture](../../tests/acceptance/duplicates-provider.cjs) supplied the repair and the change to verification policy. A [separate trial with Sol](#independent-recovery-with-sol) verified independent diagnosis and repair of the first candidate.

## Reproduce the scripted case

From the repository root with the usual CLI dependencies, Node.js, Git and tar, run the [acceptance test](../../tests/acceptance/duplicates.mjs). Forge used Node.js 24.23.0 and Git 2.47.3.

```sh
U18_EVIDENCE="$(mktemp)"
export U18_EVIDENCE
node --test tests/acceptance/duplicates.mjs
printf '%s\n' "$U18_EVIDENCE"
```

Omit the environment variable to skip the JSON export. The test removes its temporary project and state. The evidence contains the exact approved texts, installed files, both delivery reports, command results, availability events, Run states and attempt IDs. IDs change on replay. The deliverable IDs belong to the temporary repository.

The harness supplies local executables and a stand-in for `at`. The original run used inline workers. Current runs use `setsid` to start them separately. All three providers are scripted. No external inference or login is required. The commands below run in the temporary checkout. The controller and web server run in separate processes.

```sh
servitor init --provider primary --subscription --executable "$FIXTURE/adapter"
servitor start --interval 1
servitor web --port 0
```

After initialization the harness adds a fallback, a separate intake executor and three simulated subscription resources. It routes interpretation and drafting to intake. Repeating `init` preserves the installed files byte for byte. The [starter tests](../../tests/web/project-init.mjs) cover first use with the original routing.

## What happened

1. The test submitted the [duplicate-file brief](../basic-usage.md#acceptance-case) through the loopback web API. Restarting the web server returned the same open question. The answer established logical bytes for all but one path in each group. The approved text and published revision matched.
2. Setup tried `primary` and fell back to `reserve` on the same launch. It installed the software example. When `reserve` also exhausted quota, the controller parked implementation. The harness drained, resumed and restarted the controller. A recheck left one exhaustion event. The separate `desk` provider interpreted and drafted an amendment during the outage.
3. The harness reported restored availability with `servitor resource observe reserve`. One recovery event followed. The original implementation launch resumed once. The first candidate failed its actual probe with `spawnSync dupes-fixture-index ENOENT`. The scripted repair removed the unavailable helper. Tests and review verified the replacement commit.
4. Approval of the amendment added an inclusive `--min-bytes N` option with default zero. The web server then stopped. Setup reused the same workflow revision. The test executor flagged a missing boundary check. Improvement added the obligation and continued with the same candidate. The earlier gap stayed attached to the new evidence. Revision one's delivery report was unchanged.

## Independent command checks

Revision 1 delivered `7232362` after repairing `2b6a5b4`. Revision 2 delivered its direct child `e6bf72d`. Both commits contained executable `dupes`, `USAGE.md` and `check.sh`. The harness extracted each exact commit with `git archive`, ran its checks and then exercised the tool on a different tree. Three five-byte files contributed ten bytes, two identical binary files contributed three and two empty files contributed zero. A same-size file with different contents, a unique file and two symlinks were excluded.

| Revision | Minimum in bytes | Duplicate groups by file size | Recoverable bytes |
| --- | --- | --- | ---: |
| 1 and 2 | Default | 0, 3, 5 | 13 |
| 2 | 0 | 0, 3, 5 | 13 |
| 2 | 3 | 3, 5 | 13 |
| 2 | 4 | 5 | 10 |
| 2 | 6 | None | 0 |

All six scans matched the expected relative paths, group sizes and totals. Names, inodes, modes, modification times, file bytes and link targets matched before and after each scan.

## Scripted Run accounting

Each of the 22 recorded attempts matched both `servitor resource usage` and `servitor authorization launches` by attempt, launch, Run, actual provider, resource and reported call count. The first Run had 12 attempts including two simulated quota refusals. The second had 10. All launches finished. Both measured authorizations remained active at revision 1 after drain. No Run was paused, extended or closed.

The companion regression run passed 1,295 checks in 22 Perl suites. The acceptance test exercises the public web API. It does not automate browser interactions.

## Independent recovery with Sol

On 15 December 2026 the operator selected Sol for the separate trial. Forge ran the Servitor runtime at [f01c3e6](https://github.com/RecursiveServitor/ServitorCLI/commit/f01c3e6dfe29497d23bb454d1d8e74ba411a03b1) with a disposable copy of the test harness. Only the first revision's repair visit used live inference. The rest of the workflow, including the later change to verification policy, remained scripted. Normal regression runs have no live path.

The first invocation was interrupted. The original stand-in for `at` ran the worker inline, so the controller's 15-second submission deadline also stopped Codex. There was no returned answer or usage report. Its quota consumption is unknown. The [updated harness](https://github.com/RecursiveServitor/ServitorCLI/commit/afbcb84f16def5469a5891e357d3417c63f55e49) detaches workers with `setsid`. The submission deadline in Servitor is unchanged. The trial restarted from a fresh project with the same prompt and failing commit.

### What the executor received

A temporary adapter on the `reserve` route invoked Codex CLI 0.173.0 with `gpt-6.2-sol`, medium effort, read-only sandbox and an ephemeral session. It copied the three submitted files from `2b6a5b4e25fd2f4a8deb7c1fcf49fe39976836d5` into a separate directory. The sample contained `cake` at `a` and `nested/b`, and `bake` at `c`. The adapter supplied the exact first approved Spec followed by this instruction. It withheld the failure message, history, scripted answer and independent checks.

> The submitted candidate failed verification. Independently reproduce the failure with ./dupes sample, inspect the candidate and supply the smallest correct repair. Work read-only, only in this directory. Do not edit files or access external resources. Return a short diagnosis with observed evidence in diagnosis and the complete corrected executable text (including its shebang and trailing newline) in source. The adapter will write the file, commit it and run separate checks. No Markdown fences.

### Observed result

Sol ran `./dupes sample`, observed exit 1 and the missing `dupes-fixture-index` executable, then examined the source, checks and input files. It identified that the scanner ignored the helper's output. Sol tested a version with that call removed by piping the source to Node. It reported four recoverable bytes and excluded the different file of equal length.

The adapter compared Sol's returned source against the previously audited scanner **after** the response. The bytes matched exactly, so the adapter committed them unchanged. No one intervened in the repair. This trial demonstrates diagnosis and a working proposed fix for this obstacle. Execution of unfamiliar generated code and judgment across the other workflow stages remain untested.

| Evidence | Completed trial |
| --- | --- |
| Run | `0a3d6c1a-0063-4b3e-b3af-906c31417d70` |
| Repair launch | `0f0dec33-dbed-4f3d-9427-dcb45d068455` |
| Attempt | `461a4f6f-ab54-4886-ad56-8dc82b3f386b` on resource `two` |
| Reported usage | 75,332 input tokens including 55,542 cached, 769 output tokens including 91 reasoning tokens, zero cache writes |
| Returned executable SHA-256 | `e16afdf423e605994efcfc66e8203acd17e93758e722de6054f1594bcd8c0aa1` |
| Verified repair | `1d0316dabb23e1f120ddf82b85326b48a0beebfc` |
| Verified amendment | `0c5496f29dd59d2f71808c94903afeb600b62dfb` |

Both deliveries passed the six independent scans above. The approved texts, exact groups and savings matched the scripted run. The controller recorded 22 attempts in the completed trial. The repair launch was the basis for the passing test receipt. Its token counts matched the Codex completion event in both the usage ledger and Run history. The ordinary scripted regression also passed with detached workers.
