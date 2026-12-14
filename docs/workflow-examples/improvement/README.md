# A project that changes its own formatter

From the repository root run `prove -v tests/improvement-loop.t`. The test copies this example into a temporary project, installs its workflow registry with [setup](setup), grants preview edits and submits four briefs through `servitor project brief`. It drives `servitor step` to idle after each brief. No model credentials or live deployment are involved.

The [formatter](format) writes a JSON document containing a title. Its deliberately faulty minifier removes whitespace inside strings. A checker process compares a file's decoded title with the input and logs each invocation. Full validation checks both the source and compact output, falling back to the source if needed. The executor saves the exact selected bytes and a measurement using `executor put`.

## What changes the method

On `project.quiescent`, the [observer](observe) reads the assigned snapshot, verifies measurement references against executor traces and retrieves the artifacts. It tries three methods on the distinct inputs seen so far plus a known counterexample, `"two words"`. Each trial runs in a fresh directory with a minimal environment. This isolates files for trusted scripts. It provides no security boundary for untrusted code.

| Initial trial | Checker calls | Damaged titles |
| --- | ---: | ---: |
| Check every output | 4 | 0 |
| Skip every post-check | 2 | 1 |
| Check output when the title contains an ASCII space | 3 | 0 |

Two separate executor launches read the same comparison. One favors fewer checks among matching outputs. The other favors checking every output. The project's preview policy tries the first recommendation and uses the cautious recommendation on observed failure. All these judgments are scripted in this example. Servitor only sees ordinary workflow transitions, artifacts and an effect.

| Brief | Method used | Calls | Observed title | Next method |
| --- | --- | ---: | --- | --- |
| Baseline | Full | 2 | `alpha` | Selective |
| Repeat | Selective | 1 | `alpha` | Selective |
| Unseen em space | Selective | 1 | `ab` | Full |
| Same em space again | Full | 2 | `a\u2003b` | Full |

The third run completes successfully while losing a character. The observer sees the discrepancy in the saved output. The fourth brief demonstrates restoration for future work. The original bad artifact remains visible and the input stays in the trial set. Counts measure checker launches on each brief. Replaying trials adds work, so these numbers establish no net speedup.

## Following the edit

The decision references both judgments and the trial. The trial references the snapshot and measurements. The [editor](edit) checks a preview grant and registry digest under a cooperative lock, then replaces the registry and receipt together. The test kills the controller after adoption but before it records the effect receipt. Recovery observes the operation ID already present. The application log contains exactly one adoption and one restoration.

Briefs run serially here. A measurement records the registry receipt visible at execution time. Concurrent edits, conflicting mandates and changes to authority need separate tests. The editor changes only the preview entry point and has no deployment role.
