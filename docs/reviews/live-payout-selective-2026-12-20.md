# Live selective reverification after a payout repair

20 December 2026 · Forge · [Selected receipts](live-payout-selective-2026-12-20.json) · [Offline checks](live-payout-selective-2026-12-20.mjs) · [Controller revision](https://github.com/RecursiveServitor/ServitorCLI/commit/a4a4358714c5f1fdb5ba937da523c5c137cd7615)

Sol submitted **three fresh observations** after the client changed. Servitor added the original service pass, verified all four obligations and retained the source of the reused observation in the accepted Work. Both reviews ran in one workflow instance under the same Work request and approval.

## What changed

The trial reused the [payout fixture](live-payout-2026-12-20.md), including the approved Feature in `Payout.Specification` at `7de99ea` and the service at `7891fc2`. The trial operator put the faulty client at `03188e5` on the local branch and submitted an investigation. The Project workflow split client selection and formatting into independent obligations and routed a repair back to collection. Sol had read-only instructions. The operator supplied the fix by restoring client commit `e0fa242` between reviews.

| Obligation | First report | After the client changed | Accepted result |
| --- | --- | --- | --- |
| Service record | Pass, 1,990 settled cents and 1,989 estimated | Reuse | Original pass |
| Client selection | Fail, followed the estimate | Recheck | Pass, followed the settled amount |
| Client formatting | Pass, including `USD 0.05` | Recheck | Pass |
| Joint payout | Fail, `EUR 19.89` | Recheck | Pass, `EUR 19.90` |

Sol varied the two fields independently for selection and used equal values to isolate formatting. The formatting pass depended on the old client commit, so Servitor requested a fresh result for it too. An independent fixture check ran the committed code on each pair. With the corrected client already in place, an early attempt to accept the Work still failed because the workflow lacked a verified delivery.

## Evidence and limits

The second provider report omitted the service observation. Servitor appended it at index 3 with a reference to index 0 of the first review, including the original action and candidate. The original repair receipt stayed intact. The trial operator accepted the verified delivery and the resulting evidence retained that reference. The Project aggregate remained `incomplete` because two earlier investigations were unresolved.

This exercises selective reporting and acceptance with an operator-supplied repair. The integration check still used both repositories. The trial establishes no time or token savings.

GPT-6.2 Sol ran at medium effort with a 150-second verification deadline. The operator increased this isolated Project's cumulative subscription limit from 19 to 25 attempts. Interpretation, Setup, two collections and two reviews used all six additional attempts and reported 5,136 output tokens. No usage was pending or unknown. The Project was paused with no active actions.

## Replay

Run `node docs/reviews/live-payout-selective-2026-12-20.mjs` from the ServitorCLI checkout. It runs the earlier fixture checks, derives which observations survived the client change and compares both provider reports with the controller receipts, acceptance evidence and usage totals. No provider access is needed.

The JSON contains selected fields from the trial. The `raw` objects are the parsed provider verification strings. The receipt verification and evidence note strings are also decoded for inspection.
