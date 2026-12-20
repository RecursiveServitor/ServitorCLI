# Live Sol recovery from a stalled Setup visit

20 December 2026 · Forge · [Selected receipts](live-setup-deadline-2026-12-20.json) · [Offline replay](live-setup-deadline-2026-12-20.mjs) · [Configuration](../servitor.md#recover-a-stalled-read-only-stage)

The [previous payout trial](live-payout-coordinated-2026-12-20.md) needed a manual stop and retry when Setup stalled. This repeat went from correction brief to verified delivery without intervention. The first design ran past its deadline in a controlled experiment. Its replacement made the only accepted selection.

## Controlled interruption

Five scripted visits established a fresh isolated Project, a baseline delivery and an approval granting the same two local file edits. The trial then restored the faulty parents from the previous experiment. The Project used separate 150-second ceilings for read-only execution and verification. Setup's design stage specified 60 seconds and one automatic timeout retry. The subscription cap was 12 attempts including the five scripted visits.

Both design attempts ran GPT-6.2 Sol at medium effort through a Project adapter named `trial-sol`. On the first invocation the adapter waited for the model to return, checked for a `ready` result, recorded its digest and time, and slept for 180 seconds. This simulates a stuck adapter after valid output. The replacement invoked the same model directly.

| Design attempt | Observed time | Reported output tokens | Result |
| --- | ---: | ---: | --- |
| First | 60 s | 464 | Ready after 15 s, discarded at the deadline |
| Replacement | 16 s | 452 | Selected the coordinated implementation workflow |

The second attempt started two seconds after the first ended. It had a fresh session, launch and queue claim. The workflow recorded one `timeout_retry` and one transition. The action retained its approval, correction Work, initial inputs, catalog, role instructions, policy and Run. All seven live attempts reported usage, totaling 5,481 output tokens with zero pending or unknown reports in the corrective Run.

## Delivery and limits

The first verifier failed service, client and integration. The controller applied the proposed corrections to `response.json` in service and `render.mjs` in client. A fresh reviewer checked service `ca4ebf3` and client `674c156` together and separately. All three checks passed. An independent execution showed `EUR 19.90` for winter-42 and `EUR 1.01` for a row with an estimate of 121 cents and settlement of 101 cents. I accepted revision 1 as the trial operator after those checks. The Project reports verified and remains paused.

This trial exercised a local adapter that reported usage before the deadline. A process killed before reporting can still leave usage unknown. The [metered tests](../../tests/read-only-deadline.t) cover a spent balance, replenishment, retry exhaustion and a provider independently returning exit 124.

Run `node docs/reviews/live-setup-deadline-2026-12-20.mjs` to check the selected receipts against each other and the original Git fixtures offline. The archive retains the held result's digest and timing, omitting its text and all session handles.
