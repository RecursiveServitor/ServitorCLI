# Controller reconciliation on Forge

Measured 13 December 2026 against `1453c50` and the accompanying changes. This follows [architecture finding 9](architecture-2026-12-11.md#9-reconciliation-cost--medium-unmeasured).

The largest cost was opening a workflow subprocess for every historical delivery. With 1,000 older batches and no matching commit, requesting the next plan took 25.43 seconds. Filtering by the current integration receipt brought it to 0.65 seconds. Checking 100 parked actions fell from 2.64 seconds to 98 ms. The controller still serializes by project.

## Measurements

Wall time in milliseconds, three independent samples per case. Perl 5.40.1, SQLite 3.46.1 and Git 2.47.3 on Forge. Small differences in the controls are within the observed variation.

| Case | Size | Before samples | After samples | Before median | After median |
| --- | ---: | --- | --- | ---: | ---: |
| idle | 0 | 77.7, 77.4, 77.6 | 76.98, 76.56, 76.07 | 77.6 | 76.56 |
| completed | 10000 | 368.83, 370.75, 375.47 | 79.41, 80.42, 79.21 | 370.75 | 79.41 |
| suspended | 100 | 2661.61, 2644.94, 2615.93 | 98.24, 97.08, 100.68 | 2644.94 | 98.24 |
| delayed | 100 | 92.49, 92.96, 93.53 | 93.18, 94.64, 93.21 | 92.96 | 93.21 |
| children | 100 | 642.05, 651.67, 644.06 | 644.31, 638.37, 640.58 | 644.06 | 640.58 |
| recovery | 1 | 92.83, 93.62, 93.25 | 92.56, 92.29, 93.14 | 93.25 | 92.56 |
| history | 1000 | 25530.2, 25430.58, 25349.08 | 647.8, 652.87, 653.43 | 25430.58 | 652.87 |

Each sample uses a fresh temporary Git repository and isolated SQLite databases. Fixture setup, schema initialization and an empty warm-up step are outside the timer. The timer includes launching each CLI process and reading its JSON receipt. These measurements cover `servitor step`. A persistent `servitor run` process can amortize startup. The fixtures seed narrow synthetic rows, so real projects with large payloads, active providers or concurrent writers can differ.

- **idle** measures a step without actions or workflows to reconcile.
- **completed** adds terminal workflows and applied actions with delivery disabled. When no active visits need preparation, the controller now skips reading historical action metadata.
- **suspended** has current failed actions. The controller checks all relevant visit sequences together. Only current `failed` and `recovery_blocked` actions can be skipped. Missing or advanced visits still go through normal reconciliation. **delayed** uses future retry deadlines as a control.
- **children** has 100 independent children at their initial state. Six steps reach the first local launch through preparation, handoff, queue submission, linking, claim and dispatch. The harness verifies a successful worker result outside the timed interval. Throughput across the batch is outside this measurement.
- **recovery** interrupts the test controller between queue submission and recording the submission receipt. The next step recovers the receipt. The harness verifies that exactly one queue item exists.
- **history** seeds terminal batch records on one spec and target with distinct synthetic historical commit IDs. It measures the first `planning_requested` receipt for a new gap in single-spec mode, including workflow definition installation. The controller reads the incoming transition's `integrated_commit` in bulk and still loads and verifies full history for every matching batch. Multiple batches at the current commit can still cost more.

## Attribution and reproduction

Separate profiled runs measured 100 `workflow instance show` calls at 2,522 ms and 1,000 `workflow transition history` calls at 24,759 ms. Both counts dropped to zero in their respective fixtures. For completed visits, controller SQLite calls including JSON decoding fell from 300 ms to 13 ms. After the changes the history fixture still spent 194 ms listing instances and 245 ms listing, publishing and checking definitions.

Run from the repository root. The [harness](../../bench/reconciliation.pl) emits one JSON line per case. Profiling adds per-step totals on stderr for controller SQLite queries and component calls. The [profiler](../../bench/ReconciliationProfile.pm) is loaded only in the benchmark process that runs the controller. It does not instrument nested commands.

```sh
perl bench/reconciliation.pl idle completed suspended delayed children recovery history
perl bench/reconciliation.pl --samples 5 --size 250 suspended history
perl bench/reconciliation.pl --profile --samples 1 completed suspended history
```

For the baseline, copy the two benchmark files into `bench/` in a separate checkout of `1453c50` and run the same commands. Compare event sequences as well as timings. The harness rejects unexpected receipts. No timing threshold is enforced in CI.
