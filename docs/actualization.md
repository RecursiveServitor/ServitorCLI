# Actualization

Configure a Git project once to plan and deliver changes from approved Telos proposals.

## Approval-driven delivery

Select the bundled delivery workflow in `.servitor/workflows.json`.

```json
{
  "version": 1,
  "workflows": {"delivery": "builtin:telos-delivery"}
}
```

The [bundled artifact](../workflows/telos-delivery.json) subscribes to `telos.spec.published` for revisions with approved criteria and a delivery admission. It uses the local `delivery` branch by default. Choose an existing local branch that Servitor may advance and leave it unchecked out while the controller runs. To change the branch, providers, or Work concurrency limit, copy the artifact into the project and point the selection at the copy. The subscription preparation declares the target and concurrency, and the parent and child stage policies select their own providers. Start the controller to activate the subscription before publishing revisions you want delivered.

Existing approval-driven configurations in `.servitor/actualization.json` still work. Servitor translates their branch, providers, and parallelism into the same bundled subscription. For example, an existing checkout can continue to use:

```json
{"mode":"approved-specs","target":"refs/heads/delivery","provider":"codex","parallel":2}
```

Start `servitor run` in the project checkout. Open the canvas with `servitor web`, submit a brief, and answer any clarifying questions. The proposal shows the spec, the criteria Servitor will verify, and the delivery branch. Approve the proposal to queue delivery. Servitor creates the Work, runs independent items concurrently, and advances the branch after combined verification. Revised proposals carry their own approved criteria. Keep the existing approval-driven interview entry point when you want that proposal and approval experience.

Use `servitor telos delivery list` or the published spec on the canvas to inspect delivery status, the resulting commit, or a blocker. A completed delivery retains its evidence at the commit it verified.

## Provider overrides in existing configuration

