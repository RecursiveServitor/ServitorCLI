# Live Sol repair across two repositories

20 December 2026 · Forge · [Workflow](../../workflows/repository-repair-set.json) · [Selected receipts](live-payout-coordinated-2026-12-20.json) · [Offline replay](live-payout-coordinated-2026-12-20.mjs)

A one-cent display error hid two independent faults. The service supplied 1,988 settled cents for winter-42. The client ignored that value and displayed the estimate of 1,989 cents. The approved Feature required 1,990 settled cents and an exact display of `EUR 19.90`.

The replay exercises all four combinations of the actual committed files.

| Service | Client | Receipt |
| --- | --- | --- |
| Faulty `8a92d14` | Faulty `03188e5` | EUR 19.89 |
| Repaired `8c1187c` | Faulty `03188e5` | EUR 19.89 |
| Faulty `8a92d14` | Repaired `ed47d35` | EUR 19.88 |
| Repaired `8c1187c` | Repaired `ed47d35` | **EUR 19.90** |

## Setup and intervention

Five scripted visits established a verified baseline in an isolated Project with two bare local implementation repositories and no remotes. A scripted operator decision permitted corrective controller edits to `response.json` in service and `render.mjs` in client. The fixture introduced the faults. The brief identified both affected components and asked for one correction Work. Setup was instructed to select the installed implementation workflow.

The first live Setup attempt stopped reporting progress after four commands. I stopped that read-only attempt after five minutes of silence, raised the fixture's subscription cap from 11 to 12 attempts and requested Retry on the same visit. The Project's 150-second verification deadline applies to reviews and leaves Setup untimed. The trial needed this manual intervention before the repair workflow began.

## Publication and review

The live verifier reported separate failures for service, client and integration. The implementation executor proposed two literal replacements in one response. Servitor prepared both commits, recorded the plan, advanced client and service on separate steps, then recorded one receipt. Each commit has the failed input as its only parent and restores the original good tree. The controller passed the exact combined candidate directly to a fresh verifier. All three checks ran again without reuse.

After checking the committed files and a separate row with different settled and estimated amounts, I accepted revision 1 as the trial operator. The Project reported `verified`. The stale baseline retained its original commits and linked to the accepted correction. The isolated Project remains paused.

This trial used GPT-6.2 Sol at medium effort. Six completed attempts reported 4,869 output tokens in total. The stopped attempt has unknown usage and no exit status. The five scripted visits are outside the live Run.

## Recovery limits

The live repair had no interruption between branch updates. The [controller regression](../../tests/repository-evidence.t) separately loses the first acknowledgement, prunes a prepared commit, moves a branch and checks recovery after a conflict. The two branches can be observed in a mixed state during publication. The trial involved no deployment, remote publication or automatic rollback.

Run `node docs/reviews/live-payout-coordinated-2026-12-20.mjs` to check Git objects, proposal, plan, approval, Work, verification evidence and accounting offline. It imports the [original fixture replay](live-payout-2026-12-20.mjs) to check the client code and original service before exercising the four combinations.
