# Comparing specification snapshots from Git

21 December 2026 · Forge · [Operator guide](../servitor.md#compare-specification-snapshots-in-git) · [CLI reference](../cli-reference.md#compare-git-snapshots)

A reviewer with a local copy of the specification repository reproduced the publisher’s comparisons for **13 revision pairs**. Every result identified both commits and reported unverified approval.

## Replay

For each Project I copied the publisher’s local state for the [numeric comparison](published-revisions-2026-12-21.md). I ran the Git command separately in an empty directory with a fresh home and absent state and configuration directories. I compared all chronological pairs, including each revision with itself, against both a fresh `--no-local` clone and the original bare repository.

| Project | Commits in revision order | Pairs | Example change |
| --- | --- | ---: | --- |
| [Harbour](live-harbour-revisit-2026-12-21.md) | `fbfe32b`, `cd61611`, `ba659ef`, `fb703be` | 10 | Revision 3 used `Settled` and revision 4 used `Paid`. |
| [LastCall](lastcall-2026-12-21.md) | `3d096a4`, `74e1947` | 3 | Revision 2 introduced the large-order checkbox and a second preparation time. |

For example, the following commands select Harbour’s final change in the trial repository.

```sh
servitor telos spec diff --repository ./Harbour.Specification --from ba659ef --to fb703be
servitor telos spec diff --repository ./Harbour.Specification.git --from HEAD~1 --json
```

All 26 Git comparisons matched the publisher’s text byte for byte after the headings. I checked the two full commit IDs against Git and required `approval` to equal `unverified`. The remaining JSON matched the numeric comparison after sorting keys, including the portable digests and complete change records.

The clone indexes, Git refs and checksums of the copied SQLite databases stayed unchanged. The reader created no state, configuration or Workspace. A separate read-only checkout reproduced Harbour 1 → 4. Importing the same history into a SHA-256 repository yielded two full 64-character commit IDs. In a partial clone with nine missing blobs, the read failed with empty standard output and the same nine blobs remained missing.

## Regression coverage and limits

[Migration tests](../../tests/portable-specification.t) compare six pairs in an embedded history with changes to authority, Systems, Features and retirement. [Git tests](../../tests/git-specification-diff.t) cover a move between layouts, a code-only commit, linked and bare repositories, ambiguous refs, staged changes, replacement refs, conflicting identities, same-revision conflicts, tampering and symlinks.

The two regression runs passed 2,617 checks across 38 suites covering specification publication, comparison, Workspace and Project operations, Telos, controllers, delivery and repository verification.

The comparison checks the endpoints. It cannot establish approval, ancestry or what happened in intervening commits. Git ancestry selectors count implementation commits too. The next acceptance case is to locate the commits that introduced each distinct revision on a mixed branch and compare those snapshots directly.
