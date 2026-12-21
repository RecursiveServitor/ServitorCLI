# LastCall delivery resolution

21 December 2026 · [Original trial](lastcall-2026-12-21.md) · [Retrieval](deliverable-access-2026-12-21.md) · [Operator guide](../servitor.md#resolve-a-selection-blocked-before-verification)

Revision 1 had a working product and two blocked selections. In a copy of the Project ledgers, a separate decision for each selection made the publication verified. The original trial remains incomplete. The replay used the retained Git objects and made no model calls.

## What the report showed

| Blocked selection | Final action | Missing evidence |
| --- | --- | --- |
| Initial implementation | `ba683b1f-344c-4a21-a74c-9d53bb1c863d` | Read-only access stopped the writer before it could retain a commit. |
| Corrective Work | `45fe87ef-17c7-4321-ba99-73c0e241fba6` | The writer retained the commit. The test stage could not start Chromium. |

Both pinned policies required the same six obligations. A later investigation ran the granted browser check on `41dfa77e5b5a9bd0e450b5786b5332246b997be3`. Its independent verification had five passing observations covering all six IDs. The investigation's acceptance cited that exact action and explicitly limited its decision to the verification request.

## Replay

From the original checkout with state redirected to the disposable copy, inspect the publication and preview both links.

```sh
spec=telos:spec:79299e44-d587-4f2f-96a9-c2f3f59e2359:1
action=7e2b1b85-c296-41c6-bbb4-1125cec6406c
correction=successor-b8ddfc23-2557-4f34-b491-dbc10e32cc53-0
initial=successor-b207816a-8dc0-48c8-9ffc-a70e5e16c42f-0
servitor project deliveries --spec "$spec"
servitor project resolve-delivery --instance "$correction" --verification "$action"
servitor project resolve-delivery --instance "$initial" --verification "$action"
```

The two previews had different digests. The replay used test authority and a rationale for each [decision](../servitor.md#resolve-a-selection-blocked-before-verification).

| Operation | Publication status | Selections covered by a decision |
| --- | --- | ---: |
| Preview both | Incomplete | 0 |
| Submit the correction digest for the initial selection | Incomplete, rejected | 0 |
| Resolve the correction and repeat the same command | Incomplete | 1 |
| Resolve the initial selection and repeat the same command | Verified | 2 |

Repeated submissions returned identical receipts. Both blocked workflows retained their original state, empty checks and gaps. Comparing Work records and publication events as JSON showed no changes. The corrective Work remained open. The investigation remained accepted. Running `servitor project deliverable --spec "$spec"` selected the investigation's verified commit.

[Automated checks](../../tests/delivery-resolution.t) repeat this pattern with a stored document and a named contract. They also change the original obligations, introduce a conflicting candidate, race two identical decisions, remove and restore acceptance evidence, and supersede the target Work.
