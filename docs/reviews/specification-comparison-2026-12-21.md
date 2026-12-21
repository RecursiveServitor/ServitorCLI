# Comparing a saved discussion with a newer specification

21 December 2026 · Forge · [Operator guide](../servitor.md#compare-a-saved-discussion-with-the-specification)

## Harbour

I used the two saved discussions from the [Harbour revisit](live-harbour-revisit-2026-12-21.md). The publisher and Workspace had both reached revision 4. Each command below was also run with `--preview` for JSON.

```sh
servitor workspace telos --name harbour --id settlement --diff
servitor project submit --workspace harbour --from settlement --diff
```

| Saved conversation | Discussion | Submission target | Compared with | Result |
| --- | ---: | ---: | ---: | --- |
| `settlement` | 1 | 2 | 4 | The receipt gained the `Paid` label, reference masking and acceptance criteria. |
| `settlement-review` | 4 | None | 4 | No changes. The additional example was still a proposal. |

The Project view identified the original submission target without substituting it for either endpoint. The Workspace view labelled its target as the last opened revision. The two commands produced identical narrative patches and structured changes for the same endpoints.

The five SQLite databases, the Workspace Project registry and the Git branch tip matched their pre-comparison checksums or IDs. Both Run lists stayed identical. No model was invoked.

## Øresund

I loaded the [structured fixture](../../tests/specification-comparison.t) into an isolated publisher with two historical revisions and exported revision 1. A scripted Workspace adapter saved a discussion of that export. The publishing command compared the discussion with revision 2.

The narrative was identical. Generated headings and appendices stayed out of the prose diff. The comparison showed the following changes.

- The label moved from a preference for `Paid` to a requirement for `Settled`. The basis and decision order also changed.
- The technical choice `units` changed from cents to øre. The ledger System advanced because it cited this choice, even though its own operator text and choice ID stayed the same.
- The receipt Feature gained a masking choice and changed its dependency from the ledger to the new identity System. The archive Feature retired.
- A separate Feature still depended on the edited ledger. Its own terms were unchanged, so it stayed out of the edit list.

The five SQLite databases remained byte-identical across the two inspections. Separate [Workspace tests](../../tests/workspace-discussion.t) compared saved and reopened snapshots after disconnecting the specification repository and removing the original profile.

## Limits

The comparison shows net edits. It can identify a contract whose revision advanced and returned to the original terms, and a new retirement with no active record at either endpoint. It does not reconstruct every intermediate publication, infer conflicts in prose or decide which delivery evidence to reuse.
