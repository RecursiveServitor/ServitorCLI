# Queue settlement after a lost reply

16 December 2026 · [CLI contract](../cli-reference.md#recover-a-lost-queue-settlement-reply) · [Queue cases](../../tests/queue-settlement.t) · [Controller recovery](../../tests/servitor-recovery.t)

A caller can repeat `complete`, `fail` or `release` with its original operation ID and arguments. The queue returns the exact response committed on first use. A client recovering an earlier release can see `pending` in that receipt while a new owner is already working on the item.

## Persistence and ownership

The queue takes a SQLite write transaction before looking up the project and operation ID. A new request updates only a matching claim. The queue stores the resulting item snapshot and a digest of the request in the same transaction. The digest covers the action, item ID, token or override, and result or reason. The receipt omits the token. Every successful response uses the stored JSON, including the first response.

Existing IDs prevent the update even for overrides. A changed request exits 73. A new operation without a matching claim exits 49 and leaves the ID unused. Only a successful operation binds an ID. If ownership matters, supply the claim token. An override can act on whichever claim exists when it first succeeds.

New controller dispatches persist an operation ID with the queue submission. Reassignment keeps that ID because it transfers the same item. A retry that starts another submission preserves the old ID in attempt history and obtains a new one. Older in-flight actions retain the unkeyed recovery path. Retained checks still inspect queue state before deciding whether to revalidate their candidate after a crash.

## Observations on Forge

The 51 settlement checks passed. Across 11 focused suites, all 378 top-level tests passed after one isolated rerun. During the three-way parallel run the controller test reached integration at its 35-second deadline. It passed in isolation with the same deadline.

| Case | Result |
| --- | --- |
| Lost output | Each verb committed with stdout discarded. Fresh processes recovered the receipt. An older release stayed byte-identical after a new claim and completion. |
| Ownership | Both token and override replays left a later owner's claim intact. A retired token could not settle the item under a fresh operation ID. |
| Scope and upgrade | A linked worktree recovered the original response. A separate clone reused the ID independently. An active claim survived initialization of the new table. |
| Concurrent requests | Six identical callers received the same response. Two competing overrides on different items shared an ID and only one changed state. |
| Atomicity | A trigger aborted the receipt insert. The claim remained current, no receipt survived, and the same request succeeded after removing the fault. |
| Controller restart | The test killed the controller after queue completion and before its own acknowledgement. The next process recovered the result and the executor entered once. |

Receipts stay in the local queue database. There is no expiry or pruning policy. A lost reply to a command originally sent without an operation ID still requires inspection of the current item.

The [next acceptance case](../../ROADMAP.md) is discovering outstanding scheduled launches by project and parent from a fresh caller.
