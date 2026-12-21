# Workspace recovery after a recorded turn

21 December 2026 · [Operator guide](../servitor.md#resume-a-recorded-turn-before-its-decision-opens) · [LastCall incident](lastcall-2026-12-21.md)

A scripted provider copied the pinned Market specification into a draft. The controller stopped at the applied transition receipt, before requesting a decision. A separate [integration test](../../tests/workspace-telos.t) interrupted the SQLite insert itself for both a question and a draft. Neither trial needed a model.

## Market replay

1. Initialize Workspace `lab` with a private configuration directory below an ancestor containing only `.git/HEAD`. Publish Market revision 1 with the example €19.90 and open it in the Workspace.
2. Start the Workspace conversation `market` about that Project. Step the controller until the workflow reaches `review` at sequence 1. Confirm that `workflow decision list --id market` is empty.
3. Inspect the conversation with `servitor workspace telos --name lab --id market --show`. The recorded draft appeared under `pending_decision.text`. An early `--expected 1 --save` failed and printed the exact resume command.
4. Publish revision 2 with €21.35, reopen it in the same Workspace and take the specification repository offline. Replace the ancestor placeholder with a Git file pointing to a missing directory.
5. Resume with `servitor workspace telos --name lab --id market`. Save at sequence 1 and repeat that save.

The resumed draft and saved Markdown matched revision 1 byte for byte. The two saves returned identical receipts. The provider ran once across the entire conversation. The Run stayed `f5fca21c-df64-4100-8d61-b3fc7df558c3`. The publication branch stayed at `804b66d5a26198148bcd5008629e2338f5d727c1`.

## Boundaries

Both kinds of placeholder reproduced a false Workspace rejection before the change. [Root discovery tests](../../tests/project-root.t) also exercise a real enclosing repository with an unborn branch, a linked checkout, inherited Git paths and scheduler provider lookup. A damaged marker directly in the current directory cannot silently transfer the Project to a parent checkout.

The starter Workspace, Telos interpreter and Spec writer roles direct providers to keep temporary delivery conditions out of requirements. The tests check that providers receive this guidance. They do not measure model compliance. Existing installations retain their local role files.
