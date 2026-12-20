# Live verification across three payout repositories

20 December 2026 · Forge · [Selected receipts](live-payout-2026-12-20.json) · [Offline checks](live-payout-2026-12-20.mjs) · [Workflow](../../workflows/repository-delivery.json)

One approved Feature required the client to display the settled payout for `winter-42`. The service supplied 1,990 settled cents and an estimate of 1,989 cents. Both are valid numeric fields. Choosing the wrong one changes the result by one cent while preserving the format.

## Setup

This isolated Project used three local Git repositories with no remotes. A trial operator supplied the service fixture and the client module, reviewed the draft and approved one publication to the bare `Payout.Specification` repository. The controller used the starter with a Project instruction directing Setup to select the existing implementation workflow. The [repository workflow](../telos-workflow.md#verify-work-across-repositories) itself ran unchanged. The Project used GPT-6.2 Sol with medium effort, a subscription resource capped at 16 attempts and a 150-second verification deadline.

| Input | Approved delivery | After the operator changed the client |
| --- | --- | --- |
| Specification | `7de99ea` | `7de99ea` |
| Service | `7891fc2` | `7891fc2` |
| Client | `e0fa242` | `03188e5` |
| Actual receipt | `EUR 19.90` | `EUR 19.89` |

## Independent checks

Sol verified the initial delivery. After a simulated reader report of `EUR 19.89`, Telos opened investigation Work against the same approval and Feature revision. A fresh verifier checked the service values, exercised the client with six inputs and ran the two pinned blobs together. The original pair still produced `EUR 19.90`. Both reports contained separate service, client and joint observations.

The trial operator then committed a one-field change to the client. A separate harness loaded the exact Git blobs and reproduced the incorrect receipt. The earlier receipts retained their original contents. The current delivery reports marked the service finding unchanged and the client and joint findings for recheck. Verified-delivery acceptance failed, leaving the investigation open with no acceptance evidence.

## Live verification of the regression

A second investigation told Sol the client had advanced and asked for a fresh check. The brief withheld the changed field. Sol found that the client now used `row.estimated`. With a settled amount of 1,234 cents and an estimate of 5,678 cents, it observed `USD 56.78`. Changing only the settled amount had no effect. Changing the estimate to 5,000 produced `USD 50.00`. The joint run returned `EUR 19.89`.

The verifier returned `unresolved` with the diagnosis. Improvement chose `rest` because changing code exceeded the approved scope. The controller drained. The trial operator retained the faulty commit on a separate local branch and restored the exact original client commit to `main`. Verified-delivery acceptance then succeeded for the earlier investigation and still failed for the second. Its Work remains open in the isolated Project.

The original failed check preserved the three Git pins and the diagnosis as a single `gap` string. The [follow-up investigation](#replay-with-structured-findings) addressed this limitation without changing the original receipt.

## Read-only collection

The initial Run used [9189efd](https://github.com/RecursiveServitor/ServitorCLI/commit/9189efd5fed265d1ca5124b6f23b059603ce9206). Its collector recorded nine commands, including one exit 30, and returned the correct candidate. Repeating `servitor project repositories` in the Codex read-only sandbox reproduced exit 30. The Git command helper tried to create temporary files under a read-only `/tmp`.

Between Runs the operator drained the controller and applied [a88f1cf](https://github.com/RecursiveServitor/ServitorCLI/commit/a88f1cf01f37e20c1054eb8999072872ba3f3421). Git command streams now share the SQLite reader's memory fallback when temporary files are unavailable. The same sandbox command then returned the exact original candidate. Both later live collectors needed one command each. Collection took 46, 7 and 7 seconds respectively. These are individual observations.

## Accounting and replay

| Run | Fresh sessions | Reported output tokens | Delivery |
| --- | ---: | ---: | --- |
| Initial verification | 5 | 5,972 | Verified |
| Investigation of the reported discrepancy | 4 | 3,073 | Verified |
| Investigation after client change | 5 | 2,322 | Unresolved |

All 14 attempts reported usage. The 17 focused regression suites passed 1,129 checks. Repository creation, fault injection, restoration and approval were trial operator actions. This trial covered local verification and acceptance. It exercised no autonomous implementation writes, provisioning or remote pushes.

Run `node docs/reviews/live-payout-2026-12-20.mjs` from the ServitorCLI checkout. The replay rebuilds Git object IDs from the saved commit and file contents, checks the candidate and Work digests, runs both client versions and checks the delivery, acceptance and accounting records. It makes no provider calls.

## Replay with structured findings

A [follow-up investigation](live-payout-observations-2026-12-20.json) used the same approved Feature and faulty pair. The operator installed the updated example workflow and asked Sol to report independent results for each check. Sol returned `unresolved` with both a diagnostic and a version 1 verification report. The controller validated the Work digest and recorded the following findings.

| Observation | Outcome | On the faulty pair | After restoring the original client |
| --- | --- | --- | --- |
| Service record | Pass | Unchanged | Unchanged |
| Client amount selection | Fail | Recheck | Recheck |
| Client formatting | Pass | Unchanged | Recheck |
| Joint payout | Fail | Recheck | Recheck |

The client formatted amounts correctly even though it selected the wrong field. Sol tested formatting separately using equal settled and estimated amounts. It then varied them independently to demonstrate the selection error. The joint output was `EUR 19.89`.

Improvement received all four observations and chose `rest`. The operator restored the original client commit. The controller required another check of formatting because that finding depended on the client commit. The service finding still applied. The receipt remained intact and acceptance failed with no evidence added to the open Work.

The replay used five more subscription attempts and reported 3,454 output tokens with zero pending or unknown attempts. After interpretation and Setup the Project reached its cumulative 16-attempt limit. The trial operator raised the limit to 19. The controller resumed the same collection launch and used the remaining capacity for verification and Improvement. The controller was drained after the trial. The [offline replay](live-payout-2026-12-20.mjs) checks both investigations of the faulty pair.
