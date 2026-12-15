# Composing workflow children

[WorkflowComposition](../lib/WorkflowComposition.pm) chooses one operation from an admitted plan and a snapshot. It has no database, provider, Telos, or Git dependencies. An adapter interprets results, checks authority, and records operations with the existing workflow interfaces.

## Planning and replay

1. Call `plan($items, $bind)` with items containing `id`, integer `priority`, `requires` (logical names), and `resources` (exclusive names). Additional fields pass through. The deterministic binding function receives the logical name and returns a unique child instance ID within the project. Include the parent and the intended round in the binding when the same parent can decompose repeatedly.
2. Persist the returned items as part of the admission. The planner rejects missing dependencies, cycles, duplicate names, repeated list entries, and duplicate bindings. It orders prerequisite layers by descending priority and then ascending ID. Delivery preserves its existing child IDs, Work IDs, manifest shape, and merge order.
3. On each pass, read the admitted items and the children belonging to this composition. Verify ownership before treating any existing ID as materialized. `materialize($items, $existing)` proposes one `create` with the item and its ordered dependency instance IDs, or `activate` when all exist. A restart can reuse the same binding.
4. Once activated, call `decide($items, $observed, $capacity, $parallel)`. A missing child now raises an error. Recreating it could discard history.

## Interpreting a snapshot

The adapter maps each child instance ID to `pending` (eligible for scheduling), `active` (including recoverable waits), `succeeded` (required result obtained), `cancelled`, or `failed` (terminal without the required result). The capacity snapshot has a `workers` hash keyed by instance and an `owners` hash mapping each resource name to a hash of owning instances. Include competing work outside the composition when it shares capacity.

| Proposal | Adapter responsibility |
| --- | --- |
| `empty` | Handle a plan with no children according to project policy. |
| `dispatch` | Resolve `inputs` in declared prerequisite order and start the item under its pinned policy. |
| `cancel` | Record cancellation of a pending item with an explicitly cancelled prerequisite. |
| `wait` | Reobserve when a child progresses or capacity changes. |
| `failed` | Inspect the listed terminal failures or cancellations. Independent work has finished. |
| `join` | Aggregate all successful children in admitted order and persist a receipt. |

A retryable failure keeps its dependents pending. A terminal failure permits independent work to finish. Once only unreachable dependents remain, the parent receives a failure proposal. No worker is required to propagate cancellation. A proposal alone grants no claim. Apply one operation under the controller lock with the expected visit and replay identity, then refresh the snapshot.

## Two integrations

[Delivery](../lib/Actualization.pm) spans multiple parent visits. It binds children in the admitted manifest, creates Telos Work, and uses the existing delivery admission snapshot. Delivery resolves successful children to integration receipts and combines Git candidates. The final candidate still goes through testing, review, and publication.

[The language comprehension fixture](../tests/workflow-composition.t) uses one parent visit and the existing `workflow child start/list/join` commands. Two independent readings feed a comparison. The fixture supplies deterministic observations in place of model calls, replays child creation and the join, and checks that the comparison sees both interpretations in declared order. Run it with `prove tests/workflow-composition.t`.

Use this Perl interface for planning children whose results the parent will collect. When the source can finish immediately, a [handoff stage](servitor.md#hand-off-a-result-to-another-workflow) can start the next workflow under the same Run. The [correction fixture](../tests/workflow-successor.t) sends a result for review, returns feedback to a fresh visit and resumes across controller restarts.
