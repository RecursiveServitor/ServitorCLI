# How much work do the observers repeat?

Run `prove -v tests/improvement-loop.t tests/route-search.t` from the checkout. The [probe](../../tests/ObservationProbe.pm) runs just the formatter comparison and route benchmark twice per assigned snapshot. Separate processes receive the same request. One rebuilds its report from the original facts and one can reuse a previous report. The probe compares the entire emitted outcome and report ref before returning a single result to the workflow. Only the normal workflow can choose or apply an edit.

## Measurements

One run on Forge, 14 December 2026. Totals cover four formatter observations and five route observations. CLI byte counts can vary with identifiers and request contents.

| Observer and strategy | CLI calls | CLI stdout bytes | Snapshot bytes included | Trials | Trial subprocesses |
| --- | ---: | ---: | ---: | ---: | ---: |
| Formatter, full | 38 | 14,430 | 2,695 | 30 | 74 |
| Formatter, reuse | 23 | 12,723 | 2,695 | 9 | 22 |
| Routes, full | 55 | 25,488 | 4,325 | 10 | 0 |
| Routes, reuse | 46 | 21,101 | 4,325 | 5 | 0 |

The [module capture](routes/README.md#when-the-search-implementation-changes) added one source put per survey. The original F1 totals at `a0dddef` were 50 and 41 route CLI calls.

CLI calls include the previous report fetch, if any, and the final artifact put. Bytes count CLI replies, including put receipts. They exclude payloads sent to the CLI, local files, database reads and trial output. Each formatter trial launches one process plus one checker per recorded invocation. Route trials are in-process searches. The workload itself, later judgments, controller internals and test harness are outside the counts. These measurements do not establish elapsed time savings.

| Observation | Formatter trials, full / reuse | Route trials, full / reuse |
| --- | ---: | ---: |
| 1 | 6 / 6 | 0 / 0 |
| 2 | 6 / 0 | 0 / 0 |
| 3 | 9 / 3 | 5 / 5 |
| 4 | 9 / 0 | 5 / 0 |
| 5 | — | 0 / 0 |

After the fourth observation the probe deletes each checkpoint and launches another process with the same request. Both reproduce the full report and full work counts. These extra runs are excluded from the totals.

## What the projects trust

The shared [Perl helper](improvement/Project.pm) saves an ordinary immutable report with `executor put`. An atomic rename updates a disposable pointer in the project's writable configuration directory. A missing pointer, changed dependency signature or unavailable report causes a rebuild. A failed pointer write leaves the stored report usable. Setting `PROJECT_REPLAY=1` bypasses pointer reads and writes for a fresh comparison.

Each observer still fetches the assigned snapshot and builds a new report from its facts. A previously checked result must match the instance, transition sequence, result name and artifact ref. An old report cannot add a missing fact. The projects choose what else to reuse.

- The [formatter](improvement/observe) carries forward the observed title comparison for each matching measurement. It reuses trials by exact input. An unseen title adds three trials. The registry digest, priority and selection are read again, so a change of mandate is visible even with no new trial.
- The [route observer](routes/routes) carries forward matching trips on the same map. It checks origin coverage again before reusing a complete trial. A changed map discards the previous comparison. Trips outside the current map are filtered after reading them and may be fetched again.

The examples assume trusted project files, immutable retained evidence, deterministic trials and stable dependencies. The route executor captures the search module bytes. The remaining source hashes are local invalidation hints. They do not identify the full execution environment or authenticate a caller's advice. Reuse does not recheck physical availability of every historical artifact. Full replay is available when that matters.

## What still grows

Both strategies read and scan the complete snapshot. The reusable report also grows with history. For the second formatter observation alone, fetching the earlier report cost more reply bytes than rereading the individual facts. The trial subprocess savings still held. Linear work per observation can accumulate to quadratic work across a growing series. Both callers can avoid repeated trials with the existing interfaces. These examples establish no need for a new Servitor cache policy or read API.
