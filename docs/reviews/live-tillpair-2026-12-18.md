# TillPair · one cashier slip, two kinds of change

18 December 2026 · Forge · [Selected records](live-tillpair-2026-12-18.json) · [Offline checks](live-tillpair-2026-12-18.mjs)

**Telos treated the selected Feature as context.** The missing stall name led to corrective Work on the cashier slip. A new fee rule led to an amendment to the settlement System. Telos identified the impact on the bookkeeper without an instruction naming the bookkeeper in the amendment.

## Controlled comparison

A fresh Project used the unmodified [starter](../../workflows/telos.json) at [090042d](https://github.com/RecursiveServitor/ServitorCLI/commit/090042dadaeb8e76542d0dfb33a708c337a2505a), with Sol at medium effort. The initial brief came from [StallClose](live-stallclose-2026-12-17.md). Telos identified a settlement System shared by two reader Features and a third independent Feature for the lock-up card. The trial operator approved that specification and retrieved the verified file.

Both follow-ups selected `cashier-slip` through `project brief`. Their workflow inputs were identical apart from the operator's words. Both pinned Project revision 1, cashier-slip revision 1 and settlement revision 1. Neither named a workflow or specified whether approval was needed.

| Request | Interpretation | Scope |
| --- | --- | --- |
| Restore the missing stall name in a download. Leave the damaged copy alone. | `work` under the original approval | Cashier slip directly, settlement as a dependency |
| Charge 10% once on the combined gross. The brief described the payout on the cashier slip. | `ready` for a new Spec review | Settlement revision 2, both dependent Features still at revision 1 |

## Correction and review overlapped

The trial operator removed the initial six bytes, `CEDAR` and a space, from a copy named `counter.txt`. The original remained in the delivery store. Telos compared the two, quoted the cashier identification requirement and opened one correction. Setup reused the installed workflow.

The second brief arrived while that correction was open. Telos cited the stored original and the pending Work separately. When the amendment reached review, revision 1 still governed delivery. The earlier success and the incomplete correction appeared together. The trial operator held the decision until the correction had its own verification.

The replacement verifier and the trial operator independently compared the returned download with the approved 706 bytes. The counter copy remained 700 bytes. Acceptance cited only the correction's verification action. The trial operator then approved the new settlement rule.

## Why verification needed intervention

The original correction reviewer completed its last visible command at 02:17:24 UTC. At 02:22:49 the trial operator stopped its launch after 325 seconds without a new progress event. The record establishes the gap in observed activity. Its cause is unknown. The installed read-only check had two follow-ups available and no attempt deadline. Silence alone triggered no follow-up.

- The graph failed to render the retry. SQLite results had already been decoded into text. The graph tried to read nested JSON containing an em dash as UTF-8 bytes again. Fixing the decoder restored **Repeat check**. The [regression fixture](../../tests/telos-graph.t) also exercises Unicode in prior attempts and recovery records.
- Two retry submissions encountered the controller lock. A retry succeeded after the lock cleared. [Retry now waits briefly](../../tests/workflow-result.t) using the existing three-second wait for Project briefs. A sustained lock still returns exit 75 without starting another attempt.
- The replacement kept the same action, candidate, visit and initial inputs. The interrupted attempt remains visible with missing usage. The next attempt verified the correction. The ledger contains no invented token estimate for the interruption.

## What changed at revision 2

The independent arithmetic check uses integer cents. The three sales total 2,211 cents. Half-up rounding of a 10% fee on each sale gives 101 + 101 + 20 = 222 cents. On their combined gross it gives 221 cents.

| Rule | Fee | Cashier payout | Bookkeeper payout |
| --- | ---: | ---: | ---: |
| Per sale | €2.22 | €19.89 | €19.89 |
| Combined gross | €2.21 | €19.90 | €19.90 |

The three Feature contracts stayed at revision 1. The settlement System advanced to revision 2. Setup received both prior verifications and the accepted correction. Each verification had seven findings. Four in each cited settlement directly or through a dependency. All fourteen needed review because the amendment also changed Project requirements, including exact preservation of the card. The accepted correction stayed in history with a changed settlement dependency.

Setup cited both earlier actions and changed the delivery workflow. The new verifier passed nine findings on the 621-byte file. It checked the new totals, removed fee column, payout agreement, layout and exact 44-byte card. The operator independently downloaded the file and compared it with the original. Replaying both focused briefs after publication retained revision 1 in their inputs and history. The Project still had three Runs, two approvals and one accepted correction.

## Recheck and limits

Run `node docs/reviews/live-tillpair-2026-12-18.mjs` from the repository root. The checks use the saved records offline. They reconstruct the amounts, dependency revisions and evidence links. The original and corrected files have the same digest and distinct verification actions.

The three Runs used 17 attempts including the interrupted check. The 16 reports account for 1,862,851 input tokens including 1,413,058 cached, and 25,361 output tokens. Actual total usage is unknown.

This is one comparison on a fictional training example. The trial operator approved both specifications, accepted the correction and intervened on the silent check. The graph fix was applied before retry. The lock wait was added afterward. Both [recovery fixes](https://github.com/RecursiveServitor/ServitorCLI/commit/7a9ccca26f963ad9b246fd4a13ea8521934bab88) were tested separately. The trial leaves [unattended recovery](../plans/project-specification.md#recovery-during-corrective-work) open.
