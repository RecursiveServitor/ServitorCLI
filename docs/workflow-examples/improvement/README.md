# A project that changes its own formatter

From the repository root run `prove -v tests/improvement-loop.t`. The test copies this example into a temporary project, installs its workflow registry with [setup](setup), grants preview edits and submits four briefs through `servitor project brief`. It drives `servitor step` to idle after each brief. No model credentials or live deployment are involved.

The [formatter](format) writes a JSON document containing a title. Its deliberately faulty minifier removes whitespace inside strings. A checker process compares a file's decoded title with the input and logs each invocation. Full validation checks both the source and compact output, falling back to the source if needed. The executor saves the exact selected bytes and a measurement using `executor put`.

## What changes the method

On `project.quiescent`, the [observer](observe) reads the assigned snapshot, verifies new measurement references against executor traces and retrieves their artifacts. It [reuses prior evidence](../observation-cost.md) for unchanged facts and trials. The comparison covers three methods on the distinct inputs seen so far plus a known counterexample, `"two words"`. Each trial runs in a fresh directory with a minimal environment. This isolates files for trusted scripts. It provides no security boundary for untrusted code.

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

The four briefs above run serially. A measurement records the registry receipt visible at execution time. The editor changes only the preview entry point and has no deployment role.

## Who chooses, and who may write?

Run `prove -v tests/improvement-mandate.t` for the competing recommendations example. The fixtures simulate operator responses through `workflow decision respond`.

The generated registry gives economy precedence for preview trials. Setting its project-specific `priority` to `unranked` leaves a real tradeoff. Selective checking uses three calls across the first two trial inputs. Checking every output uses four and also verifies unseen titles. With no preference between these goals, the observer requests a choice. An independent brief completes while the decision is open.

The question cites a stored artifact containing the registry digest, workflow definition and revision, measured cases, choices and reasons. A repeated brief with the same comparison reuses the resolved answer from that workflow revision. The test then adds a different title. The earlier answer covered only the original comparison, so the project asks again. A project that wants a standing preference could give it broader scope.

The editor independently checks the current registry and the preview grant. The test changes the registry or withdraws the grant after apply intent, before the next controller step. Each conflict blocks that edit and preserves both judgments. No preference question is created for the conflict. A separate case withdraws the grant before the operator chooses savings. That answer changes the recommendation and the registry stays untouched.

This example leaves the conflicting action blocked. It does not automatically retry with a new baseline. It assumes cooperating local scripts and a single operator response per comparison. The grant file models permission in the fixture. The host must enforce real access limits.