Use the `providers` object to select a different adapter for each stage. The names resolve through [the project's provider directory](../README.md#providers).

```json
{
  "mode": "approved-specs",
  "target": "refs/heads/delivery",
  "providers": {
    "planning": "prioritizer",
    "implementation": "implementer",
    "testing": "validator",
    "review": "reviewer"
  },
  "parallel": 2
}
```

Set `provider` to supply a default for any omitted stage. A configuration with only `provider` uses that adapter throughout. Supply all four stage names when you omit the default. Testing and review each use their configured adapter for individual Work and for the combined candidate that gates delivery. For an approval-driven interview, Servitor uses the default provider when given and the planning provider otherwise. An explicit `telos interview start --provider NAME` overrides that choice for the interview.

Servitor records the stage providers when it starts a batch and carries them into its Work workflows and planning retries. For a selected artifact, provider edits apply to later subscriptions. A running batch keeps its pinned policies. Projects using `.servitor/actualization.json` retain the existing rule that changing a provider revokes authorization for the running batch.

## Single-spec delivery

The following walkthrough covers the existing `spec_id` configuration. In this mode, define the criteria for each spec revision explicitly.

Use a [configured provider](../README.md#providers) that supports structured results. This walkthrough creates a disposable repository and uses the bundled `codex` provider. For an existing project, run from the checkout that will host the controller, use its published spec ID and revision, and choose a delivery branch you authorize Servitor to advance.

```sh
cd "$(mktemp -d)"
git init -q
git config user.name 'Servitor example'
git config user.email 'servitor-example@example.test'
printf '#!/bin/sh\necho hello\n' > greet
chmod +x greet
git add greet
git commit -qm 'Add greeting command'
git branch delivery
```

The delivery branch must already exist and stay unchecked out in every worktree during publication. In the following output, check that no worktree has `branch refs/heads/delivery`. Verify that the controller account can create Git commits and that Git supports the merge command used to combine sibling candidates.

```sh
target=refs/heads/delivery
source=$(git rev-parse --verify "$target^{commit}")
git worktree list --porcelain
git var GIT_AUTHOR_IDENT
git var GIT_COMMITTER_IDENT
git merge-tree --write-tree "$source" "$source"
```

Publish the example spec. If you published a spec through the canvas, take the ID and revision from its publication and start with the obligation definition.

```sh
publication=$(printf '%s\n' 'When run with --help, greet prints Usage: greet. With no arguments it prints hello.' |
  servitor telos spec publish --title 'Greeting command help' --body-file -)
spec_id=$(printf '%s\n' "$publication" | perl -MJSON::PP -0777 -ne 'print decode_json($_)->{id}')
revision=1
```

Define the criterion for this revision. The example's baseline script prints `hello` unconditionally, so record that source as unsatisfied. In a real project, use evidence from the configured branch tip. A missing assessment is also a gap and can prompt a verification item.

```sh
servitor telos obligation define --spec-id "$spec_id" --revision "$revision" \
  --id greet-help --scope greet --criterion 'greet --help prints Usage: greet.'
git show "$source:greet"
servitor telos obligation assess --spec-id "$spec_id" --revision "$revision" \
  --id greet-help --source "$source" --status unsatisfied \
  --evidence "git:$source:greet" --operation-id "greet-help-baseline-$source"
servitor telos obligation list --spec-id "$spec_id" --revision "$revision" --source "$source"
```

Once the initial obligations and evidence are recorded, create `.servitor/actualization.json` at the root of the controller's Git checkout. This configuration authorizes the controller to advance the delivery branch. It applies to this spec ID across revisions. Use the same checkout when running the canvas and controller so both read that configuration.

```sh
mkdir -p .servitor
(
  set -C
  cat > .servitor/actualization.json <<CONFIG
{"spec_id":"$spec_id","target":"$target","provider":"codex","parallel":2}
CONFIG
)
planning=$(servitor step)
printf '%s\n' "$planning"
instance=$(printf '%s\n' "$planning" | perl -MJSON::PP -0777 -ne 'print decode_json($_)->{instance}')
```

The first step in this fresh project reports `planning_requested` and an instance ID. Run `servitor run` in a second terminal in the same checkout and use the original shell for inspection. You can also drive the loop one receipt at a time with repeated `servitor step`. The canvas shows the planned Work, prerequisites, and the final target and commit. Specs outside this configuration can use the canvas's **Implement this revision** action to start a single-Work delivery. See the [canvas guide](telos-interview-web.md#implement-a-published-spec).

## Inspect delivery and accept Work

Use the planning instance ID from the receipt, Workflow list, or canvas. The history includes the integrated commit after a successful delivery. Re-resolve the delivery tip before inspecting obligations because `list` defaults to the current checkout's `HEAD`.

```sh
servitor workflow instance list
servitor workflow transition history --id "$instance"
servitor action list --instance "$instance"
servitor telos graph
source=$(git rev-parse --verify "$target^{commit}")
servitor telos obligation list --spec-id "$spec_id" --revision "$revision" --source "$source"
servitor telos work list --spec-id "$spec_id" --spec-revision "$revision" --state open
```

The parent reaches `done` after integrating the verified candidate. The controller then assesses each obligation with evidence for that exact delivery commit. A successful delivery can leave obligations open. Each Work item has its own acceptance decision and can still be open. Inspect its evidence before accepting the current Work revision. Set `work_id` and `work_revision` from the Work record, choose `evidence_id` from that revision's evidence, and write the acceptance rationale to `rationale.md`.

```sh
servitor telos evidence list --work-id "$work_id"
servitor telos work accept --id "$work_id" --expected "$work_revision" \
  --evidence "$evidence_id" --rationale-file rationale.md
servitor workspace list
```

The controller removes eligible task workspaces after Work is accepted or superseded. The workspace list shows any cleanup blocker. See [task workspace cleanup](servitor.md#candidate-submission) for retention and recovery behavior.

## Publish and admit the next revision

Publish the next revision through the canvas or the CLI. This example carries the original criterion forward and adds a new one.

```sh
printf '%s\n' 'When run with --help, greet prints Usage: greet. With no arguments it prints hello. The repository README documents both forms.' |
  servitor telos spec publish --id "$spec_id" --expected "$revision" --body-file -
revision=2
servitor telos obligation define --spec-id "$spec_id" --revision "$revision" \
  --id greet-help --scope greet --criterion 'greet --help prints Usage: greet.'
servitor telos obligation define --spec-id "$spec_id" --revision "$revision" \
  --id greet-docs --scope README.md --criterion 'The README documents greet and greet --help.'
source=$(git rev-parse --verify "$target^{commit}")
servitor telos obligation list --spec-id "$spec_id" --revision "$revision" --source "$source"
```

Run `define` for every applicable criterion on the new revision, even when reusing an existing obligation ID. A new revision with zero definitions contributes zero gaps to planning. An earlier assessment applies when the obligation ID, criterion, scope, and source commit all match. The projection reports `stale_evidence` when earlier evidence exists but no longer applies, and `missing_evidence` when there is no assessment history for that obligation. If all definitions and initial evidence must be part of the same planning snapshot, stop the controller before publishing and restart it after recording them.

## Diagnose idle or blocked work

`servitor run` reconciles eligible Workflow visits and unfinished actions from durable state. An open Telos Work record needs a workflow or dispatcher to execute it. A stopped controller can leave decisions waiting for reconciliation. Check the same project checkout in each command.

| What you see | What to inspect or do |
| --- | --- |
| `step` reports `idle` | Read the latest published revision, list its obligations at the current delivery tip, and list Workflow instances. An empty projection means there are no definitions for that revision. If every obligation is satisfied, there is nothing to plan. A terminal attempt can also leave the controller idle. |
| `step` reports `waiting` | Read any blocker in the receipt. Run `servitor status` for pause state and outstanding actions, and `servitor action list --instance "$instance"` for visit-specific actions. Use `servitor resume` if the controller is paused and you intend to resume launches and publication. |
| An action is `preparation_blocked` | Use `servitor action show ACTION_ID` to read the blocker. Correct its cause and let the controller retry that visit. For a failed run or unclear outcome, follow [Retry and recovery](#retry-and-recovery). |
| The parent is terminal, such as `blocked`, `rejected`, `observed`, or `cancelled` | Read its transition history and actions for the reason or plan dispositions. The same spec revision, delivery ref, delivery commit and gap snapshot reuse the recorded request identity. Restarting the controller or changing only provider or parallelism leaves that identity intact. A new applicable assessment, a new admitted revision, or a moved target can produce a new request if gaps remain. |

## Retry and recovery

Open the failed workflow node and select **Retry**. This applies to planning, implementation, testing, review, and other workflow stages. A retry of a known failure keeps the same node, pinned inputs, and role instructions. Leave the controller running to pick up the queued attempt.

When Servitor cannot establish what an attempt accomplished, the node shows **Investigating**. The recovery executor checks the available evidence. Any question for the operator appears on the same node and can be answered through the composer. If the investigation stops with an unresolved outcome, **Retry** starts another investigation. Choose the recovery provider with `recovery.provider` in `.servitor/workflows.json`. The default is `codex`. [Workflow retry and recovery](servitor.md#workflow-retry-and-recovery)

From the CLI, read the node’s retry descriptor with `servitor telos graph` and use its action ID, visit, and attempt ID.

```sh
servitor workflow retry --id "$action" --expected "$visit" \
  --attempt "$attempt" --operation-id "$operation_id"
```

Generate a UUID for `operation_id` when you request a retry. If the acknowledgement is lost, resend the same inputs and operation ID to recover the receipt. For an invalid structured result, `servitor run show RUN_ID` identifies the saved diagnostics, including the rejected result.

For an older batch that cancelled dependents after an executor error, use **Retry** on the failed Work workflow node. Servitor checks that the original spec revision, delivery base, and workspace checkpoint still apply. It reopens the existing batch and restores only the dependent visits cancelled because of that failure. The original cancellations and failure remain in history. A single-spec project can use its current provider configuration for the resumed work.

### Retry a failed planning attempt

An older delivery record may show **Retry planning** after a terminal planning failure or a rejected plan before Work was created. That path creates a replacement workflow and keeps the original in history. Its CLI equivalent is `servitor actualization retry --instance INSTANCE_ID`. The replacement requires an unchanged target tip and gap evidence, current authorization, and a free delivery lane.

## Planner and integration contract

The planning provider acts as Prioritizer and returns outcome `ok` with `refs.plan` containing a JSON-encoded string. The following `plan.json` example accounts for four gaps.

```json
{
  "version": 1,
  "items": [
    {
      "id": "help",
      "mode": "implement",
      "instructions": "Add greet --help.",
      "criteria": "greet --help prints Usage: greet.",
      "priority": 2,
      "obligations": ["greet-help"],
      "requires": [],
      "resources": []
    },
    {
      "id": "docs",
      "mode": "implement",
      "instructions": "Document both invocation forms.",
      "criteria": "README shows both forms.",
      "priority": 1,
      "obligations": ["greet-docs"],
      "requires": [],
      "resources": []
    },
    {
      "id": "check",
      "mode": "verify",
      "instructions": "Check both CLI invocation forms together.",
      "criteria": "The documented examples match greet output.",
      "priority": 1,
      "obligations": ["greet-examples"],
      "requires": ["help","docs"],
      "resources": []
    }
  ],
  "dispositions": [
    {
      "obligation": "greet-locales",
      "kind": "blocked",
      "reason": "Supported locales need an operator decision."
    }
  ]
}
```

Encode it in the scheduler’s [structured result format](../README.md#scheduled-dispatch-receipts). The bundled Codex adapter translates its own structured reply into this format.

```sh
perl -MJSON::PP -0777 -ne 'print encode_json({outcome => "ok", refs => {plan => $_}}), "\n"' plan.json
```

The plan has version `1`, up to 32 items, and a disposition for each gap the items leave uncovered. Item IDs must be unique. Each item lists its obligations, actual predecessors, and any exclusive resource names. Higher integer priorities start first among eligible items. A `verify` item starts by checking its prepared source. Dispositions are `covered`, `blocked`, or `no_change`, each with a reason. A `covered` disposition also needs a `work` reference to existing open Work for the same spec revision that is eligible for reuse. Dispositions preserve the planning decision. Only assigned obligations with explicit passing evidence qualify for automatic satisfaction.

Servitor validates the plan against the current spec, source and gap evidence before starting Work. Reconciliation uses stable IDs so a partial materialization can be replayed. The configured `parallel` limit defaults to 2 and accepts values from 1 through 99. It bounds active Work slices, including their testing and review, while resource names reserve exclusive use across active slices. A dependent item starts from the retained combination of its predecessors' integrated commits. When a prerequisite fails, its dependents show **Blocked by** the prerequisite and remain eligible to run after it integrates. Work with satisfied prerequisites can continue. Explicitly cancelling a prerequisite cancels work that requires it.

### Worker slots and exclusive resources

Each delivery visit competes for a worker slot and all the exclusive resource names pinned to its Work item. The controller checks active children across the project. During reassignment the replacement inherits the existing slot and resources. A failed attempt or a recovery waiting for input releases the slot while retaining its exclusive resources. Recovery execution and checkpoint retries must reacquire capacity.

Restoring a previously blocked workflow visit is different. That visit released its resources when it became blocked. Its replacement waits for both capacity and resource availability before registering a handoff. Two restorations waiting for the same resource cannot reserve it against one another. Once one is admitted, the next controller step sees its claim.

### When verification finds a problem

For a `verify` item in the bundled delivery workflow, a failed test or rejected review starts a read-only `diagnosing` visit. A failed executor still follows execution recovery. The diagnostic provider receives the negative result, visit history and the [approved interview](plans/quiescence-and-reflection.md#original-intent-in-reflection) when available. Choose an adapter authorized to receive that material and enforce read-only execution. In the stage-provider configuration this uses the testing provider. In a project copy, configure the child’s `diagnosing` provider explicitly.

| Outcome | What happens next |
| --- | --- |
| `investigate` | Testing uses an alternative check on the same candidate. The record identifies the basis, check and reconsideration condition. |
| `infer` | Testing continues under a recorded assumption. The record explains its basis, consequence and what would change it. |
| `tradeoff` | **Needs you** shows two options, their costs and why context did not settle precedence. A text response sets the preference and queues verification again. |
| `limit` | The item stops with a reason, such as a missing grant to access a test service. Inspect the blocked admission with `servitor telos delivery list`. |
| `permission` | A proposed edit exceeds verification authority. Review the proposed operation and its basis before choosing one of the actions below. |

The bundled `verification.v1` interpreter permits one automatic recheck via `investigate` or `infer` and one preference question per candidate in this Work item. A restart preserves those limits. Inspect `servitor workflow transition history --id INSTANCE` for the disposition. The provider judges whether the evidence is persuasive. The controller checks the candidate, fields and available outcomes.

- **Authorize a fix** sends the same Work and its evidence to implementation under the pinned criteria. The resulting candidate must pass testing and review.
- **Check again** starts testing on the same candidate. A further negative result returns to diagnosis with the same automatic limits.
- **Stop this item** records a required reason and cancels the item. Work that requires it is cancelled. Independent items can finish, but the batch cannot publish.

While the decision is open, dependents stay blocked and independent items can use the worker slot and exclusive resources. Responses that continue work return through ordinary admission. A preference response grants no edit permission. A response is tied to the visit and candidate. It cannot certify satisfaction or publish a change. The CLI exposes the same requests through `servitor workflow decision list --open`. Existing batches retain their pinned definitions. Custom workflow copies need the updated child states, transitions, and policy to offer these choices.

### Letting a project choose its own diagnosis

A project can keep the approved interview and candidate binding while choosing its own responses to new evidence. In a copy of the delivery workflow, change the child diagnosis stage's `result_interpreters` values from `verification.v1` to `verification.candidate.v1`. Leave `include_history` and `recovery.read_only` enabled. All verification bindings on one stage share a single context because the provider needs its inputs before it chooses an outcome.

For example, a project can define the following stage with its own vocabulary.

```json
{
  "provider": "validator",
  "include_history": true,
  "recovery": {"read_only": true},
  "outcomes": {"sample": "measure", "infer": "proceed"},
  "result_interpreters": {
    "sample": "verification.candidate.v1",
    "infer": "verification.candidate.v1"
  }
}
```

Declare the corresponding transitions in the workflow. Require `candidate` on each interpreted transition along with whatever references the project needs. For example, `measure` might require an `observation`. Bind each outcome that needs this check. The interpreter checks the declared fields and candidate, and supplies the same `verification.intent` as the bundled preset. An unavailable interview stays unavailable.

This option leaves the outcome list intact. The project owns the method, stopping criteria and any limits on repeated checks or questions. A project that needs a hard limit can encode it in the available transitions or enforce it in its own tool. A prompt alone cannot enforce a budget. Keep permission checks at the operation that needs the grant. An inference conveys no new authority, and an uncertain write still follows receipt recovery.

The [scripted delivery example](../tests/verification-revise.t) reads the tracked output after a cache miss, measures it, then uses an approved preference to resolve the ambiguity. The candidate stays fixed. The controller is interrupted after the first investigation request commits. On restart each check runs once. The original preset remains available for projects that want its single recheck and question limits.

### Combined verification

The final candidate is assembled from integrated child receipts, tested and reviewed in separate visits, and fast-forwarded through the Git publication gate. Conflicts, target movement, or failed verification preserve the candidate history and the obligation for inspection. The [actualization fixture](../tests/actualization.t) exercises real Git, controller, Workflow, and Telos state with a deterministic provider. A live self-hosting pilot needs an admitted improvement and an authorized integration target.

The parent tester returns `refs.candidate` and a string in `refs.report`. For successful tests, JSON-encode the following kind of report inside that string.

```json
{
  "version": 1,
  "observations": [
    {
      "obligations": ["greet-help"],
      "outcome": "pass",
      "detail": "./greet --help exited 0 and printed the documented usage."
    }
  ]
}
```

Use IDs assigned to admitted plan items. A check can cover several obligations and an obligation can have several checks. Report failures or incomplete verification through the workflow's failure outcome. Before advancing the branch, Servitor checks the combined candidate's version 1 report against the original admission manifest. An explicit `fail` for any assigned obligation blocks publication even if the tester reports overall success and the reviewer approves. A malformed sibling observation cannot hide that failure. Missing or inconclusive evidence alone permits publication. A retry that finds the candidate already landed records the receipt.

The bundled delivery workflow releases the publication reservation and takes the `recheck_dispute` transition once. A fresh tester session receives the same candidate, the original report in `refs.disputed_report` and the disputed IDs in `refs.disputed_obligations`. A successful recheck goes through a fresh review session. Publication requires a valid new report with only passing observations for every disputed ID and no new assigned failure. The controller checks the observations. The reviewer judges whether the evidence explains the earlier failure.

A persistent contradiction leaves the admission blocked. Inspect the reason with `servitor telos delivery list`. Workflows without this transition retain the original blocking behavior. The recheck neither edits the candidate nor requests an operator decision.

### Repairing a confirmed integration defect

Repair is off by default. To authorize one repair in a project copy of [the delivery workflow](../workflows/telos-delivery.json), set `subscriptions[0].prepare.repair` to the JSON boolean `true`. Set `policy.states.repairing.provider` to an implementation adapter authorized to edit a task workspace. Select the copy in the project registry and run `servitor workflow check NAME` before starting a new batch. Existing batches retain their original grants. Changing the repair stage or removing the grant invalidates pending authority.

The combined tester must return the `failed` outcome for a confirmed defect, the exact candidate and a version 1 report. For example, a test of the assembled consumer could return this observation inside `refs.report`.

```json
{
  "obligations": ["outputs"],
  "outcome": "fail",
  "detail": "With both inputs present, the consumer selected the wrong value.",
  "regression": {"command":"perl consumer.pl","expected":"alpha","actual":"wrong"}
}
```

All failed observations need an assigned obligation and a concrete mismatch. An unavailable check, an invalid report or overall success with contradictory evidence cannot by itself authorize edits. The controller treats the three regression strings as evidence. It never runs the reported command. Providers are responsible for reproducing failures safely and reporting results accurately.

The batch creates one successor Work item at the failed commit. Its ID is deterministic across interruption. The original report remains in the `report_defect` receipt. The `start_repair` receipt binds the successor, failed commit and counterexamples to the existing batch and approval. The implementation session checkpoints a new candidate. Testing must repeat every regression and return matching `command` and `expected` strings with `actual` equal to `expected`. A fresh review must approve that candidate. Publication requires a changed descendant of the failed commit, current authority and the original target base.

A second failure exhausts the batch's repair attempt even if the commit ID changes. Inspect `servitor telos delivery list` and `servitor workflow transition history --id INSTANCE` for the reason and evidence. A lost publication receipt is reconciled from Git before any new write.

### Assessing the delivered source

When assessing a delivered source, `fail` takes precedence over `inconclusive`, which takes precedence over `pass`. The resulting statuses are `unsatisfied`, `unknown` and `satisfied`, respectively.

An omitted obligation gets no assessment. A malformed observation, unassigned ID, unsupported version or legacy prose report yields no automatic assessments for the report. Existing assessments remain in the database. Projects with copied or pinned policies need to teach their combined tester this format for new automatic assessments.

Inspect `telos obligation list` for the integrated source. For new automatic assessments, decode the `evidence` string as JSON. It records the assessment policy, candidate, workflow instance, terminal sequence, test, review and publication operation IDs, and the matching observations with zero-based report indexes. Use `servitor workflow transition history --id INSTANCE` to inspect the original receipts. Operator-supplied evidence remains an opaque string.
