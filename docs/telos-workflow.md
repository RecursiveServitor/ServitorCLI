# Telos workflow

The project can separate interpretation from drafting. The [Telos artifact](../workflows/telos.json) accepts a composer brief and an optional Spec revision. Its [Interpreter role](../workflows/telos-interpreter-v2.md) describes how to infer requirements, inspect project evidence, distinguish assumptions from commitments and decide when to ask. The project selects the executor through its `default` profile.

## Opt in

Copy the artifact to `.servitor/workflows/telos.json` and the role to `.servitor/roles/telos-interpreter.md`. Register the artifact under `telos` in the project's `workflows` map and select it with `entry_points.brief`. If an explicit composer default is present, use `{"selection":"telos","trigger":"intake"}` there. Register a drafting workflow under `spec` before selecting Telos. Check both selections with `servitor workflow check`. The selection names are editable. Keep each handoff's destination in sync with the registry.

The starter bundle and `servitor telos interview` retain the [combined interview](telos-interview.md). Existing visits continue under their pinned policies.

## What survives a restart

Each Interpreter visit receives the original inputs and the ordered transitions. An amendment retains its attached Spec's ID, revision, body and obligations even if the current revision changes. The Interpreter can inspect the project within its existing authority. It can proceed directly to drafting.

| Result | Durable record | Next step |
| --- | --- | --- |
| `ask` | `intent` holds current commitments. `basis` records rationale, derivations, evidence, uncertainty and supersession. `question` holds the unresolved choice. | An operator decision shows the question with the current account and binds the response to its visit and question digest. |
| `answer` or `correct` | The operator's words and the decision receipt stay in history. | The Interpreter reconciles the answer or corrected premise before asking again. An earlier question cannot accept a second answer. |
| `stop` | The last partial account remains inspectable. | The interview ends without drafting. |
| `ready` | The complete current `intent` and `basis` plus `deliverables` and how to assess them. | A [handoff](servitor.md#hand-off-a-result-to-another-workflow) starts the project’s Spec workflow under the same Run. |

Use `servitor workflow decision list --id INSTANCE --open` to recover a pending decision. Use `servitor executor trace INSTANCE` to read prior rounds, including superseded questions and answers. The destination receives the original brief, title, pinned base when present and only the final assessment. Its predecessor link leads back to the full transcript. Completing Telos authorizes no publication or implementation.

The [scripted integration test](../tests/telos-workflow.t) drives the composer, scheduler, executor profile, decisions and handoff in a temporary project. It checks data flow and recovery. Evaluating how well a model recognizes a genuine tradeoff requires separate observation.
