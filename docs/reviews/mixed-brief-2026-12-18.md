# One brief, an independent repair and a proposed feature

18 December 2026 · Forge · [Scripted scenario](../../tests/telos-mixed.t) · [Workflow configuration](../telos-workflow.md#mixed-briefs)

The approved invoice export promises every matching row. The follow-up asks “Fix the missing last row and add PDF export.” The repair can be checked against the approved export whether or not PDF is accepted.

## What ran

The fixture uses the CLI, controller, project registry, local stores, decision responses and delivery checks. A scripted executor supplies the interpretation and document output. The fixture holds the repair reviewer while the operator acts on the proposal.

| Project policy | Operator response | Observed result |
| --- | --- | --- |
| Keep the brief together | Return to Telos and stop | One proposal. No Work opened. |
| Split the brief with inline decomposition | Return to Telos and stop | The repair verified against revision 1. No PDF publication. |
| Split and delegate decomposition | Return to Telos and stop | The separate visit supplied the proposed contracts. The dispatched repair remained visible on return to Telos. |
| Split the brief with inline decomposition | Approve PDF | Revision 2 published while the repair was in flight. Its delivery verified separately. Late repair evidence remained on revision 1. |

Every split created two successors with the same Run and unchanged resource grant. The correction pinned the export Feature and its ledger System at revision 1. The proposal received the new PDF Feature. The fixture explicitly accepted each verified repair.

## Failure and recovery checks

- A reference to the proposed PDF Feature could not justify the repair. An amendment omitting the existing export contract also failed validation. Neither started Work.
- Missing input or an attempted grant override on the second destination left both destinations unstarted.
- The fixture committed the handoff before the controller recorded the acknowledgement. Replaying it recovered the same instances. Changing a binding failed. Reconsideration could not dispatch the repair again.
- The graph retained both branches under one brief. The [Chromium test](../../tests/web/canvas.mjs) used a fixed graph to check the review path, explicit navigation to repair planning, reload and a standalone workflow without a unique continuation.

## What remains open

The executor chose its route from fixture data. A live trial still needs to test whether Telos recognizes when a repair depends on accepting the new feature. The fixture checks separate document artifacts. It does not exercise concurrent edits to the same files or simultaneous changes to a shared delivery workflow.
