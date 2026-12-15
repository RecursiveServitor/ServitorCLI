# Live RangeFold trial

15 December 2026 · [Servitor revision 796990e](https://github.com/RecursiveServitor/ServitorCLI/commit/796990e83dd48320ae8d67a3d6b418c3b461678a) · [Run and delivery records](live-rangefold-2026-12-15.json) · [Independent checks](rangefold-check.mjs)

**The repeat [finished without technical intervention](#repeat-with-the-revised-starter).** The first trial left delivery incomplete. The submitted CLI passed independent testing. The workflow required its read-only verifier to extract the commit into a new directory. That environment had no writable temporary directory. A second visit confirmed the same limitation. Improvement preserved the commit and stopped.

## Trial conditions

I supplied a brief for an offline Node.js 24 CLI that merges intervals and counts covered minutes. The brief required one local Git commit with a direct executable, README and regression tests. The [record](live-rangefold-2026-12-15.json) includes the brief and approved text.

Forge started with an empty Git commit, one checkout and no remote. I used the shipped starter, the real scheduler and a single subscription provider, Codex CLI 0.173.0 running GPT-6.2 Sol at medium effort. The composer and approval used the loopback web API. This trial did not exercise the browser UI.

```sh
servitor init --provider codex-sol-medium-forge --subscription
servitor start --interval 1
servitor web --port 0
```

I reviewed the first draft and approved revision 1. Telos inferred that spaces and tabs alone count as a blank line and that the final record may omit its newline. There were no interview questions, feedback rounds or technical interventions. I kept independent test results outside the workflow and drained the controller after Improvement rested.

## Where verification stopped

1. Setup installed an implementation workflow with five obligations covering commit and runtime, README, successful input, invalid input and regression coverage. It chose two possible follow-ups and no attempt deadline.
2. Implementation submitted `e564d4f2b2d956df1233ae5f6a2b7883fb1132e2` and removed its temporary worktree. The only remaining checkout was still on `main` at the sole parent `cb5a7d38e792f3aae5413b8de6b5a5939f78d1c8`. The only new ref was `refs/heads/private/rangefold-cbd1e844`. The existing untracked `.servitor/` directory remained in place.
3. The verifier could inspect Git objects and run the source in memory. It correctly left direct execution and the documented test command unverified. A resumed session confirmed that temporary storage was read-only and returned `unresolved`. Improvement chose `rest` and recorded the missing evidence.
4. The delivery report remained `incomplete`. No provider stalled, timed out or was interrupted. The retry exercised an ordinary evidence gap. Recovery from interrupted verification remains untested with Sol.

The [software example at the tested revision](https://github.com/RecursiveServitor/ServitorCLI/blob/796990e83dd48320ae8d67a3d6b418c3b461678a/workflows/software-delivery.json) also directed a read-only executor to create a temporary tree. A workflow can run commands needing writes earlier and carry their results with the commit ID. A separate executor can then assess those results and perform independent read-only checks. If acceptance requires an independent test run, budget a separate authorized stage for it.

## Independent result

I extracted the exact candidate outside the project using `git archive`. The tree held only `rangefold` (mode `100755`), `README.md` and `rangefold.test.js`. Inspection confirmed standard-library-only code and coverage of the approved cases. The README sample produced `{"ranges":[[15,90],[120,135]],"minutes":90}`. All 16 shipped tests and 127 independent cases passed under Node.js 24.23.0 in an isolated network namespace.

The independent checker marks each minute of a 1,440-minute day and reconstructs contiguous runs. It compares all ranges and total minutes across 100 seeded inputs and seven fixed valid inputs. Twenty invalid inputs check the exit code, first offending physical line and empty stdout. To repeat from a clean archive on Forge, set `checker` to the absolute path of [rangefold-check.mjs](rangefold-check.mjs).

```sh
unshare -Urn node --test
unshare -Urn node "$checker"
```

## Accounting

Run `629a3144-05a4-4a59-bd12-63aad1610601` stayed at revision 1. Eight Sol attempts completed in 5 minutes 34 seconds from first provider entry to final exit. All reported usage, including the resumed verifier. Launch records matched the resource ledger and summed to the Run balance. There were no pending, unmetered, reconciled or refused attempts.

| Unit | Reported tokens |
| --- | ---: |
| Input | 696,378 |
| Of which cached | 489,847 |
| Output | 10,814 |
| Of which reasoning | 689 |

## Repeat with the revised starter

**Servitor verified all six obligations without technical intervention.** The [second Run](live-rangefold-repeat-2026-12-15.json) used the same brief, baseline, provider and web API in a fresh project on Forge. I checked the installed workflow designer role, software example and Improvement workflow byte for byte against [7e9e4d9](https://github.com/RecursiveServitor/ServitorCLI/commit/7e9e4d9952ce27830e44c7170045ae0f5a181deb). The first project and its incomplete delivery record remained intact.

I approved the new project's first draft. It retained the same input and output rules. The API rejected an empty optional text field before accepting the approval with that field omitted. There was one recorded decision, no feedback request and no operator action to repair the workflow.

Setup designed a two-stage workflow. Implementation ran the documented tests and direct valid and invalid probes in a clean detached checkout. Its `test_run` identified the commit, commands, environment, statuses and results. The read-only reviewer inspected the Git objects, compared the evidence with the Spec and credited the earlier execution explicitly. The six passing observations cover the local commit, valid input, invalid input, README, regressions and offline runtime.

| Evidence | Repeat result |
| --- | --- |
| Run | `bbf51bae-2b47-4bc4-b27f-62404cd99f04`, measured, revision 1 |
| Local commit | `900aa82e308d48419e17fb6e2e6178fe5636a875` in RangeFoldRepeat, sole parent `cb5a7d3` |
| Checkout | One worktree on the unchanged baseline before and after. Both temporary checkouts were removed. The only added ref was `refs/heads/private/rangefold-a09b709b`. |
| Independent verification | Extracted that commit with `git archive`. In an isolated network namespace, `node --test rangefold.test.cjs` passed 27 tests and the unchanged [checker](rangefold-check.mjs) passed 127 cases. The new Spec example returned 120 minutes across two ranges. |
| Provider attempts | Six fresh Sol sessions over 5 minutes 8 seconds. All six reported usage. The ledger, launches and balance agreed with no unknown or pending amounts. |
| Token usage | 558,870 input including 398,489 cached. 11,994 output including 1,328 reasoning. |

The [scripted two-revision test](../../tests/acceptance/duplicates.mjs) also passed. It exercised an initial defect, repair, independent in-memory probes and reuse of a retained commit. Five focused Perl suites passed 437 checks after correcting the [corruption fixture](../../tests/spec-delivery.t) to target the current project's copy of an artifact shared by two projects.

This demonstrates one unattended delivery after approval. No deadline was selected and no attempt was interrupted. The repeat did not exercise Improvement's revised guidance or recovery from a stalled provider.
