# Repairing an export during an interview

18 December 2026 · Forge · [Scripted scenario](../../tests/telos-mixed.t) · [Project configuration](../telos-workflow.md#work-during-an-interview)

An approved export promises every matching row. The follow-up asks for a missing row to be restored and a printable export added. Telos still needs to know which format the recipient accepts.

**The question is whether any answer could change the repair.** The [starter](../../workflows/telos.json) offers a separate `work_question` outcome. The Project workflow chooses when to use it. The controller checks the declared destinations and the interpreter checks the repair against the approved publication.

| Scenario | What happened |
| --- | --- |
| The operator only wants the row restored if needed for printing | An ordinary question held both requests. Even a supplied request field opened no Work. |
| The Project removed both split routes | The same independent request could wait in the original interview. |
| The operator ended the new interview | The repair had already reached verification. It completed under the original approval. No amendment published. |
| The operator corrected the premise | Telos asked a new question. Answering PDF led to review. A second dispatch after correction and another on return from review were rejected. |

## Checks

- A blank question went back for correction before either branch started. The interview received the pinned base text and the validated request. The repair received the approved export Feature and its ledger System at revision 1.
- The fixture committed the handoff before the controller recorded the acknowledgement. It changed the Project configuration before recovery. The prepared policy still opened the expected question, and replay could neither replace the entry nor create duplicate Work. Each controller step used a new process.
- The [handoff tests](../../tests/workflow-successor.t) rejected undeclared entries, non-decision stages, terminal states and missing required bindings. Workflow names and state names belong to the Project.
- In [Chromium](../../tests/web/canvas.mjs), a renamed interview showed the question, the repair notice and the parallel Work link. An unsent answer survived reload. Sending it produced the first transition of that interview without a second executor visit to ask the question. The browser fixture ends the Work branch after recording it. The CLI scenario exercises delivery and evidence.

## Limits

The executor responses were scripted. They test execution, recovery and operator interaction once a route is chosen. [RowProof](live-rowproof-2026-12-18.md) tested live judgment with a proposal ready to draft. [PrintChoice](live-printchoice-2026-12-18.md) tested live judgment with an unanswered question and a controller restart.
