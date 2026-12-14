# Operator Runs

An operator Run gives an objective a durable identity and a history of operator decisions. You can create one before an interview or pin it to a published Telos Spec revision. Two Runs can use the same Spec and have independent lifecycles.

**R1 records decisions only.** Every receipt has `spending_enabled: false`, even when the Run is active. Creating one starts no workflow and calls no provider. Pausing or closing one leaves existing scheduled work alone. Use [project controls](resources.md) for today's provider limits.

## Start from a brief

Run the following command from the project directory.

```sh
servitor authorization create --file - <<'JSON'
{
  "operation_id": "trial-001",
  "objective": "Create a replaceable workflow creator for approved Specs"
}
JSON
```

For a published Spec, supply `spec` with the exact reference, optionally alongside an objective. Replace the example UUID and revision with values from `servitor telos spec list`.

```json
{
  "operation_id": "trial-002",
  "spec": "telos:spec:04fd52b3-2036-4bfc-a86d-bb7c298fbd23:1"
}
```

The revision must exist in this project. A later publication leaves the source unchanged. The reference identifies the objective and conveys no delivery approval. Allocations and concurrency settings are not accepted by this command.

## Inspect and change state

Save the returned `authorization_id` as `ID`. The following example assumes a new Run at revision 1.

```sh
servitor authorization list
servitor authorization show --id "$ID"
servitor authorization pause --id "$ID" --expected 1 --operation-id hold-001
servitor authorization resume --id "$ID" --expected 2 --operation-id resume-001
servitor authorization close --id "$ID" --expected 3 --operation-id close-001
servitor authorization history --id "$ID"
```

The CLI prints one JSON receipt per line. Each receipt contains the original source and provider root, the authorization and operation IDs, revision, action, resulting state and Unix timestamps. List and show return current receipts. History returns all revisions in order.

- Creation starts at `active`. Pause moves to `paused` and resume returns to `active`. Closing either state is permanent.
- Choose one operation ID per intended change within the project. Retry an interrupted request with the same ID and exact inputs, including the original expected revision. This returns the original receipt even after later changes. Use show to read the latest state.
- A different request using the same key conflicts. A new operation against a stale revision also conflicts. Read the current state before deciding whether to issue another change.
- Linked Git worktrees share the ledger. The original provider checkout stays recorded on replay. A separate clone has its own scope.

The ledger shares the local scheduler database and its filesystem trust boundary. Anyone with equivalent local access can edit project state. The ID is for correlation. It is not a credential. The existing `servitor run` controller and `servitor run show` scheduled launch IDs keep their current meanings.

See the [implementation sequence](plans/budgeted-runs.md) and [lifecycle tests](../tests/authorization.t).
