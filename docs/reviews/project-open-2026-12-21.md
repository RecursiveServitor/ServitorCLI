# Opening Payout in a second Workspace

21 December 2026 · Forge · [Operator guide](../servitor.md#open-an-existing-project-in-a-workspace)

## Trial

A local fixture published a Danish payout specification for EUR 19.90. Its implementation registry named a client and a service. The client entry included a repair permission. Running `servitor project repositories --portable` exported only the two names, the two identity fields and the format version. I committed that file as `project-repositories.json` in the local specification repository.

I opened the bare repository in the original Workspace, then used a separate Workspace with an empty XDG state location to open a specification checkout. The first open in the second Workspace reported two unresolved names. I mapped both to fresh clones and chose a different client branch.

| Observation | Original Workspace | Review Workspace |
| --- | --- | --- |
| Local executor | `first` | `second`, model `local` |
| Client | `client` on `main` | `Søndag Market/ui` on `review` |
| Service | `service` on `main` | `Søndag Market/api` on `main` |
| Client after a new review commit | `30a8a68` | `c13a760` |
| Service after the client changed | `7ae36b2` | `7ae36b2` |

Both Workspaces resolved Project `c30b9dac-346e-4ad6-a521-7162330d67b0`, specification `8a42bce0-c3ac-420b-bba0-7eb244cd1609`, revision 1. The tracked publisher also resolved the same snapshot at commit `014a587`. All three reads returned digest `sha256:a3b212a35af4bfd3210ae34d4b8c0998b8f6e8c0847331911dee20e7c8c6aca4`.

Reopening by ID from another directory returned byte-identical JSON before the branch moved. After the move the original Workspace still returned its original result. No adapter ran. The clean state location remained absent and the specification checkout remained clean.

## Boundaries

Opening reported read-only access and unverified approval. The optional names file is Git metadata outside the specification digest. It grants no permissions. The [regression suite](../../tests/project-open.t) also checks embedded and linked sources, concurrent mapping, fallback profiles, a removed membership declaration, conflicting identities and revision rollback.

The next acceptance case is a Workspace Telos interview pinned to an opened specification while the source advances.
