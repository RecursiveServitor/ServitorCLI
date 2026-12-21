# Opening the verified LastCall commits

21 December 2026 · [Original trial](lastcall-2026-12-21.md) · [Operator commands](../servitor.md#open-or-export-a-verified-deliverable)

The original application checkout still had an unborn `main` and no index. Both verified revisions opened there through Servitor without switching branches. This replay used the saved Project state, a separate Workspace and no model calls.

| Revision | Publication | Verified commit | Exact branch |
| --- | --- | --- | --- |
| 1 | Incomplete | `41dfa77e5b5a9bd0e450b5786b5332246b997be3` | `private/lastcall-a0219d4d` |
| 2 | Verified | `249bcaf0962e0453f322c2c01f81c70f1f4621b1` | `private/lastcall-rev2-ab5ec13e` |

## Retrieve the files

From the original Project, with fresh destination paths, the default selected revision 2. Revision 1 needed the verified workflow's instance because two other workflows remained incomplete.

```sh
servitor project deliveries
servitor project deliverable --open ../review-v2
servitor project deliverable --export ../files-v2
older=successor-b32267ca-896f-4df3-a5cb-0b920705180d-0
servitor project deliverable --instance "$older" --open ../review-v1
servitor project deliverable --instance "$older" --export ../files-v1
```

Both detached HEADs matched the table. The revision 1 receipt showed `status=verified` and `delivery_status=incomplete`. Selecting a failed workflow stopped before creating the destination.

Each checkout and export matched its saved HTML byte for byte. The SHA-256 digests were as follows.

| File | SHA-256 |
| --- | --- |
| [Revision 1](lastcall/LastCall-v1.html) | `37e924f8ca46052e5847cf91f88910a2605cfdcc9831f285f31f2eddd35b5c84` |
| [Revision 2](lastcall/LastCall-v2.html) | `9fc337570b456a8fee53c767fcbe102983e168eb6031873df1a140d0c503104f` |

The [offline browser replay](lastcall/replay.cjs) ran against the two exported files under the saved filenames. Both revisions passed in Europe/Copenhagen and America/New_York, covering 8,640 valid inputs and 72 error and recovery sequences.

## Verify the Workspace mappings

Both branches contained the first commit. Only the first branch pointed at it. For each receipt, passing the offered `git.workspace_mappings[0].options` arguments to `servitor project open ../LastCall.Specification.git --workspace replay` resolved `repositories.app.commit` to that revision's exact commit.

Before and after the copies and mappings, the application had the same two refs, one registered worktree, an unborn `main` and no index. The specification's sole branch remained at `74e1947f5a3fe814d35353a27c3b92b6e9c2df79`. [Workspace tests](../../tests/project-open.t) also check that a mismatched tip leaves the saved mapping intact.
