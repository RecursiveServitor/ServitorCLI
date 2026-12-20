# Default project workflows

The [current starter](servitor.md#initialize-and-start-a-project) installs Telos, Explore, Spec, Work, Setup and Improvement as separate project workflows. Each can be edited or replaced. The [Telos artifact](../workflows/telos.json) accepts a composer brief and an optional Spec revision. Its [Interpreter role](../workflows/telos-interpreter-v2.md) describes how to infer requirements, inspect project evidence, distinguish assumptions from commitments and decide when to ask. The project selects the executor through its `default` profile.

## One specification per Project

With the current starter, submit the next brief in the same Project. Telos automatically reads the current Spec. Attaching an earlier revision of the same Spec pins that exact context. A proposal based on an outdated revision cannot overwrite a newer publication.

When a brief refers to a previous delivery, the starter directs Telos to [inspect the pinned revision](servitor.md#inspect-delivery-against-an-approved-spec). A stored artifact can be available even when the checkout is empty. The requested comparison belongs in the Spec. An earlier file documents what was delivered and carries no authority to change the requirements.

Run `servitor project specification` to inspect the binding without changing it.

| State | What happens on the next new brief |
| --- | --- |
| `unbound` | With no prior Spec, Telos reserves a Project ID and draft ID. With one existing Spec, Telos adopts its ID and history. |
| `portable` | [Read the snapshot](cli-reference.md#find-or-link-a-specification) here. Submit specification briefs in the publishing Project. A clone carries no local publication authority. |
| `draft` | Briefs share the same provisional Spec ID. Each proposal and response stays in its own interview history. Only one first publication can succeed. |
| `published` | Telos pins the title, revision, body and obligations when the brief is submitted, including while dispatch is paused. |
| `ambiguous` | Inspect the listed candidates. Use `servitor telos spec show --id SPEC_ID` to read each one. Once you know which represents the Project, run `servitor project specification --adopt SPEC_ID` and resubmit the brief. |

Adoption is permanent for this binding. It preserves independent histories and never combines their contents. An attachment cannot choose a different root. Linked worktrees share the binding in the same Servitor state directory. A separate clone can identify the same Project through a portable snapshot or link. It keeps a separate runtime scope.

## Show files in Fold

The starter installs the [Fold skill](../workflows/skills/fold.md) with its tag disabled. To enable it, add `"fold"` to `policy.states.interpret.tags` in `.servitor/workflows/telos.json`. If the stage has no tags, add `"tags": ["fold"]` alongside `"executor_profile": "default"`. Run `servitor workflow check telos` and start a new interview.

The [activity tag](servitor.md#roles-from-tags) adds instructions for presenting a working file beside the matching Fold conversation. It leaves the Interpreter role in place. The executor needs access to Fold's local automation socket. Without a matching session, Telos continues the interview normally.

For an existing Project, copy the skill, merge the `policy.role_bindings.skills` entry from [Telos](../workflows/telos.json) and remove any “Showing the operator a file” section from the installed Interpreter role. Existing workflow instances retain their pinned policy.

## Focus a brief

Attach a Spec revision on the canvas and choose a System or Feature under **Brief focus**. Leave **Whole specification** selected for a general request. A workflow offers the selector when its composer trigger binds `spec.focus` and the attachment contains contracts.

For example, the operator might select the reporting Feature and ask why totals differ across screens. Telos can investigate the shared ledger System, check other consumers and decide which commitments apply. Selecting the report grants no approval for changing a rounding rule. Open **Brief** in workflow history to inspect the selected contract, its immediate dependencies and consumers, and the original Project revision.

The CLI accepts an optional `entity` ID. This example assumes the Project has a published Feature called `report`.

```sh
servitor project brief --file - <<'JSON'
{"id":"check-totals","title":"Totals","entity":"report","brief":"Why do the totals differ across screens?"}
JSON
```

With a title, Telos uses the current Project revision. To discuss an earlier revision, replace `title` with `spec_id` and `expected_revision`. The ID must be active at that revision. Replaying a submission preserves its original selection and dependency revisions.

A Project specification workflow receives `initial_refs.focus` as a JSON string containing `spec`, `id`, `kind`, `revision`, `depends_on` and `required_by`. Both link arrays contain IDs and revisions of immediate neighbors. The complete graph remains in `base_contracts`. The starter passes focus through clarification, decomposition, drafting and return to Telos. Work still uses the scope chosen by the workflow. Earlier copies can opt in by [binding the composer input](plans/telos-composer-workflows.md) and forwarding `initial.focus` through optional handoff inputs.

## Explore a provisional draft

Before first publication, a Project can have enough direction for a prototype or research while requirements are still open. Telos can use the `explore` outcome. Each experiment pins the brief, provisional draft and assumptions. It needs no Systems or Features.

For example, the `telos.explore.v1` interpreter accepts a `request` JSON string like this one.

```json
{
  "draft": "A pocket guide for people learning to identify trees.",
  "assumptions": "The reader has a hand lens.",
  "instructions": "Sketch an entry comparing two similar leaves.",
  "criteria": "Show which distinguishing features require magnification."
}
```

The [Explore workflow](../workflows/explore.json) records Work against that snapshot and sends a read-only visit under the original Run. Its default output is self-contained Markdown. A prototype can be a sample entry, an interaction sketch or another text example. The draft itself grants no permission to change files or publish anything.

- **Feedback** is the default. The operator sees the assumptions and sample together, can give feedback, continue without comments, or end the exploration. A response binds to the digest of that exact preview. Telos receives the preview, its subject, the Work reference and any comments.
- **Research** uses `"mode":"research"` in the request. The workflow sends the findings and digest directly back to Telos. Use it for factual questions that can be resolved without operator judgment.

The Project can change this routing in `outcomes_by_input` or replace Explore. Telos can ask another question, propose a new experiment or produce a Spec for review. The separate Spec approval publishes the first revision. The original draft remains inspectable after publication, and exploratory Work does not count toward delivery. Ending exploration leaves its historical Work record open.

Inspect the Work item on the canvas and choose **Open provisional draft**, or use `servitor telos resolve --ref WORK_REF` and `servitor trace --work WORK_REF`. The latter identifies the workflow instance for `servitor workflow decision list --id INSTANCE`.

## Work against an approved commitment

Suppose a prototype omits the last row of an export. If the approved Spec promises every matching row, Telos can open corrective Work. A request to add PDF output changes the promise and goes to Spec review. Feedback can also prompt a question when the desired outcome is unclear. The [Interpreter](../workflows/telos-interpreter-v2.md) makes that judgment in the Project workflow.

The starter offers the `work` outcome alongside `ask` and `ready`. Its `telos.work.v1` interpreter takes one `request` JSON string.

```json
{
  "kind": "correction",
  "quote": "Export every matching row.",
  "basis": "The last row disappears when the export spans pages.",
  "instructions": "Reproduce the loss and correct pagination.",
  "criteria": "Compare the matching and exported IDs across page boundaries.",
  "entities": ["export"]
}
```

Use `correction` or `investigation`. The quote must occur verbatim in the pinned approved body. The publication must belong to this Project and carry a workflow approval without a legacy delivery admission. A draft or a direct publication goes through Spec review first. Telos must still judge whether the passage actually supports the request. The controller checks identity, text and dependencies.

The controller derives `pins` for direct contracts and their transitive dependencies at the same Project revision. Shared Systems appear once. An empty `entities` array means Project-wide Work. All Project constraints remain in force. An explicitly attached earlier revision stays pinned even when the head moves.

The [Work workflow](../workflows/work.json) records the request once and hands it to Setup under the new brief's Run. No Spec publication or repeat approval occurs. Setup forwards `initial_refs.requested_work` (the revision-qualified Work reference) and `initial_refs.work_request` (the JSON record), along with the approved Spec and its contracts. Implementation and review can inspect the same scope. The separate `work` input continues to select task workspace management. Improvement carries the request through recovery with optional subscription inputs.

The controller checks that the original Work revision is still open when advancing a correction and before each provider entry. Revising or superseding Work prevents a queued writer or reviewer from starting on the withdrawn revision. Existing attempts remain in the Run history. A [verification report](servitor.md#supply-verification-evidence) for the correction must identify the exact Work revision and request digest. Delegated acceptance checks both again.

Use `servitor telos work list` to see the request. [Trace the Work](cli-reference.md#explain-blocked-work) with `servitor trace --work REF` to see the quoted commitment, the reason it covers the request, the visits and any acceptance evidence for that revision. `servitor project deliveries` lists pending requests until workflow selection and associates verification receipts with the Work reference. Delivery verification and the low-level `telos work accept` command record different decisions. Verification alone leaves the Work record open. A delegated policy can [accept the exact delivery](cli-reference.md#accept-verified-work) with its rationale and authority.

## Mixed briefs

“Fix the missing last row and add PDF export” contains two requests. Would restoring the row still be wanted, authorized and independently verifiable if the operator declined PDF? If so, Telos can choose `mixed`. Otherwise it should propose the whole change for review or clarify the dependency with the operator.

For `mixed`, the starter expects the complete `ready` references plus a [Work request](#work-against-an-approved-commitment) in `refs.request`. The request's basis should explain why the repair stands on its own. The interpreter checks the quoted commitment and resolves dependencies against the approved revision. It checks the amendment separately. The [configured handoff](../workflows/telos.json) then starts two workflows under the brief's Run.

- Work receives the original publication, approval, authority, contracts and scoped request. Its evidence stays on that revision even if the amendment publishes first.
- Spec receives the proposed revision and a copy of the dispatched request as `parallel_request`. Spec asks for review. Returning to Telos preserves the request so reconsideration cannot dispatch it again. Ending the proposal leaves the repair running.

### Work during an interview

Suppose the operator asks for the missing row and a printable export, but only the operator knows which format the recipient accepts. The `work_question` outcome combines the usual `ask` fields (`intent`, `basis`, `question`) with one covered `request`. No proposed contracts or new decisions are needed yet. If the answer affects the scope, authority or verification of the repair, use `ask` alone.

The starter opens Work and a [decision in Telos](servitor.md#opening-a-question-at-handoff) in one handoff. The interview shows the question, its basis and the instructions for the independent Work. The operator can answer, correct the premise or end the interview. Ending it leaves the repair running. The interview can ask further questions and use the Project's configured decomposition route when ready. `parallel_request` follows the amendment through review and reconsideration.

The two split routes are independent settings. To hold everything until the interview settles, remove the `work_question` outcome and interpreter, the `split_question` state and policy, and both transitions through it. To keep the requests together through review too, do the same for `mixed` and `split`. Update the prompt to use `ask` while a question is open and `ready` for the whole proposal. Standalone covered requests can still use `work`. The [regression test](../tests/telos-mixed.t) exercises both approaches.

To adopt either route in an existing Project, merge the corresponding Telos state, transitions, interpreter binding and prompt with your installed version. For questions, include the top-level `decision_entries` declaration and point the second target of `split_question` at your Telos selection. Carry `parallel_request` through the Spec return and Telos handoff, and update the Interpreter and Spec writer roles. Check both selections with `servitor workflow check`.

## Decision authority

The starter asks Telos to identify the decisions the operator cares about. The operator reviews the proposed requirements and a **Decision authority** section with the basis for each recorded distinction. Technical proposals remain visible separately. When a boundary needs to change, use **Return to Telos** to revise it. A writer redraft retains the existing boundary.

| Operator statement | Recorded kind | Effect on technical choices |
| --- | --- | --- |
| “Production must use PostgreSQL.” | `requirement` | A conflicting value for the same topic is rejected. |
| “I prefer PostgreSQL.” | `preference` | The workflow can justify another choice. |
| “We use PostgreSQL today.” | `observation` | Evidence about the current installation leaves alternatives open. |
| “Choose the store.” | `delegated` | Telos or the technical workflow chooses. |

The Project controls where this work happens. Each interpreter below is a named `result_interpreters` binding on a workflow outcome.

| Starter workflow and outcome | Interpreter | Result |
| --- | --- | --- |
| Telos returns `work_question` | `telos.work-question.v1` | Check the independent request against the approved revision and bind the unresolved question to the interview. |
| Telos returns `mixed` | `telos.mixed.v1` | Validate Work against the approved revision and check the proposed decisions and contracts separately. |
| Telos returns `ready` | `telos.contracts.v1` | Validate `authority`, account for previous decisions and check the `contracts` proposal. |
| Spec returns `propose` | `telos.review.v1` | Append operator-facing contracts, retirements and decisions from the immutable handoff to the writer’s Markdown before computing the review digest. |
| Spec returns `reuse_prose` | `telos.reuse-prose.v1` | Recover the pinned Project narrative and present it with the proposed contracts and decisions for review. |
| Spec returns `technical` | `telos.revise-technical.v1` | Check the one delegated topic against the approved publication and bind the technical proposal to that revision. |
| Setup returns `ready` | `telos.technical.v1` | Validate the optional replacement `technical` JSON array against the pinned authority. Otherwise inherit the initial choices. |

The [Interpreter role](../workflows/telos-interpreter-v2.md) describes the version 1 record and gives an example. Use consistent topic IDs across both parts. Checks compare explicit IDs and exact values. They cannot infer that two aliases denote the same subject or detect contradictions buried in prose.

`servitor telos spec show --id SPEC_ID --revision N` returns the reviewed `body` and the structured `authority` record. Its `decisions` appear in the review. Its `technical` array is the initial proposal. Inspect `servitor executor trace INSTANCE` for the effective choices passed to implementation. Changing a technical plan leaves the approval and its published text intact. A later brief receives the publication's original record as `base_authority`.

A Project may bind `invalid_result` to a correction transition on an interpreted read-only stage with history. Only `diagnostic` crosses that transition. The rejected attempt stays in the action record. The starter routes corrections back to the same stage, under the same Run and grants. Without a configured transition, invalid results retain the usual failure and retry behavior.

## Revise a delegated technical choice

A Project can authorize a different date format while continuing to require the same unambiguous date on two labels. Suppose the approved decisions mark `date-format` as `delegated`. One System cites that choice and both labels depend on the System. Telos can change the notation and its rationale in the technical record. On its first visit the Spec writer can then return

```json
{"outcome":"technical","refs":{"topic":"date-format"}}
```

The [starter workflow](../workflows/spec.json) binds that outcome to [a validator](../lib/TelosTechnical.pm) and a [publication effect](../effect-providers/telos-revise-technical). The writer supplies only the topic ID. Servitor recovers the approval and exact operator text from the prior Project publication. It checks the complete proposed authority and graph against that publication.

- The topic must already have an explicit delegation and a technical value. Exactly one System must cite it. Other Features and Systems can depend on that System.
- Only that value, its basis or both may change. The System advances one revision. Operator decisions including their bases, Project text, contract wording, identities, links and other choices stay fixed.
- The first publication, redrafts, returns from operator review, legacy admissions and revisions with separate obligations use review. A rejected technical attempt returns a diagnostic to the writer. Use `propose` or `reuse_prose` for the reviewed path. A workflow can still ask for feedback.
- Publication checks the reserved workflow visit, the recorded interpreter result and the exact head. A stale base cannot publish. Repeating an acknowledged operation recovers its own receipt even if the Project later advances.

Use `servitor telos event list` to see the same approval ID with a new publisher, operation and revision. Inspect the new record with `servitor telos spec show --id SPEC_ID --revision N`. Setup receives the new revision, reconciliation and the new brief's Run. Earlier deliveries remain attached to their own revisions. No resource grant or external action is authorized by carrying forward the approval.

Setup can also override technical choices for a particular execution. That changes the implementation inputs for that execution only. A published technical revision becomes the base for future briefs.

Existing Projects can merge the `technical` outcome, interpreter binding, transition, `revise_technical` stage and its outgoing transition from the starter together with the Telos and Spec writer instructions. Projects that keep the earlier Spec workflow continue to review every publication. Run `servitor workflow check spec` after merging.

## Reuse the Project narrative

On an amendment, the starter Spec writer can return `{"outcome":"reuse_prose","refs":{"reuse_revision":"1"}}` for a pinned base at revision 1. This keeps the original Project prose, including its trailing whitespace. Servitor removes the exact old generated appendices using `base_contracts` and `base_authority`, then renders the new ones from the current proposal. A change to a System promise therefore appears in the preview even when the Project narrative stays the same.

This route requires the matching revision, a pinned Spec ID, body, graph and authority. If the original narrative cannot be recovered, the starter sends a diagnostic to the writer. Use `propose` for a fresh narrative. Both routes go to the same operator review. The [LabelPair trial](reviews/live-labelpair-2026-12-17.md) illustrates how copying the generated separator can accidentally trigger a Project-wide change.

Existing projects can adopt the new outcome, transition, interpreter binding and prompt from [spec.json](../workflows/spec.json) together with the [writer instructions](../workflows/spec-writer-v1.md). A workflow with only `propose` continues to work.

## Configurable decomposition

The starter asks Telos to propose Systems, Features and dependencies in its existing interview visit. An exploratory Project can use an empty list. A different workflow can make the split in a later visit or after prototype feedback. Servitor checks the proposal and assigns revisions. The workflow decides which boundaries are useful.

For a separate visit, edit the Project's copy of [Telos](../workflows/telos.json) and its registry as follows.

1. In `.servitor/workflows.json`, add `"partition": "builtin:decompose"` to `workflows`. To customize the prompt or stages, copy [decompose.json](../workflows/decompose.json) into the Project and use its relative path instead.
2. In `.servitor/workflows/telos.json`, change `policy.states.interpret.result_interpreters.ready` to `telos.authority.v1`. End the prompt after the Interpreter role instructions. Leave the interview responsible for intent, basis, deliverables and authority.
3. Remove `contracts` from the `ready` transition's `requires` and from `policy.states.handoff.handoff.inputs`. Set that handoff's `selection` to `partition`. Keep the optional base and feedback inputs. Run `servitor workflow check telos` and `servitor workflow check partition`.
4. To delegate decomposition for mixed briefs too, bind `mixed` to `telos.mixed-authority.v1`. Remove `contracts` from that transition's requirements and the Spec target's inputs under `split.handoff.targets`. Change only that target's selection to `partition`. Tell Telos to supply the independent request and proposed authority, leaving contracts to the separate visit. Preserve the `parallel_request` binding through to Spec. Check all modified selections.

The [separate visit](../workflows/decompose.json) binds `telos.decompose.v1`. It reads the pinned authority and returns only a `contracts` JSON string. Both routes use the same proposal format.

```json
{
  "version": 1,
  "entities": [
    {"id":"ledger","kind":"system","operator":"Round each invoice once.","technical":["rounding"],"depends_on":[]},
    {"id":"report","kind":"feature","operator":"Show invoice totals.","technical":[],"depends_on":["ledger"]}
  ],
  "retired": []
}
```

Here `rounding` must identify a choice in `authority.technical` with its value and basis. Keep operator commitments in prose. A purely technical entry may use empty operator text. IDs start with a lowercase ASCII letter and contain up to 100 lowercase letters, digits, dots, underscores or hyphens. The ID `project` is reserved for the root. Dependencies point to other active entities in this revision. They describe reliance between contracts and can be mutual. Execution prerequisites are separate.

A later proposal receives `base_contracts`. Return the complete set without revision numbers. Keep IDs and kinds stable. Explicitly list retired IDs, including earlier retirements. Reconsideration supplies `previous_contracts` for context. The writer omits the generated Systems and Features section. Ask for a return to Telos at review to change the split. Approval covers the displayed commitments and retirements. Technical choices stay inspectable separately.

```sh
servitor telos spec contracts --id "$spec_id" --revision 2 --entity ledger
```

Omit `--entity` for the whole graph. Each entry includes its own revision, the cited technical choices with their basis, and both `depends_on` and `required_by` with exact target revisions. A change to operator text, cited technical choices or direct dependency IDs advances that entry. A change in a dependency's content alone leaves the referring entry's revision intact. Use the enclosing Project revision to resolve the pair. Later Setup choices are available in the workflow trace.

## Link findings to contracts

The [document](../workflows/document-delivery.json) and [software](../workflows/software-delivery.json) examples use `"contract_coverage": "complete"` in their delivery checks. The reviewer assigns each passing observation to the Systems and Features it checked. Use separate observations for independent findings. For example, a statement and its colour scheme might pass different checks on the same candidate.

```json
[
  {"obligations":["coverage"],"entities":["report","ledger"],"outcome":"pass","detail":"The report matches the sum of the separately rounded invoices."},
  {"obligations":["constraints"],"entities":["theme"],"outcome":"pass","detail":"Dark mode preserves contrast in the totals column."}
]
```

With a decomposed Spec, every observation needs an `entities` array. Use `[]` for a Project-wide finding. In `complete` mode all active IDs need a direct observation on initial or amended delivery. For Work under an existing commitment, the required IDs are the request's direct entities. A dependency link records what a finding relies on. It cannot by itself prove that the reviewer checked the dependency. Projects with complementary selections can use `"contract_coverage": "observations"` and assign coverage across their workflow prompts. This mode validates each link and leaves completeness to project policy. Omitting the setting preserves the existing obligation-only checks.

The controller validates IDs against the workflow's immutable publication, derives revision pins and records `coverage` for validated observations, including [mixed results](servitor.md#preserve-findings-when-a-check-fails). Each index points to the original verification observation, starting at zero. Inspect `servitor project deliveries` for the checks. During [reconciliation](#reconcile-a-changed-specification), a change to ledger rounding flags the report while the theme finding remains available for reuse. A single affected finding keeps the combined result under review. Approval, Work acceptance and delivery verification retain their separate histories.

## Verify Work across repositories

A payout Feature can depend on the response from a service and the field a client reads. The [example workflow](../workflows/repository-delivery.json) checks both implementations together against one approved revision. It assumes the commits already exist locally. Registering a repository grants no permission to provision, edit or push it.

1. In the publishing Project, [track a Specification branch](cli-reference.md#publish-specifications-to-git) before first approval or [migrate existing revisions](cli-reference.md#migrate-existing-specification-history). The example uses a sibling `Payout.Specification` repository.
2. In the same Project, create `.servitor/repositories.json` with the local roots and branches below. Each name selects a distinct Git repository. Paths are relative to the Project root.
3. Copy the example to `.servitor/workflows/repository-delivery.json`. Set `workflows.implementation` in `.servitor/workflows.json` to `".servitor/workflows/repository-delivery.json"` and run `servitor workflow check implementation`. If you change the names, update both the collection prompt and the review policy.
4. Submit a brief for the Feature or request Work against its approved commitment. Use `servitor project deliveries --spec "$spec"` to inspect the result for that revision.

```json
{
  "version": 1,
  "repositories": {
    "service": {"path": "../service", "branch": "main"},
    "client": {"path": "../client", "branch": "main"}
  }
}
```

The collection visit submits the [candidate](cli-reference.md#pin-repository-commits) for this selection. The controller checks that identity before dispatch and gives the verifier the exact commits in `delivery_check.snapshot`. Read committed blobs with `git show COMMIT:PATH`. A stale submission takes the repair route without launching a verifier. A branch change during review also requires a fresh candidate. The workflow's follow-up limit applies to both.

In a `git_repositories` check, each observation names the `repositories` it used. Selective reviews require explicit lists. Other reviews treat an omitted list as a dependency on every selected repository. Together the observations must cover every member. For each obligation in `joint_obligations`, at least one passing observation must explicitly name all members. For example, the joint finding in the payout check could read

```json
{
  "obligations": ["integration"],
  "entities": ["payout"],
  "repositories": ["service", "client"],
  "outcome": "pass",
  "detail": "The client's amount field reads 1990 cents from the service response."
}
```

If only the client advances, `repository_review` marks the client and joint findings `recheck`. A separate service-only observation stays `unchanged`. The original receipt keeps all three commits. The combined delivery becomes incomplete and cannot support `telos work accept --verified-delivery` for the changed pair. After a Specification revision, `servitor project reconcile` also checks each finding's contract dependencies.

A failed joint check can still establish a fact about the service. Return each observation separately with a concrete outcome and detail. For example, a service check can pass for 1,990 settled cents while the client and joint checks fail because the client reads the 1,989-cent estimate. The service observation can stay `unchanged` while the combined result, failed observations and inconclusive observations require a recheck. Improvement receives the findings with the failed receipt. Acceptance still requires a verified delivery.

## Repair a failed repository check

The [repair workflow](../workflows/repository-repair.json) can correct the client on a **correction** Work request. The controller applies a single edit and the workflow collects the resulting commits for [selective reverification](#recheck-only-affected-obligations). Work acceptance remains a separate operator decision.

Use this only where the approved commitment permits implementation changes. The controller checks the publication identity, open Work revision and correction kind. The Project operator is responsible for matching the configured permissions to the meaning of the commitment. An investigation or a joint failure alone cannot authorize a repair.

1. Follow the [repository setup](#verify-work-across-repositories) above. Give the controller a local client branch that is not checked out in any worktree. A bare repository works.
2. Allow specific existing files in the client entry of `.servitor/repositories.json`. For example, use the following registry for a payout client.

   ```json
   {
     "version": 1,
     "repositories": {
       "service": {"path": "../service", "branch": "main"},
       "client": {"path": "../client.git", "branch": "main", "repair_paths": ["render.mjs"]}
     }
   }
   ```

3. Copy the repair workflow into the Project, point `workflows.implementation` at that file and run `servitor workflow check implementation`. Keep the effect target in the operator-installed policy. Generated workflows cannot install effects.
4. Submit a correction brief, then inspect `servitor project deliveries` and the commit action with `servitor action show ID`. The effect receipt records the parent, new commit in `release`, changed path and source actions.

The implementation executor reads pinned Git blobs and proposes a JSON string named `edit` with `path`, `before` and `after`. The controller requires a validated failed observation scoped only to the target, followed by the applied proposal in the same workflow and Run. It checks the grant pinned at review, the current publication and every input commit before applying. The edit replaces one unique, nonempty literal in a regular UTF-8 file up to 1 MiB. Paths use ASCII letters, numbers, underscores, dots, hyphens and directory separators. No globs, traversal, symlinks, new files or mode changes are supported.

The effect builds a commit using a private index. One local Git transaction advances the target from its expected parent and creates a receipt under `refs/servitor/repairs/`. Retain these refs for recovery. After a lost acknowledgement the controller can observe the original operation even if the branch subsequently moved. Other repositories are independently versioned and can change after the preflight check. The next collection and review check the actual resulting pair. Only the target ref and receipt share a transaction.

The example proposes at most one file change per repair visit. It never pushes. The ordinary verification workflow and registries without repair grants retain their read-only behavior.

## Coordinate repairs across repositories

The [coordinated workflow](../workflows/repository-repair-set.json) lets one correction Work repair several files across several implementation repositories. Follow the [repair setup](#repair-a-failed-repository-check) with the coordinated workflow as `implementation`. Grant each eligible repository its exact paths and keep each target branch free of worktree checkouts. For example, add `"repair_paths": ["response.json"]` to the service entry above. Run `servitor workflow check implementation` after configuring both grants.

The installed effect lists the eligible repositories. A proposal can select a nonempty subset. Each selected member needs its own failed check in the same review. The executor supplies one JSON string in `edit`, such as the following object encoded as a string.

```json
{
  "client": [{"path":"render.mjs","before":"row.estimated","after":"row.amount"}],
  "service": [{"path":"response.json","before":"1988","after":"1990"}]
}
```

All substitutions in a file refer to the original blob. Ambiguous, overlapping or collectively ineffective changes fail before publication. The controller checks every target, prepares one commit per repository and records all parents, paths and commit IDs in the action before advancing any branch.

**Each Git transaction covers one repository.** Readers can see a partial set. The controller publishes in repository name order and rechecks the full expected snapshot before each update. Each update compares the local parent and records its operation ref in the same transaction. A restart can reconstruct a missing prepared object and skip updates whose receipts already match. Keep the operation refs.

If the plan stalls, inspect `servitor action show ID` and compare `data.effect.plan` with the branches and receipt refs. Resolve any conflict before requesting Retry. The next step checks the plan again before publication can continue. If an external change must stand, abandon the blocked effect and reassess the current inputs. Abandonment leaves published commits in place. Manual confirmation cannot replace the member receipts.

After every receipt matches, the workflow submits the combined candidate directly for independent review. A later branch movement makes that submission stale. Work acceptance still requires a separate decision.

## Recheck only affected obligations

The [repository example](../workflows/repository-delivery.json) opts in through `delivery_check.selective_reverification`. Each obligation names the repositories it depends on. To check two properties of one client independently, split its obligation in the review policy and describe both checks in the prompt. For the payout example the policy could use these settings.

```json
{
  "kind": "git_repositories",
  "repositories": ["service", "client"],
  "contract_coverage": "complete",
  "obligations": ["service", "selection", "format", "integration"],
  "joint_obligations": ["integration"],
  "selective_reverification": {
    "service": ["service"],
    "selection": ["client"],
    "format": ["client"],
    "integration": ["service", "client"]
  },
  "followups": 2
}
```

The first review runs every obligation. Suppose the service and formatting pass while amount selection and integration fail. The next review depends on what changed.

| Inputs at the next review | Reused | Required |
| --- | --- | --- |
| Same commits | Service, formatting | Selection, integration |
| New client commit | Service | Selection, formatting, integration |
| Both commits changed | None | All four |

The controller considers only the latest applied review of the same state in the same workflow instance. The review must have returned `repair` or `incomplete` with validated observations. The original inputs, including the approval, Specification commit and Work request, must match. So must the policy and role binding. An unavailable or invalid prior report requires a full review. Starting a new Work request or a different workflow starts fresh. A terminal `unresolved` result stays closed.

The executor receives `delivery_check.required_obligations` and `delivery_check.reusable`. Run each required check and return exactly one observation for it with one obligation ID and its declared repository list. The report still identifies the current candidate, Spec and any requested Work. The controller adds eligible passes, then checks the combined report for obligation, contract and joint coverage. Changed inputs during review invalidate the attempt. Existing follow-up limits apply.

Inspect `servitor project deliveries` for `checks[].reused`. Each entry links the combined observation's `index` to its original `action`, `source_index` and `candidate`, even after several repeats. The accepted Work evidence and subsequent Specification reconciliation keep those links. Use `servitor action show` to distinguish the verifier's own `provider_result` from the combined receipt.

Omit `selective_reverification` to keep full reviews and permit multiple observations for one obligation.

## Reconcile a changed specification

Run `servitor project reconcile` to compare the latest published revision with earlier Work. Use `--revision 3` to choose a target. The command reads the bound Project and leaves approvals, visits, Work and evidence intact. It reports the evidence available now, even when a review finished after the target was published.

| Field | How to read it |
| --- | --- |
| `spec` and `base` | Target and preceding publication. The first publication has no base or prior results. |
| `affected` | Contracts added, retired or changed since the preceding revision, plus their dependents. For example, changing ledger rounding reaches both reports and exports even when their own revision numbers stay the same. |
| `affected[].changes` | For a directly changed contract, identifies edits to operator text, added or removed dependencies, and technical choices attached, detached or edited. An edited choice names the fields that changed. Dependents keep their own revisions unless they also changed directly. |
| `project_changed` | A change to Project prose, operator decisions or technical choices outside the graph affects every contract. Generated contract text is compared through the graph. |
| `project_changes` | On amendments, lists changes since `base` to prose, decisions and unscoped technical choices. Entries identify additions, removals, edits and changes in relative order. Edited records name the ID and changed fields, such as `basis` or `value`. An empty list means no Project-wide change. |
| `work` | Each earlier Work revision, its original Spec, state, direct entities, changed pins and recorded evidence. A Work item from revision 1 is compared directly to revision 3 even when revision 2 was identical to revision 3. Provisional Work stays outside this comparison. |
| `deliveries` | Earlier workflow selections with their historical status and latest check references. Follow `action` with `servitor action show` or read all attempts with `servitor project deliveries --spec REF`. |

Read `changes` relative to the preceding publication. For example, a System can advance when a delegated format changes even if the operator reads exactly the same text. Its consumers appear with `reason: dependency`. To judge a finding from an older revision, use its own `changed_pins` and `applicability` in `deliveries[].coverage`. Those compare the original evidence directly to the target.

`unchanged` identifies candidates for reuse. `recheck` flags a changed basis or missing assurance. Examples include a lost quotation, a retired dependency, superseded instructions, manual Work without pins, an unavailable candidate and an implementation override of the published technical choices. A Project-wide request or an initial delivery without coverage links needs review on amendment. Only a verification bound to the target revision can satisfy its delivery check.

In the [StallClose trial](reviews/live-stallclose-2026-12-17.md), the settlement decision changed both `value` and `basis`. The lock-up decision changed only `basis`, but the new explanation included a byte comparison against the original card. A change to the explanation still warrants review.

The starter [Setup subscription](../workflows/setup.json) requests `"optional_inputs": {"reconciliation": "reconciliation"}` on `telos.spec.published`. The subscription receipt pins the JSON string available at intake. On the first publication the lists are empty. The Workflow Designer reviews the affected results and records its reasoning in the plan rationale. Project workflows can omit this input, rename it or route it to a separate review. Use the command again for later receipts. A change does not interrupt earlier visits or transfer their Run budgets.

## Opt in

Fresh projects already have these files. For an [existing project](servitor.md#upgrade-an-existing-project) with a configured `default` executor profile, copy the following files to adopt interpretation and drafting. Keep any existing customizations when merging these examples.

| Repository file | Project destination |
| --- | --- |
| [Telos](../workflows/telos.json) | `.servitor/workflows/telos.json` |
| [Interpreter role](../workflows/telos-interpreter-v2.md) | `.servitor/roles/telos-interpreter.md` |
| [Fold skill](../workflows/skills/fold.md) | `.servitor/skills/fold.md` |
| [Explore](../workflows/explore.json) | `.servitor/workflows/explore.json` |
| [Spec](../workflows/spec.json) | `.servitor/workflows/spec.json` |
| [Work](../workflows/work.json) | `.servitor/workflows/work.json` |
| [Spec writer role](../workflows/spec-writer-v1.md) | `.servitor/roles/spec-writer.md` |

For an earlier copy of the starter, update Telos, Explore, Spec, Work, Setup, Improvement and their role files together for authority and decomposition. Merge local changes. Existing copies keep their installed workflow policy until updated. The Telos artifact declares `project_specification: true`, binds `project.id` and `project.draft_id` at intake and forwards them through handoffs. The Spec artifact carries the draft ID into publication and back through reconsideration. Existing custom workflows keep their own intake behavior. Once a Project is bound, publishers must use its root for new Project revisions.

Merge the selections and entry points into `.servitor/workflows.json`. Selection names are editable. Keep each handoff's destination in sync with the registry.

```json
{
  "version": 1,
  "entry_points": {"brief": "telos", "composer": {"selection": "telos", "trigger": "intake"}},
  "workflows": {
    "telos": ".servitor/workflows/telos.json",
    "explore": ".servitor/workflows/explore.json",
    "spec": ".servitor/workflows/spec.json",
    "work": ".servitor/workflows/work.json"
  }
}
```

Configure [Setup](#add-setup-after-approval) below or point the Work handoff to your own planning workflow. Run `servitor workflow check NAME` for each selection. To keep a review-only installation, omit the technical route described [above](#revise-a-delegated-technical-choice) from Spec and remove the `work`, `mixed`, `work_question` and `explore` outcomes and interpreters, the `open_work`, `split`, `split_question` and `exploration` stages and their transitions from Telos. Existing subscriptions still govern what starts on publication.

The earlier `starter-v1` bundle and `servitor telos interview` retain the [combined interview](telos-interview.md). Existing visits continue under their pinned policies.

## Add Setup after approval

Setup is active in new projects. It decides which workflows should handle each approved revision and can install or adapt them. It starts the selected workflows under the publishing Run once it has recorded a valid plan. Existing projects keep their current behavior until they activate this version of Setup.

For a manual upgrade, copy [Setup](../workflows/setup.json) to `.servitor/workflows/setup.json` and the [Workflow Designer role](../workflows/workflow-designer-v1.md) to `.servitor/roles/workflow-designer.md`. Merge the following entries into the registry above. Preserve existing workflow selections and installation receipts.

```json
{
  "workflows": {"setup": ".servitor/workflows/setup.json"},
  "installation": {
    "implementation": {"executor_profiles": ["default"]},
    "supplement": {"executor_profiles": ["default"]},
    "improvement": {"executor_profiles": ["default"]}
  }
}
```

These names belong to the example. Edit the lists in the workflow to match your project. The first two selections can be combined or used individually. Setup can also customize or replace Improvement independently, preserving its subscriptions. A newly installed workflow with no subscription stays dormant until chosen. Setup forwards the exact Spec reference, title, body, publication, approval and publisher to each chosen workflow. They can run independently. Setup finishes when it has handed off the work. Inspect the [delivery report](servitor.md#inspect-delivery-against-an-approved-spec) with `servitor project deliveries` for the actual outputs, verification attempts and gaps. The optional [software](../workflows/software-delivery.json) and [document](../workflows/document-delivery.json) examples can be adapted to the commitments in the Spec.

Run `servitor workflow check setup` and activate the subscription with a controller step before approving the next Spec. The subscription takes the exact approved revision, its text, approval and publisher, and inherits the publisher's Run. Direct publications without approval are ignored. A later revision cannot replace the original input.

**Migrating an existing project.** Review publication subscribers before activating the updated artifact. Setup uses [exclusive routing](servitor.md#project-workflow-entry-points-and-publication-subscriptions) for approved, workflow-published Specs without a delivery admission. Other ordinary subscribers skip those publications. Give unrelated observers `"routing": "independent"` if they must continue to run. Publications carrying a delivery admission stay on the existing delivery path, including compatibility delivery. Earlier publications keep the routing in effect at publication time. Replacing a record-only copy of Setup does not launch its past choices.

The designer can reuse an existing workflow immediately or [propose changes](servitor.md#let-a-workflow-propose-changes) one at a time. After each change it sees the updated catalog. A stale selection or invalid proposal returns to the designer with the reason. The operator can inspect the resulting rationale on the canvas. Use `servitor project subscriptions` to find the instance and `servitor executor trace INSTANCE` to see the sequence of proposals and the [selection receipt](servitor.md#choose-workflows-from-a-catalog). The final transition's `successors` ref identifies each execution instance.

The [scripted integration test](../tests/workflow-setup.t) exercises installation, reuse, a new complementary workflow, changes to Improvement, competing designs, a registry change after selection, and interruptions before and after the successor transaction. It verifies orchestration. Judging the quality of an executor's strategy requires a live trial.

In the [live amendment trial](reviews/live-spec-amendment-2026-12-15.md), a narrower screen and a replacement timetable made the installed prompts obsolete. Setup changed three prompts while keeping the transition graph and review choices. The two deliveries kept their own workflow revisions. To compare the two results in publication order, run `servitor project deliveries --spec-id "$spec_id"` with the bare UUID. Use `--spec "$spec"` for a single revision-qualified reference.

## Ask for prototype feedback

Setup can select or create a workflow that asks the operator about a draft after Spec approval. For example, a writer stores a prototype and returns its artifact reference as `candidate` and visible text as `sample`. A decision stage can present that version and offer two routes.

```json
{
  "decision": {
    "prompt": "How does this prototype read?",
    "subject_ref": "candidate",
    "preview_ref": "sample",
    "choices": [
      {"id": "change", "label": "Revise", "edge": "edit", "text": "required", "text_ref": "comments"},
      {"id": "continue", "label": "Check this version", "edge": "check", "bind_subject": "candidate"}
    ]
  }
}
```

Route `edit` back to the writer with `comments`. Return the revised version for another round. Route `check` to independent verification with the selected `candidate`. The [delivery test](../tests/spec-delivery.t) follows both routes. During the wait, a controller restart preserves the question, Improvement leaves it open and the Run spends no additional quota on the waiting visit.

A workflow can also keep drafts in its history and store only the chosen version. In the [live departure board trial](reviews/live-prototype-feedback-2026-12-15.md), each request carried the full preview and a SHA-256 digest of the board bytes. Both choices used `bind_subject` and `bind_preview` to preserve the version the operator saw. The writer received the feedback alongside that version. After selection, a separate stage reconstructed the board, checked its digest and stored it. An independent verifier retrieved the artifact and compared its bytes with the selected preview.

For a fixed-width display, put the board in a fenced code block and keep the fence outside the digest. Account for the newline before the closing fence separately so a final newline in the board survives. The [decision API](servitor.md#workflow-decisions) checks the visit and subject. The workflow must establish that the preview and digest describe the same content.

## Reconsider a stalled delivery

[Improvement](../workflows/improvement.json) is installed alongside Setup in new projects. To add it manually, copy it to `.servitor/workflows/improvement.json`, add `"improvement": ".servitor/workflows/improvement.json"` to the registry's `workflows` object, and keep the installation grants from the Setup example. Check it with `servitor workflow check improvement`. The controller can pick up existing stalled deliveries after activation, including while unrelated Work is active.

Improvement reads the approved text and earlier checks for one execution. It can leave the gap open with a rationale, investigate a specific question, or choose a changed or additional workflow to complete the missing work. It can propose one installation before choosing. A rejected proposal or selection ends this attempt with an inspectable error. Setup can replace the policy for future observations.

The continuation receives the original approval, Spec and Run, plus `previous` (the execution instance) and `evidence` (its delivery report entry as JSON). Reuse earlier work and verify the result against the approved text. A new selection alone leaves delivery incomplete.

- Use `servitor project subscriptions` and `servitor executor trace INSTANCE` to see the assessment, investigation, proposals and handoff.
- Use `servitor project deliveries --spec "$spec"` to follow the current result. The replaced entry, including failed checks, is under `previous`. Other selections retain their own receipts.

See [stalled delivery eligibility](servitor.md#observe-one-stalled-delivery) for execution groups and replay rules.

## Follow a brief on the canvas

Submit a brief and leave its panel open. The panel follows the recorded handoff to Spec review, including after a reload. Use **Needs you** to find open questions and reviews. Unsent replies stay in this browser tab. **Request a redraft** and **Return to Telos** each keep their own draft for the current review.

Select a numbered visit in **Workflow history** to inspect that step. Reloading keeps an explicitly selected visit open. The Telos record shows intent, decisions and evidence, and deliverables. Earlier decisions expand to show the question or draft and your response.

After publication, **View approval** reopens the decision that authorized that exact revision. **View Run** opens the originating Run with links to the brief and visits in order. The canvas follows [workflow declarations](servitor.md#present-a-workflow-on-the-canvas) and recorded handoffs, so the project can rename the workflows and states.

## What survives a restart

Each Interpreter visit receives the original inputs and the ordered transitions. An amendment retains its resolved Spec's ID, revision, body, authority, contracts and obligations even if the current revision changes. The Interpreter can inspect the project within its existing authority. It can proceed directly to drafting.

| Result | Durable record | Next step |
| --- | --- | --- |
| `ask` | `intent` holds current commitments. `basis` records rationale, derivations, evidence, uncertainty and supersession. `question` holds the unresolved choice. | An operator decision shows the question with the current account and binds the response to its visit and question digest. |
| `answer` or `correct` | The operator's words and the decision receipt stay in history. | The Interpreter reconciles the answer or corrected premise before asking again. An earlier question cannot accept a second answer. |
| `stop` | The last partial account remains inspectable. | The interview ends without drafting. |
| `ready` | The complete current `intent` and `basis` plus `deliverables` and how to assess them. | A [handoff](servitor.md#hand-off-a-result-to-another-workflow) starts the project’s Spec workflow under the same Run. |

Use `servitor workflow decision list --id INSTANCE --open` to recover a pending decision. Use `servitor executor trace INSTANCE` to read prior rounds, including superseded questions and answers. The destination receives the original brief, title, pinned base when present and only the final assessment. Its predecessor link leads back to the full transcript. Completing Telos authorizes no publication or implementation.

## Review a Spec

The writer receives the interview result, including expected deliverables and evidence of success. Each proposed draft opens a decision with the complete Markdown and its SHA-256 digest. The writer has no publication stage under its control.

- **Request a redraft** keeps the same Spec workflow and sends the writer the proposed text and your changes.
- **Return to Telos** starts a fresh interview with the exact preview, your feedback, the previous understanding and the original brief and base. The updated understanding goes to a new Spec instance.
- **Approve and publish** authorizes the reviewed bytes on this visit. A superseded decision or mismatched digest cannot approve another version. A concurrent change to the base prevents publication. Approval leaves the original Run grants in place.

Read `servitor telos event list` to find the workflow instance, approval decision and published revision. The publication operation is replayable. If the controller stops after the write, it observes the receipt on restart.

The [scripted integration test](../tests/telos-workflow.t) drives the composer, scheduler, executor profile, decisions and handoff in a temporary project. It checks data flow and recovery. Evaluating how well a model recognizes a genuine tradeoff requires separate observation.
