# Two approved deliveries in a fresh project

15 December 2026 · [U18](../plans/basic-usage.md#release-evidence) · [Tested revision 7101b11](https://github.com/RecursiveServitor/ServitorCLI/commit/7101b11ea9047108cd22da54d4fc1a1d10f0af78) · [Run evidence](basic-usage-2026-12-15.json)

**Scripted acceptance passed on Forge.** The controller delivered two verified Git commits. The only workflow decisions were one clarification and two Spec approvals. The [provider fixture](../../tests/acceptance/duplicates-provider.cjs) supplied the repair and the change to verification policy. Independent executor diagnosis remains untested.

## Reproduce

From the repository root with the usual CLI dependencies, Node.js, Git and tar, run the [acceptance test](../../tests/acceptance/duplicates.mjs). Forge used Node.js 24.23.0 and Git 2.47.3.

```sh
U18_EVIDENCE="$(mktemp)"
export U18_EVIDENCE
node --test tests/acceptance/duplicates.mjs
printf '%s\n' "$U18_EVIDENCE"
```

Omit the environment variable to skip the JSON export. The test removes its temporary project and state. The evidence contains the exact approved texts, installed files, both delivery reports, command results, availability events, Run states and attempt IDs. IDs change on replay. The deliverable IDs belong to the temporary repository.

The harness supplies local executables and a synchronous stand-in for `at`. All three providers are scripted. No external inference or login is required. The commands below run in the temporary checkout. The controller and web server run in separate processes.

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

## Run accounting and remaining evidence

Each of the 22 recorded attempts matched both `servitor resource usage` and `servitor authorization launches` by attempt, launch, Run, actual provider, resource and reported call count. The first Run had 12 attempts including two simulated quota refusals. The second had 10. All launches finished. Both measured authorizations remained active at revision 1 after drain. No Run was paused, extended or closed.

The companion regression run passed 1,295 checks in 22 Perl suites. The acceptance test exercises the public web API. It does not automate browser interactions.

**Open trial.** Give an authorized executor the approved Spec and a failing candidate in a disposable project. Withhold the scripted provider, diagnosis and repair. Record the observed failure, the evidence the executor cited, the chosen action and any operator intervention. Recheck the result against the independent tree. A diagnosis alone establishes only the investigation step. The milestone plan grants no provider spending.
