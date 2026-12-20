# Autonomous client repair with live Sol

20 December 2026 · Forge · [Selected receipts](live-payout-repair-2026-12-20.json) · [Offline replay](live-payout-repair-2026-12-20.mjs) · [Workflow](../../workflows/repository-repair.json)

A single correction Work took the payout from `EUR 19.89` to `EUR 19.90`. Sol found the bug and proposed the edit. The Servitor controller committed it. A fresh verifier checked the new client and its interaction with the unchanged service. No operator touched the implementations between the brief and verified delivery.

## Authority and setup

The [earlier trial](live-payout-selective-2026-12-20.md) approved verification only. Its Project stayed paused. This trial copied the original implementation commits into two separate local bare repositories without remotes. Five scripted provider visits established an isolated Project and a baseline delivery. A scripted operator decision approved one Feature permitting a local controller repair of `render.mjs` on corrective Work. The Project granted only that path on client `main`.

The fixture then advanced the client to the previously recorded faulty commit. The operator submitted a correction brief describing a one-cent error. The Project instructed Setup to select the existing implementation workflow. The live Run began with interpretation and ended at verified delivery. After independently checking the committed result, the trial operator explicitly accepted Work revision 1.

## Result

| Input | First review | Final review |
| --- | --- | --- |
| Specification | `f10e0f2` | Same approval and commit |
| Service | `7891fc2`, pass | Reused the original pass |
| Client | `03188e5`, fail | `b123e4f`, pass |
| Integration | `EUR 19.89`, fail | `EUR 19.90`, pass |

The implementation proposal replaced `row.estimated` with `row.amount`. The new commit has the faulty commit as its sole parent. Its tree equals the original good client tree. The controller recorded the review, proposal, path, parent and release in the effect receipt.

The second verifier varied the estimate while holding the settled amount fixed and also changed the settled amount. It supplied only the client and integration observations. The accepted evidence points from observation 2 of the combined report to observation 0 of the failed review.

## Project status after acceptance

The first report (`aggregate` in the saved JSON) showed `incomplete` after acceptance. The repair restored the original good tree with a different parent, so the initial delivery correctly reported a changed input.

After adding [correction reconciliation](../servitor.md#when-an-accepted-correction-covers-an-earlier-delivery), we read the same paused Project again without dispatching a provider. The new report (`reconciled`) shows `verified`. The original delivery retains its stale candidate and links to the accepted Work through `covered_by`. All three obligations matched, including the service observation that moved from index 0 to index 2. Both workflows retained their original checks.

## Limits and replay

The live correction used seven subscription attempts with GPT-6.2 Sol at medium effort and a 150-second verification deadline. All seven reported usage, totaling 5,021 output tokens. Both reviews and implementation used fresh sessions. The second collector resumed the first collector's session. The isolated Project reached its 12-attempt cap and was paused. Its five unknown usage entries belong to scripted setup.

The trial exercised one local client commit. The service stayed fixed. Coordinated writes across branches, remote publication and deployment were outside the trial. [Regression tests](../../tests/repository-repair.t) exercise concurrent ref changes and exact substitutions. The [controller test](../../tests/repository-evidence.t) covers changed grants, repeated application and receipt recovery after the branch moves.

Run `node docs/reviews/live-payout-repair-2026-12-20.mjs` from the ServitorCLI checkout. The replay uses the earlier archived service and faulty client plus this trial's Specification and repair commit. It checks Git identities, the proposed substitution, Work and approval bindings, raw and combined observations, acceptance and provider accounting without contacting a provider.
