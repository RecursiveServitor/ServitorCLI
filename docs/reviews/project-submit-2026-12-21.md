# Submitting a saved change to the publishing Project

21 December 2026 · Forge · [Operator guide](../servitor.md#submit-a-saved-change-to-the-publishing-project) · [Regression](../../tests/project-submit.t)

## A saved Sol discussion

I reused the saved answer from the [Market trial](live-workspace-discussion-2026-12-21.md). The preview showed the original €19.90 example at revision 1 and €21.35 at revision 2. Submitting without a revision choice returned the identical JSON comparison, exited with code 3 and left the Project Run list empty. This exercised the stored Sol conversation without another model call.

## Controlled publication

The Ledger fixture used separate scripted Workspace and Project adapters. Both ran through the normal scheduler, controller and approval flow. The Workspace saved a Markdown brief containing “Café” and €19.90 against revision 1. The Project advanced twice.

| Action | Observed result |
| --- | --- |
| Submit without choosing revision 2 | Returned both versions. No interview started. |
| Accept revision 2 after revision 3 landed | Rejected the obsolete choice and offered revision 3. |
| Submit two concurrent requests accepting revision 3 | Both returned the same Project Run and workflow node. |
| Inspect the Project interview | The base included revision 3’s €19.92. The brief preserved €19.90, accents and the trailing newline. The original question and Workspace provider were absent. |
| Review the writer’s proposal | Git and the local publication remained at revision 3 until approval. The approved Markdown became revision 4. |
| Submit the original discussion again | The original Run still targeted revision 3. An attempt to retarget it to revision 4 failed. |

Three separately opened documents had valid digests but changed the Project ID, specification ID or historical body independently. The publisher rejected each, even with an explicit revision choice. A portable clone could not receive the submission. Missing or empty Project grants prevented intake.

## Interrupted submission

A second discussion matched revision 4. The fixture killed the submitting process immediately after SQLite committed the Project Run. A separate publication advanced to revision 5 before retry. The retry recovered the Run’s revision 4 pin and started its missing workflow. The Project retained exactly two Runs across the two submissions.

The intake lock ends when the workflow starts. It does not reserve a future publication. Review and publication still enforce their own revision checks. These scripted providers demonstrate the handoff and recovery mechanics. The [live Harbour trial](live-harbour-2026-12-21.md) subsequently tested whether a writer could preserve an intervening requirement.
