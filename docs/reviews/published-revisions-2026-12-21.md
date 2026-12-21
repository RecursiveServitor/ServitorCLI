# Comparing published revisions by number

21 December 2026 · Forge · [Operator guide](../servitor.md#compare-published-revisions)

I reused the [Harbour and Øresund fixtures](specification-comparison-2026-12-21.md). For direct comparison I pointed `XDG_CONFIG_HOME` at a nonexistent directory and kept the publishing Project’s local state available. The directory remained absent. These commands ran without a model call.

## Harbour

```sh
servitor telos spec diff --from 1 --to 4
servitor telos spec diff --from 1 --json
servitor telos spec diff --from 1 --to 3 --json
servitor telos spec diff --from 4
```

| Endpoints | Observation |
| --- | --- |
| 1 → 4 | Receipts gained reference masking, the `Paid` label and acceptance criteria. Omitting the target produced byte-identical JSON to selecting 4 explicitly. |
| 1 → 3 | The historical target retained `Settled €19.90` and `…0073` even though revision 4 had changed the label. |
| 4 → 4 | The terminal reported no changes. |

I checked all ten chronological pairs, including equal endpoints, against the four commits on `Harbour.Specification.git` main. Revision numbers and digests matched the Git manifests. For each distinct pair the before and after narrative matched the two `project.md` files byte for byte. All four equal pairs omitted the narrative change.

For 1 → 4, I compared the result with both the Workspace and publisher views of the saved `settlement` discussion. The JSON `changes` objects matched after sorting keys. The text matched byte for byte after removing the endpoint heading and the publisher’s submission receipt line.

## Øresund

Comparing 1 → 2 matched the publisher view of the saved `receipt` discussion by the same checks. The narrative stayed identical. The decision for `label` changed and the decision order changed. The technical choices lost `log`, gained `mask` and changed `units` from Cents to Øre. The comparison showed the retirement of `archive`, the addition of `identity` and revisions to `ledger` and `receipt`.

## Read-only checks and limits

For each fixture the five SQLite files and the Workspace Project registry retained their SHA-256 checksums. Harbour’s Git branch tip also stayed fixed. I checked once after the direct reads and again after the saved-discussion comparisons.

The [seven-revision fixture](../../tests/project-reconciliation.t) also works with no Workspace or conversation ever created. [Publisher tests](../../tests/project-submit.t) exercise missing, repeated and reversed endpoints and a portable-only checkout. [Discussion tests](../../tests/workspace-discussion.t) check the portable digests and compare all three views.

The regression run passed 2,622 checks across 37 suites covering publication, comparison, Workspace setup, Project workflows, Telos and controller behavior.

The command reads chronological endpoints in the bound Project’s publication history. It reports net changes. A Git-only checkout still needs a way to compare snapshots independently of the publisher and preserve the distinction between content and verified approval.
