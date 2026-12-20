# From a saved Workspace brief to a new Project

20 December 2026 · Forge · [Operator guide](../servitor.md#create-a-project-from-a-saved-brief)

## Payout brief

The [earlier live Sol interview](live-workspace-telos-2026-12-20.md) saved a Markdown brief in conversation `payout`. The requirement was one receipt per input row displaying only the settled amount. The acceptance example distinguished EUR 19.90 from an estimate of EUR 19.89.

With the same isolated XDG configuration and state, I ran the following command twice in a fresh directory named `Søndag Market`.

```sh
servitor project init Ledger --from payout --preset codex
```

The two JSON receipts were byte-identical. The checkout had exactly one Telos instance in `interpret` with the original Markdown, a pinned Project ID and the reserved draft ID. The Run ledger showed one Project subscription grant for Codex and zero launches. The dedicated bare repository had no refs. Tracking selected its `main` branch. No provider calls or operator approvals occurred in this part of the trial.

| Record | ID |
| --- | --- |
| Source Workspace Run | `fc38ebd8-abc1-4649-9939-c27ea51068e0` |
| Project | `dc9de600-6c17-4cdb-91db-dba939cd50a0` |
| Specification draft | `3764a8f6-04b7-4cf4-b682-3f3846d93816` |
| Project interview | `da250f0d-f593-452d-8039-749bfb6851d0` |
| Project Run | `fe38f814-56bf-402e-a68b-27790fdb85c3` |

## Interruption and approval

The [scripted integration test](../../tests/project-create.t) interrupted a real SQLite writer after the tracking transaction committed, then interrupted another after the workflow instance committed. Two concurrent retries recovered the same Project, specification, interview and measured Run. The test also reconstructed an incomplete move of the bare repository. An occupied destination blocked recovery until the conflict was removed.

A separate Project adapter interpreted the saved brief and proposed Markdown. The specification repository stayed empty through review. A scripted operator approved the exact preview. The first publication preserved the reviewed bytes in `project.md` together with the original Project and specification IDs in `specification.json`. Replaying creation after publication left the branch tip and edited Run defaults intact. After explicit untracking, replay refused to reattach the destination.

The metered case granted 12 credits to the Project adapter. The Workspace subscription was absent from that Run.

## Scope

Creation uses a new local checkout and a local bare repository. No GitHub repository is created. Opening an existing Project from another Workspace is a separate acceptance case.
