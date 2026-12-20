# GateSlip · retry exhaustion and metered recovery

20 December 2026 · Forge · [ServitorCLI at 62995e7](https://github.com/RecursiveServitor/ServitorCLI/commit/62995e7b19389e3c2edd2e8173406f5a6fbc7a58) · [Selected records](live-gateslip-meter-2026-12-20.json) · [Receipt checks](live-gateslip-meter-2026-12-20.mjs) · [Local reproducer](resumed-budget-probe.sh)

**The verifier stopped at its retry limit. Budget enforcement worked, but the resumed Improvement assessor saw an outdated balance and chose to rest.** The correction remained unresolved with one review start and 5,692 output tokens available.

## Trial design

A fresh GateSlip project used GPT-6.2 Sol at medium effort through the existing subscription on Forge. A measured Run tracked actual reported output tokens and a trial counter, `review_starts`, worth one per corrective verifier invocation and zero on other stages. This exercises the metered admission path without a separate pay-per-token API charge. The project resource allowed 16 attempts across both Runs.

The initial Run took six attempts to deliver the approved 33-byte slip. I compared the download byte for byte with an independently calculated fixture, changed the desk copy from seven free places to eight, then submitted a correction that required leaving that copy intact. Telos pinned the admission-slip Feature directly and capacity as a dependency. Setup revised the workflow under the original Spec approval. Its read-only verifier inherited a 100-second Project ceiling and allowed two follow-ups.

For each verification in that selected workflow, the trial adapter let Sol finish and then kept the adapter process alive past the deadline. The longer ceiling gave Sol time to provide actual usage for reconciliation. The adapter withheld the first report from Servitor and saved it separately. The [earlier replay](live-gateslip-replay-2026-12-20.md) exercised a stall before Sol returned any report.

## The same waiting launch survived a restart

| Observation | Output token limit | Review start limit | Admission result |
| --- | ---: | ---: | --- |
| First timeout, no report | 16,000 | 1 | Both counters unknown |
| Token increase, then drain and restart | 17,000 | 1 | Both still unknown, same entry and launch |
| Reconcile 2,540 tokens and one start | 17,000 | 1 | 10,728 tokens left, review starts exhausted |
| Grant two more starts, replay the same operation | 17,000 | 3 | One new attempt on the original waiting launch |
| Follow-ups exhausted | 17,000 | 3 | Improvement waits on the same resource |
| Grant one additional start | 17,000 | 4 | Same waiting assessment admitted under revision 4 |

The controller recorded no duplicate attempt while blocked. Reconciliation used the saved provider counters and observed start. It did not estimate usage. The limit on review starts blocked every route on the shared resource, including the assessor that ultimately reported zero review starts.

## Three checks, no accepted evidence

| Verifier | Sol returned after | Adapter exit | Reported output tokens | Controller outcome |
| --- | ---: | ---: | ---: | --- |
| Initial | 57 s | 124 at 100 s | 2,540 reconciled | Incomplete |
| First repeat | 50 s | 124 at 100 s | 2,258 | Incomplete |
| Last repeat | 59 s | 124 at 100 s | 2,676 | Unresolved |

All three sessions were fresh. Sol returned a passing result each time. The controller retained three gaps and accepted none of the premature results. There was no fourth verification. The original delivery stayed verified. The correction candidate remained retrievable and matched the original reference and all 33 expected bytes. The damaged desk copy stayed unchanged. Work remained open.

## Failure after admission

The controller passed all three gaps to Improvement under the same Run, approval and Work revision. Both the saved request and the visit supplied to the assessor still showed the balance captured before the wait.

| Evidence | Run revision | Allocated starts | Used | Remaining |
| --- | ---: | ---: | ---: | ---: |
| Request and visit | 3 | 3 | 3 | 0 |
| Grant that admitted the assessor | 4 | 4 | 3 | 1 |
| Final ledger | 4 | 4 | 3 | 1 |

The assessor explicitly cited zero available review starts when choosing `rest`. Its own attempt used 102 output tokens and zero review starts. The corrective Run ended with eight accounted attempts, 11,308 reported output tokens, one reconciliation and no pending or unknown counters. The trial controller was drained after it became idle.

[WorkflowCatalog](../../lib/WorkflowCatalog.pm) captures the Run balance during visit preparation. The [controller](../../servitor) resumes a parked launch with its earlier inputs. The scheduler uses current authority. This explains how the scheduler and the assessor reached different conclusions.

## Reproduction

Run `node docs/reviews/live-gateslip-meter-2026-12-20.mjs` to validate the saved evidence, including the observed discrepancy. A successful comparison confirms the historical observations.

Run `bash docs/reviews/resumed-budget-probe.sh` to test the current checkout using a temporary local provider and scheduler. The first call spends one credit. The next waits, receives one more credit and runs once. At 1229311 the probe exited 1 because both the adapter request and `servitor executor context` showed revision 1 while the scheduler admitted the second call under revision 2.

## Follow-up with the admission fix

Run the probe with `profile` as its argument to exercise executor routing as well. Both paths now show the admitting balance in the prompt, adapter request and executor context. The saved files remain byte-for-byte identical. The [fallback test](../../tests/profile-admission.t) also checks that a second provider sees the first provider's settled usage within one revision.

For an offline replay, I copied the trial ledger, removed the final assessment attempt and its usage and admission records from the copy, and kept the revision 4 increase. I used the original assessment visit to render an attempt with that admission decision. The prompt and context both showed seven previous attempts, one reconciliation, no pending attempts, **one review start and 5,794 output tokens remaining**. The rest of the visit matched the saved inputs. This replay checked what Sol would receive. It did not ask Sol to choose another outcome or change the original Work.
