# ServitorCLI command reference

For the usual two-terminal setup, start with the [project canvas and controller](../README.md#telos-project-canvas). This guide covers the commands behind project workflows and the independent scheduler.

- [Controller](#servitor) · [Workflow definitions](#workflow) · [Telos records](#telos) · [Work queue](#project-work-queue)
- [Direct scheduling](#use-from-any-project) · [Delegation](#delegation-and-reuse) · [Jobs](#jobs-and-continuations) · [Monitoring](#monitor-runs) · [Stopping a branch](#stopping-a-branch)
- [Provider failures](#provider-failures) · [Copilot permissions](#copilot-permissions) · [Session handles](#provider-session-handles)

## Servitor

Use `servitor workspace init` followed by `servitor workspace telos` to [discuss an idea before creating a Project](servitor.md#talk-to-telos-before-creating-a-project). `servitor workspace show` displays the configured profile and grants.

Use `servitor project init Ledger --from receipts --preset codex` to [create a Project from a saved brief](servitor.md#create-a-project-from-a-saved-brief) with its own Codex subscription grant and a dedicated local specification repository. See `servitor project init --help` for custom and metered providers.

Use `servitor project open PATH --workspace NAME` to [open a portable Project](servitor.md#open-an-existing-project-in-a-workspace). Use `--list` to see registered Projects and `--id PROJECT_ID` to reopen one. `servitor project repositories --portable` exports the Project's logical repository names for [sharing between Workspaces](servitor.md#share-logical-repository-names).

Use `servitor workspace telos --name NAME --project PROJECT_ID` to [discuss the last opened revision](servitor.md#discuss-the-opened-revision-with-telos). Resume with `--id CONVERSATION_ID`. Add `--show` to inspect the pinned specification and history without dispatch.

If `--list` or `--show` returns `pending_decision`, run its [resume command](servitor.md#resume-a-recorded-turn-before-its-decision-opens) before saving or replying. The recorded turn stays on its original Run.

After reopening a newer revision, use `servitor workspace telos --name NAME --from SAVED_ID [--id NEW_ID]` to [revisit a saved Project brief](servitor.md#revisit-a-saved-brief). Supply a new ID for replayable scripts. Subsequent answers and saves use that ID alone.

Use `servitor workspace telos --id SAVED_ID [--name NAME] --diff` to [compare a saved discussion](servitor.md#compare-a-saved-discussion-with-the-specification) with the last opened revision. In the publishing checkout, use `servitor project submit --from SAVED_ID [--workspace NAME] --diff` to compare with the current publication. Replace `--diff` with `--preview` for structured JSON. Both inspection modes exit successfully when revisions differ.

Use `servitor project submit --from CONVERSATION [--workspace NAME] [--accept-revision N]` in the publishing Project to [submit a saved change](servitor.md#submit-a-saved-change-to-the-publishing-project). A revision mismatch returns `revision_changed` with the comparison and exits with code 3.

Run `servitor workflow check SELECTION` to inspect installed stages, [execution capabilities](servitor.md#check-delivery-capabilities) and named checks. Use `--file candidate.json` for static proposal validation.

Use `servitor init` to [initialize the project](servitor.md#initialize-and-start-a-project), `servitor start` to run the controller, and `servitor web` in a second terminal to open the localhost canvas. Inspect `servitor project deliveries` for the approved revision, verified outputs and remaining gaps.

`servitor step --policy PATH` takes one controller step.
`servitor run --policy PATH` keeps taking steps in the
foreground. The controller composes Workflow, the queue, Telos, and execution through
scheduled providers or local executables. See the [Servitor guide](servitor.md) for the policy,
executor protocol, inspection commands, and recovery behavior.
Use `servitor project deliverable [--spec REF] [--instance ID] [--repository NAME]` to [inspect a verified result](servitor.md#open-or-export-a-verified-deliverable). Add `--open DIR` for a detached Git checkout or `--export PATH` for tracked files or a stored artifact. For a suggested Workspace mapping, `servitor project open` accepts `--expect-commit NAME=OID` to check the branch before saving.

For a Git delivery with a [retained test report](servitor.md#retrieve-a-test-report), copy `test_run.ref` from the receipt and run `servitor executor get "$ref" > report.log` in the same Project. Use `servitor project deliveries` for the individual checks and their observations.

Preview a [blocked delivery resolution](servitor.md#resolve-a-selection-blocked-before-verification) with `servitor project resolve-delivery --instance ID --verification ACTION`. To record the decision for that selection, repeat the command with `--accept DIGEST --authority REF --rationale-file PATH`. Work acceptance remains separate.

Both `servitor init` and `servitor project init` accept [`--model MODEL`, `--effort EFFORT` and `--git-write` or `--no-git-write`](servitor.md#choose-the-initial-project-route). Git permission defaults to off and applies only to the bundled Codex adapter. New installations report `initial_route`. A completed `project init` replay reports the original choice and leaves later edits alone.

Both Project initialization commands accept `--setup-timeout-seconds N` and an optional `--setup-timeout-retries N` for [read-only Setup design](servitor.md#recover-a-stalled-read-only-stage). Inspect `setup_recovery` in the installation receipt and `servitor workflow check setup` for current settings.

Both commands also accept `--verification-timeout-seconds N` (1–999999999) and `--verification-timeout-retries N` (0–999999999, requires seconds) for [bounded delivery verification](servitor.md#configure-delivery-verification). Inspect `verification` in the initialization result and the effective `attempt_timeout_seconds` and optional `timeout_retries` in `servitor workflow check SELECTION`. Zero disables automatic timeout repeats, while omission retains the workflow's existing follow-up handling.

For a failed visit, copy `retry.command` from `servitor action list --state failed`. Use the same command after a lost acknowledgement.

Use the [workflow Retry and recovery guide](servitor.md#workflow-retry-and-recovery) to retry a failed node or choose the project’s recovery provider.
See the [Telos interview CLI](telos-interview.md) for non-interactive specification interviews and the [actualization walkthrough](actualization.md) for obligation-driven delivery.

## Explain blocked work

```sh
servitor trace --instance delivery-42
servitor trace --work "$work_ref"
```

Use the full `telos:work:UUID:REVISION` from the Work receipt. The instance form
selects one workflow. The Work form finds all workflows currently bound to that
revision, including bindings supplied by transitions. A Work revision can have
queue items or recorded evidence before any workflow refers to it.

Both forms return one JSON object. Start with `visits`. Each visit identifies
its instance, pinned definition revision, sequence, state and lifecycle.
A terminal visit reports its outcome. An active visit can include the current
controller action, scheduled launches, job receipt summary and retry descriptor.

| What you see | How to follow it |
| --- | --- |
| `next.actor = operator` | Read the interview question or review the recorded workflow decision and its choices. Check the full preview with `workflow decision list --id INSTANCE --open` before responding. An explicit request for prototype feedback can occur after Spec approval. |
| `next.kind = preparation` | Read the original reason, `action.retry_at` and `retry`. Servitor owns technical recovery. A retry descriptor identifies the action, visit and attempt that the controller will recheck. |
| `prerequisites` and `blockers` | Follow instance IDs into `upstream`. Direct prerequisites include unfinished work. Blockers identify the underlying visits that need attention, once per visit even if several paths lead to them. |
| `queue_ids` | Follow the IDs into `queue`. Each pending item lists unmet prerequisite IDs and states. Its `blockers` identify failed items even through intermediate waits. A failed item retains its recorded reason. Reusing the same Work ref can create several independent items. |
| `action.job` or `runs` | Check the local command state and resource, or follow a scheduled launch with `run show` and `run sessions`. The operator Run has its own `authorization_id`. |
| `work.origin` | For a workflow request, inspect the original kind and basis. Corrections and investigations cite the approval and quote the commitment. Explorations identify the interview visit and mode. |
| `executions` | Inspect the evidence IDs, kinds and references recorded for the exact Work revision. |
| `work.acceptance` | Match `evidence_ids` to those executions. Only an accepted revision has this decision time and any recorded authority. Use `telos work acceptance --id ID` for the rationale. |
| `controller` | Check pause and drain separately from the cause of an individual wait. |

The origin stays with the Work when its instructions change. Use `telos work show` for the current instructions. Manual Work has no workflow origin. Trace omits these two fields on Telos stores older than schema 10 and never migrates storage.

`next` describes an observed wait or available response. It grants no authority
and makes no promise that a retry will succeed. For the full transition history
use [`executor trace INSTANCE`](executor.md). The trace reads existing records
without initializing stores or advancing the controller. State can change across
stores while it reads. It rechecks visit sequences before printing. Any write
must still use its own preconditions.

JSON is the default and `--json` is accepted. Help exits 0. Bad arguments exit 2,
a missing subject in this project exits 44, and busy storage or a changed visit
exits 75. These failures leave stdout empty.

## Workflow

`servitor workflow` stores versioned state machines, instances, and
transition history in `workflow.sqlite3`. It shares Telos and the work
queue's project scope. Publish a definition from JSON and start an instance
on an exact revision. For example, from the ServitorCLI checkout:

```sh
servitor workflow definition publish --id delivery --expected 0 \
  --file docs/delivery-workflow.json
servitor workflow instance start --id delivery-42 --definition delivery --revision 1
servitor workflow transition list --id delivery-42
servitor workflow transition apply --id delivery-42 --expected 0 \
  --operation-id publish-spec --name publish_spec --ref "spec=$spec_ref"
```

The [delivery definition](delivery-workflow.json) includes a worker
failure branch, test and review loops, integration retries, and cancellation.
A definition names its initial state, states, terminal states, and allowed
transitions. Each transition can require named references. Callers decide
which transition to apply and what the referenced evidence establishes.
Publish a new revision to change the state machine for future instances.

Pass the sequence for the visit that produced a result. Each transition
advances the sequence, including self-loops. Replay with the same operation
ID and inputs to recover the original receipt. To pass review findings to
another executor, read the rejection transition's `refs.findings` and resolve
the pinned work reference through Telos.

Try the [workflow examples](workflow-examples/README.md) for a runnable review loop and a brief-to-release project.

### Recover queue submissions

Register a handoff for an active visit before submitting work. The response
contains a stable `submission_key` and the saved submission inputs.

```sh
servitor workflow handoff register --id delivery-42 --sequence "$sequence" \
  --name implement --ref "$work_ref" --provider worker-high
servitor queue submit --key "$submission_key" --ref "$work_ref" --provider worker-high
servitor workflow handoff attach --key "$submission_key" --queue-id "$queue_id"
```

Take `submission_key` from the handoff and `queue_id` from the queue receipt's
`id`. Match any registered tags and prerequisites when submitting. Queue keys
are optional and unique per project. Retrying with the same key and inputs
returns the same item, even after it has completed. Changed inputs conflict.

Use `workflow instance list --active` and `workflow handoff list --unlinked`
to find active instances and outstanding receipts. Use `queue first --key`
to look up a receipt, and `workflow handoff show --key` to check the visit
against the current sequence before starting queued work. Workflow and queue
commit independently, and callers handle stale items and work already in
progress. See `servitor workflow --help` for the full interface.

## Telos

Use `servitor project specification` to [inspect the Project root](telos-workflow.md#one-specification-per-project). For several independent legacy Specs, `servitor project specification --adopt SPEC_ID` designates one existing Spec. It cannot replace a binding. The starter handles projects with zero or one existing Spec automatically.

For a bound Project, the low-level `spec publish --title` form below can publish the initial draft once. Use `servitor telos spec publish --id "$spec_id" --expected "$revision" --body-file spec.md` for subsequent revisions. Direct publication by itself records no workflow approval. Amend a revision with recorded decisions or contracts through its configured workflow. Operator commitments require review. The [technical revision route](telos-workflow.md#revise-a-delegated-technical-choice) can preserve an existing approval when only a delegated choice changes.

Use `servitor telos spec contracts --id SPEC_ID [--revision N] [--entity ID]` to inspect [Systems and Features](telos-workflow.md#configurable-decomposition), their technical choices and dependencies in both directions. The default is the current Project revision. Older publications without contracts return an empty list. Use the optional `entity` field in `servitor project brief --file -` to [focus a brief](telos-workflow.md#focus-a-brief) on one of those IDs.

For [exploratory Work](telos-workflow.md#explore-a-provisional-draft), `servitor telos resolve --ref WORK_REF` returns the provisional text in `spec_body`, a null `spec_revision` and the immutable `draft_ref`. The `work_request.snapshot` includes the original brief and assumptions. Use `servitor telos graph --node DRAFT_REF` for the draft, even after publication.

For [Work derived from an approved commitment](telos-workflow.md#work-against-an-approved-commitment), `telos work list`, `telos work show` and `telos resolve` include the original `work_request`. Its `pins` distinguish direct contracts from dependencies. Inspect `servitor trace --work "$work_ref"` for execution visits and `servitor project deliveries` for pending requests and verification.

`servitor telos` stores published specs, derived work, executions,
evidence, and acceptance decisions in `telos.sqlite3` alongside the queue and
run databases. It shares the work queue's project scope. The author supplies
Markdown files, and a single Markdown field per command can use `-` for stdin.

```sh
servitor telos spec publish --title 'Timer' --body-file spec.md
servitor telos work create --spec-id "$spec_id" --spec-revision 1 \
  --instructions-file task.md --criteria-file criteria.md
servitor queue submit --ref "$work_ref" --provider worker-high
servitor telos resolve --ref "$work_ref"
```

Take `spec_id` from the publication's `id` and `work_ref` from the work
revision's `ref`. The reference resolves to the same instructions, criteria,
and spec revision after later edits or supersession. Each command returns one
JSON object per record. See `servitor telos --help` for the
available reads and writes.

### Compare two published revisions

```sh
servitor telos spec diff --from REV [--to REV] [--json]
```

Run in the publishing Project. Both revisions must exist locally and satisfy `1 <= from <= to`. The default target is the current publication. Equal revisions and differences both exit successfully. An invalid range, missing publication or conflicting Project binding fails before emitting a comparison.

The default text view uses Linux `diff` for narrative changes. JSON includes `project_id`, `spec_id`, `title`, `from_revision`, `from_digest`, `to_revision`, `to_digest` and the [shared changes object](servitor.md#compare-a-saved-discussion-with-the-specification). The digests identify the portable snapshots. No Workspace, model invocation or new Run is required.

### Find Git snapshots

```sh
servitor telos spec history --repository PATH [--ref REF] [--json]
```

[Choose a repository and ref](#compare-git-snapshots) as for `spec diff`. The default ref is `HEAD`. Servitor resolves it once and walks its first-parent history from oldest to newest. JSON contains `project_id`, `spec_id`, `tip_commit`, `approval` (always `unverified`) and `history`. Each entry gives the observed `revision`, portable `digest` and full `commit` that first introduced that snapshot on this branch. Identical snapshots are collapsed, including layout moves. A merge can introduce a revision. Side branches can be inspected separately with `--ref`.

Commits before the first snapshot are skipped. A shallow repository, missing snapshot after adoption, malformed document, change of identity, inconsistent contract history, revision rollback or conflicting copy fails the whole command with empty standard output. Revision gaps are allowed. The command neither fetches missing objects nor infers approvals or missing publications. See the [operator example](servitor.md#find-specification-revisions-in-git).

### Compare Git snapshots

```sh
servitor telos spec diff --repository PATH --from REF [--to REF] [--json]
```

`PATH` selects a local checkout root, linked worktree root or bare repository. Both refs must resolve to commits in that repository. Use an unambiguous commit ID, branch or tag, optionally followed by numeric ancestry selectors such as `~3` or `^2`. The default target is the selected repository’s `HEAD`. Servitor resolves a shared base once. It rejects ranges, reflog selectors and file paths.

Each commit must contain one portable specification at the root or under `specification/`. The layout can change between commits. The reader uses local Git objects, ignores replacement refs and never follows an implementation link. It checks both digests, requires matching Project and Spec IDs, and rejects an older target revision or different contents at the same revision. Equal snapshots are valid.

The [publication comparison](#compare-two-published-revisions) fields and exit behavior apply. JSON also includes the full `from_commit` and `to_commit` IDs and `"approval":"unverified"`. Text includes both IDs and the same approval warning. [Examples](servitor.md#compare-specification-snapshots-in-git) show how to select endpoints without a Workspace or a local publication ledger.

### Export and read one specification revision

Run these commands from a Project with a published, bound specification. Check the binding with `servitor project specification` first. Choose one of the [two layouts](project-specification.md#where-the-specification-lives). Both commands take the exact directory that will contain `project.md`.

```sh
# Embedded in the implementation repository
servitor telos spec export --root specification/

# Dedicated sibling directory, pinned to an earlier revision
servitor telos spec export --root ../Ledger.Specification --revision 2
```

Omit `--revision` to pin the current publication at the start of export. The destination can be a new directory under an existing parent, an empty directory or a checkout containing only `.git`. Export never stages, commits or pushes files. Use a fresh directory for each export, including after an interruption. A successful export reads its files back and returns `project_id`, `spec_id`, `revision` and `digest` as JSON.

Read a copy from any directory, even on a machine with no Servitor state. For a dedicated repository, use `--root .` from its root. To compare with the original export, keep its receipt separately and pass its full `sha256:…` digest.

```sh
servitor telos spec read --root specification/
servitor telos spec read --root specification/ --expect-digest "$digest"
```

The exporter separates the narrative from the exact review sections generated by Telos. If the stored text and structured records disagree, export stops. New publications preserve the submitted Markdown line endings. Earlier publications retain the bytes already in SQLite.

The version 1 layout stores the Project narrative in `project.md` and each active contract's operator text in `systems/<id>.md` or `features/<id>.md`. The `specification.json` manifest records the title, IDs, revisions, dependencies, retired IDs, authority and technical choices where present. Keep the generated `.gitattributes` file with them so Git preserves line endings. Commit the whole directory together.

The reader reconstructs the published `body`, including the generated review sections, and returns it alongside the metadata and digest. It checks the graph, file set in the contract directories and digest. The digest covers the logical publication and its identity, independent of the checkout path. A digest supplied by the same checkout only checks internal consistency. Compare it with a separately retained receipt to identify a specific export.

SQLite retains the Project's approval and delivery records. Reading a snapshot creates no Project binding, approval, Work or spending authority. It does not import history or apply local edits.

### Publish specifications to Git

Git publication is optional. Configure it once in the publishing Project. Servitor records the local repository and branch in its state directory. A checkout or link alone cannot authorize a destination.

For a new Project, run this from `Ledger/` after `servitor init` and before the first approval.

```sh
git init --bare -b main ../Ledger.Specification.git
servitor telos spec track --repository ../Ledger.Specification.git --branch main
servitor telos spec tracking
```

Tracking reserves the Project's draft identity if needed. The first publication creates the first commit in the empty repository. To read the published files from an editor, clone the branch after publication.

```sh
git clone ../Ledger.Specification.git ../Ledger.Specification
servitor project specification --link ../Ledger.Specification
```

Refresh that reading copy with `git -C ../Ledger.Specification pull --ff-only` when you want a later revision. Servitor leaves working copies and their staging areas alone.

For an embedded specification, choose a separate local branch in the implementation repository. This example starts from an existing commit.

```sh
git branch specifications
servitor telos spec track --repository . --branch specifications --embedded
```

Use one destination. The branch must be a direct local branch outside every checked-out worktree. Servitor can create it when the repository has no branches. It never pushes. The dedicated layout owns the exported files at the root and the embedded layout owns them under `specification/`. Unrelated implementation commits can advance the branch between publications.

For an already published Project, [migrate the full history](#migrate-existing-specification-history) or start with a single snapshot. For the latter, [export the current revision](#export-and-read-one-specification-revision) and commit the exact export to the destination branch. Tracking checks every managed file, including `.gitattributes`, and starts from there. It leaves earlier history in SQLite. An external edit to a managed file must be reconciled before publication can continue.

#### Recover an interrupted publication

Starter workflows supply an operation ID. Direct `telos spec publish` calls on a tracked Project require `--operation-id` too. Keep that ID stable across retries.

```sh
servitor telos spec tracking
servitor telos spec recover --operation-id "$operation"
servitor telos spec receipt --operation-id "$operation"
```

If `tracking` reports `pending`, use its `operation_id`. Recovery revalidates the saved proposal and workflow reservation where applicable. It can rebuild the prepared commit even if the temporary draft file was removed. When the commit has already landed, recovery finishes SQLite without moving the branch again. The controller does this automatically when it observes a matching pending Telos effect. A completed receipt includes the Git branch, base, commit and specification digest.

A branch that moved away from the pinned base without the prepared commit causes a conflict. Preserve the competing work and inspect both histories before reconciling. The pending operation blocks other publications and destination changes. After resolution, retry the same operation. Use `servitor telos spec untrack` to stop future Git writes once no operation is pending. Existing commits and receipts remain available.

### Migrate existing specification history

Run this once from the publishing Project to put **all published revisions** on a local branch. If the Project has several historical Specs, [adopt the intended root](telos-workflow.md#one-specification-per-project) first. Migration follows only the bound Spec. A draft with no publications can start with [`spec track`](#publish-specifications-to-git).

```sh
git init --bare -b main ../Ledger.Specification.git
servitor telos spec migrate --operation-id ledger-history \
  --repository ../Ledger.Specification.git --branch main
servitor telos spec tracking
```

For the embedded layout, create a branch from an implementation commit and pass `--repository . --branch specifications --embedded`. The branch must be outside all checked-out worktrees, with the managed paths empty. Unrelated files stay in place. If the Project already tracks a branch, finish any pending publication and use `spec untrack` before migrating to a fresh destination.

Servitor builds one commit per revision in order, preserving publication times. Each commit names its original `telos:spec:<id>:<revision>` reference. Servitor reads back the committed files through the portable reader and compares every digest with its Telos revision. It records the verified chain locally, then moves the branch once, conditional on its original tip. Only then does one SQLite transaction activate the destination and complete the migration. New publications extend that branch and require operation IDs.

The receipt's `history` lists the original `ref`, `digest` and Git `commit` for every revision. Existing approval receipts, admissions, Work, evidence, drafts and workflow visits keep their original identities. Migration emits no publication events. Keep the Servitor state directory for decisions, receipts and runtime state. A clone alone can reconstruct specification content.

#### Recover or roll back a migration

Run `servitor telos spec tracking`. A `migrating` result includes the operation ID and proposed tip. During this interval the Project blocks new publications and destination changes. Existing receipts remain readable. Choose one of the following actions.

- **Resume** with `servitor telos spec migrate --operation-id ledger-history`. Servitor rebuilds and checks the same chain, including after Git prunes unreachable commits. If the proposed tip already landed, it finishes activation without another commit. Repeating a completed operation returns its original receipt.
- **Roll back** with `servitor telos spec migrate --operation-id ledger-history --rollback`. This releases the Project for local publication and records `rolled_back`. Any branch already written remains intact. A retry of that ID returns the rollback receipt. Use a fresh ID for a new migration.

If the branch moved independently, inspect the competing history. Rollback preserves it. If interruption occurred before Servitor recorded a plan, rerun the original command with the destination. After successful activation, use `servitor telos spec untrack` to stop future Git writes. A retained branch can be tracked again while its managed files match the current publication.

### Pin repository commits

```sh
servitor project repositories --spec "$spec" --repository service --repository client
```

Use a published `telos:spec:ID:REVISION` in the Project tracking its Git history. Select names from [the local repository configuration](telos-workflow.md#verify-work-across-repositories) or omit `--repository` to include all members. The command reads local branch tips without fetching or including working tree edits.

The returned `snapshot` contains the Specification reference, digest and publication commit alongside the named implementation commits. Its `candidate` identifies that exact set regardless of argument order or checkout location. Submit this value as the incoming `candidate` for a `git_repositories` delivery check. Use `servitor project deliveries --spec "$spec"` to compare the receipt with current inputs. The workflow's `repository_review` lists changed tips, unavailable names and applicability by observation index. A stale initial delivery can also include [`covered_by`](servitor.md#when-an-accepted-correction-covers-an-earlier-delivery), which points to the accepted correction supplying current evidence.

### Inspect an edited specification

Run `servitor telos spec inspect` in the checkout, or pass `--root PATH` to compare a copy with the current Project's local records. The command reads the working tree, including uncommitted changes. It returns the reconstructed `snapshot`, its computed digest, the manifest's `declared_digest` and an `index` of contracts, resolved technical choices and dependencies in both directions. A fresh clone can rebuild this index without a database.

Check `review.status` before relying on the result.

| Status | Meaning |
| --- | --- |
| `approved` | The content matches a local publication, its resolved decision and the structured inputs pinned for review. |
| `delegated` | Each revision since approval changed one explicitly delegated technical choice within its owning System. |
| `modified` | The content disagrees with the manifest digest or the local publication at that revision. |
| `unverified` | The current checkout lacks a matching publication or a verifiable approval history. |

For `approved` and `delegated`, `review` includes the original decision ID in `approval`, plus `reviewed_revision` and `reviewed_digest`. The latter identifies the whole publication at review time. An unrelated implementation commit leaves these values unchanged.

Inspection allows a stale digest so you can read an edit before review. Invalid structure, broken dependencies and conflicting links still fail. Use `spec read` for strict digest verification. A Git merge or a recomputed manifest digest cannot carry an approval to changed content. Inspection never publishes, authorizes a Run or writes a local index.

### Find or link a specification

Run `servitor project specification` from anywhere in a Git checkout, or from the root of a plain directory. Servitor recognizes a dedicated snapshot at the checkout root and an embedded snapshot in `specification/`. It never chooses a sibling by repository name.

To share a dedicated repository across several implementations, run the following from each implementation checkout. The example uses two sibling directories, `Ledger` and `Ledger.Specification`.

```sh
# From Ledger/
servitor project specification --link ../Ledger.Specification
servitor project specification
servitor telos spec read
```

`--link` takes the directory containing the exported `project.md` and `specification.json`. It writes `.servitor/specification.json` in the implementation checkout. Commit that file to share the link. It records the Project ID, specification ID and a path relative to the checkout root. The link follows revisions of the same specification. To verify a specific revision, pass the saved export digest to `servitor telos spec read --expect-digest "$digest"`.

Move the checkouts together or rename the implementation and the link continues to work as long as the relative path still resolves. If the specification moves separately, repeat `--link` with its new path. Both IDs must match the existing reference. If the target is missing, its IDs differ, or the checkout declares multiple roots, Servitor reports the conflict. It never picks the newest copy.

| Command | What it reads |
| --- | --- |
| `servitor project specification` | Project identity and local binding. When a snapshot exists, `snapshot` reports its root, layout, revision and digest. |
| `servitor telos spec read` | The checkout's portable text and structured records, without consulting SQLite. Use `--root PATH` to inspect a particular snapshot explicitly. |
| `servitor telos spec show --id SPEC_ID` | A publication in the local Telos database. |

A fresh clone with a snapshot reports `portable`. It can read the specification but cannot publish or start a new specification brief under that identity. Use the publishing checkout for those operations. Linking never imports approvals, Work, Runs or credentials. A bound publisher checks the snapshot against the same revision in its own history. Its `current_revision` can be newer than `snapshot.revision`. New briefs there use the local publication head unless an earlier revision is explicitly attached.

### Pin contracts on manual Work

When a published Spec has Systems and Features, use repeatable `--entity ID` options on `telos work create` or `telos work revise`. Each Work revision has its own scope. Repeating the same creation with a different set of entities is a conflict. When revising, restate the relevant IDs even if they are unchanged. Omitting them leaves the new revision at Project scope. The original `work_request`, when present, stays available as history.

```sh
servitor telos work create --spec-id "$spec_id" --spec-revision 1 \
  --instructions-file task.md --criteria-file criteria.md --entity report --entity export
servitor trace --work "$work_ref"
servitor telos evidence list --work-id "$work_id"
```

The `contract_scope` field includes direct entities and transitive pins. `telos resolve` also returns the exact `spec_contracts` and `spec_authority` when available. Run `servitor project reconcile [--revision N]` to [compare earlier results with a published revision](telos-workflow.md#reconcile-a-changed-specification).

A dispatcher can record each attempt with `telos execution create --id
"$execution_id" --ref "$work_ref"`. Reuse the execution ID when replaying the
creation, and choose a fresh ID for a redispatch. Use `execution update` to
attach queue and run IDs and report observations. Fields can be filled in as
they become known. Existing observations and terminal status stay fixed.

Record artifacts with `telos evidence add` and cite their returned IDs with
`telos work accept`. Acceptance applies to the current work revision and
cites evidence from that revision. Passing `--expected` to a revision or
decision write ensures it applies to the revision the caller read.

### Accept verified Work

For a workflow-derived request with verified delivery, a delegated policy can cite the final checks directly. This is an explicit acceptance decision. The starter leaves Work open until a policy or operator acts.

```sh
servitor telos work accept --id "$work_id" --expected 1 \
  --verified-delivery --authority "$policy_ref" --rationale-file acceptance.md
servitor telos work acceptance --id "$work_id"
```

Every selected workflow for this exact request must have finished successfully with an available verified output. Unrelated deliveries cannot supply evidence. The command records the verifier actions, candidates, rationale, authority and acceptance together. A revised or superseded request cannot use an earlier result. Accepting an older publication makes no claim about the current Spec. For manual Work or other evidence, use `--evidence ID` instead. The host enforces authorization. The authority reference records the caller's attribution.

### Queue completion

A queue item that supplies an artifact for review completes when the artifact
is ready. Downstream work that needs acceptance can depend on a separate step
that completes after the decision. Execution records never hold a queue
claim. Queue and Telos writes commit independently, so callers can attach
known IDs after an interrupted handoff. Abandoned claims are recovered through
the queue's override, and a failed prerequisite leaves its dependents blocked
until the caller reissues them with replacement dependencies. Telos returns
exit status 75 on database contention after a bounded wait.

## Project work queue

Use `servitor queue` to coordinate work by opaque reference. Within a Git clone, the main checkout and its linked worktrees share one queue. Other clones have their own queues. Outside Git the current directory identifies the queue. Queue state is stored in `queue.sqlite3` alongside the runs database.

```sh
servitor queue submit --ref 'tasks/42' --provider worker-high --tag backend
servitor queue submit --ref 'reviews/42' --provider reviewer --after "$item_id"
servitor queue list --state pending
servitor queue first --ready --tag backend
servitor queue claim --provider worker-high --allow-tag backend
servitor queue complete --id "$item_id" --token "$token" --result 'commits/abc123'
```

Each operation prints one JSON object per returned item. Take `item_id` from the first submission’s `id` and `token` from the successful claim. Repeat `--after` for multiple prerequisites. Look up their results with `queue first --id "$prerequisite_id"`. Reusing a work reference creates another queue item.

List and first are read-only and use submission order. A claim takes the first matching pending item whose prerequisites have all completed. Providers are preferences and tags are arbitrary strings. The `worker-high` and `reviewer` names in these examples become executable provider aliases after the [example delivery team setup](example-team/README.md#provider-setup). Callers choose the filters. Repeated `--tag` requires every supplied tag on the item. Repeated `--allow-tag` requires every item tag to be in the supplied set. An empty match succeeds with empty stdout.

Release a claim with `queue release --id "$item_id" --token "$token"` to restore its original place in line. Use `queue fail --id "$item_id" --token "$token" --reason TEXT` for terminal failure. A failed prerequisite leaves its dependents blocked. Claims persist until explicitly resolved. For recovery, substitute `--override` for `--token "$token"` on release, complete or fail. This acts on the claim current at that instant and immediately invalidates its token.

If you supply a token with `queue claim --id ID --token TOKEN`, repeat it only to recover the current claim. Use a fresh token for each new claim or reassignment. Releasing or transferring ownership retires the old token for that item, including after an operator override. An exact replay of `queue reassign --id ID --token OLD --new-token NEW` succeeds while that transfer is current. See the [claim and recovery tests](reviews/state-machines-2026-12-13.md) for upgrade behavior.

### Recover a lost queue settlement reply

For `complete`, `fail` and `release`, choose a fresh `--operation-id` and
save it with the original arguments before sending the command. If the
reply is lost, repeat the same request from the same project. For example,
after a claim, use a UUID saved by the caller as `settlement_id`.

```sh
servitor queue complete --id "$item_id" --token "$token" \
  --result 'commits/abc123' --operation-id "$settlement_id"
```

| Exit | Result |
| --- | --- |
| 0 | The settlement committed or the same request already committed. Both return the same JSON line. |
| 49 | No current claim matched and this operation ID had no receipt. Check the current owner. |
| 73 | The operation ID already identifies different arguments. Check the saved request before retrying. |
| 75 | The database was busy. Retry with the same arguments. |

A successful receipt includes `operation_id`, `action` and the item as it
stood immediately after the change. It omits the claim token. An old release
can return `pending` after another caller has claimed or completed the item.
Use `servitor queue first --id "$item_id"` for its current state.

All three verbs share the project's operation IDs. Match the original item,
verb, token or override, and result or reason exactly. Linked worktrees
share receipts. Separate clones have their own. An override applies to the
current owner on first successful use. Replaying a committed override cannot
release a later claim. Prefer a token when the intended owner matters.

Omitting `--operation-id` keeps the original behavior. A later keyed call
cannot recover a settlement originally issued without an ID. The controller
records `queue_operation_id` for newly submitted dispatches.

## Use from any project

With the [`reviewer` provider](../README.md#add-a-project-provider) installed, run these commands in your project directory. The scheduler uses `at` independently of the project controller.

```sh
servitor schedule --provider reviewer --generation 1 --countdown 0 \
  --prompt "Summarize this directory"
servitor monitor --watch
```

The receipt includes a run ID and a command to follow that run. By default it starts in about a minute. Watch live to read successful provider output. The monitor retains run metadata after completion.

### Scheduling options

| Option | Effect |
| --- | --- |
| `--at "09:30 tomorrow"` | Choose a start time using Linux `at` syntax. The default is `"now + 1 minute"`. |
| `--generation 1` | Start at generation 1. When omitted on a root submission, `--json` defaults to generation 0 and interactive mode prompts. |
| `--countdown 0` | Run once without delegation. Use `2` for up to two generations of descendants. Omitting the root countdown allows unlimited depth. |
| `--role PATH` | Compose instructions in argument order. Roles alone can define the task. |
| `--file PATH` | Attach a text file. Repeat for more files. |
| `--name "Review migrations"` | Set a monitor label and start a new numbering sequence at `#1`. |

Servitor resolves role and file paths from the submitting directory and reads their contents **when the run starts**. A missing or unreadable file fails the turn before the job or provider starts.

### Delegation and reuse

An executor can schedule children with a new prompt or pass on its task with `--reuse`. For example, inside a run with delegation remaining:

```sh
servitor schedule --provider copilot --prompt "Review the changes"
servitor schedule --reuse --prompt "Check the rollback next"
```

Children inherit the next generation. A finite countdown decreases by one by default. An explicit child countdown must be nonnegative and strictly smaller than the parent's finite countdown. An unbounded parent can choose any nonnegative limit or leave its children unbounded. These rules also apply to `--reuse` and `--continue`. The limit controls depth, so siblings can still run independently.

With `--reuse`, the child inherits the provider, ordered roles, attached files, literal task input, and immutable job results. A new prompt follows the retained input and handoff. Each child gets a fresh footer.

- Use `--provider NAME` to switch adapters.
- Supply the complete replacement role list with repeated `--role` options. Replace attachments independently with repeated `--file` options. Omitted lists carry over unchanged.
- Legacy runs with snapshots or untyped references reject list replacement. Start a fresh task to use typed references.

### Run names

With `--role roles/common.md --role roles/reviewer.md`, the last role is primary and supplies the default label `reviewer #1`. The timeline preserves the supplied primary role path. Replacing roles starts a new naming sequence unless you specify a name.

An unnamed child or job continuation inherits its parent's label and increments the counter. Fallbacks keep the same counter. Siblings can share a label and number, so use the run ID to distinguish them.

## Jobs and continuations

A running executor can submit a command and choose which provider handles its result.

```sh
servitor job --resource build-test --command dotnet --arg build --arg -c --arg Release | servitor schedule --at "now + 5 minutes" --provider copilot --continue
```

The command runs in the submitting directory at the requested time. When it exits, the selected provider starts immediately, including on failure. Its prompt contains the caller’s original task and attached files, then the command, combined stdout and stderr, exit status, and a fresh ServitorCLI footer. Further jobs carry earlier results forward.

`servitor job` writes the command and its arguments as a NUL-delimited stream. `servitor schedule` queues them for later execution. Shell quoting preserves argument boundaries, including spaces and empty arguments. Each submission retains its own ordered input manifest (literal prompts, live file references and immutable execution evidence) so the caller can exit or schedule other jobs. Each continuation accepts one job. To review several checks together, run them in one script and submit that script as the job. A continuation counts as one child. A leaf cannot submit a job.

## Monitor runs

Run `servitor monitor` in the same Git worktree (or the same submission directory outside Git). It groups queued and running invocations and unresolved outcomes under their root. Completed intermediate generations stay collapsed. Siblings have separate run IDs. Children inherit the root's project even if they change directories.

- `servitor monitor --watch` refreshes every two seconds. From the main checkout it includes all registered worktrees of that repository. From a linked worktree it shows only chains rooted there. Add `--all` to include history.
- `servitor monitor --all` includes completed roots.
- `servitor monitor --run-id ID` shows an invocation's timeline, its parent and root, the last 8 KiB of available live output, and any recovery path. Full UUIDs resolve from any directory using the same runs database. In the main checkout, prefixes search all registered worktrees and must be unique. Combine with `--watch` to follow it.

New submissions write local metadata to `${XDG_STATE_HOME:-$HOME/.local/state}/servitor/runs.sqlite3`. The monitor reads it on demand. A missing runner or queued job is shown with an unknown outcome. Runs submitted before this feature have no record. SQLite retains metadata after completion. Successful provider output is only available live.

In an interactive `monitor --watch`, use Up/Down to select a run, Left/Right to collapse or expand its branch, and Enter to inspect its timeline and live output. Up/Down scroll the inspector. Escape returns to the selected run and `q` quits. The `job_exit` event records the command status separately from provider completion.

Jobs that write large logs to their own files can opt in to live display. The job receives `SERVITOR_JOB_LIVE_LOG`, a private registration path. Atomically publish two NUL-terminated fields there: the log's `stat -c '%d:%i'` identity and its absolute path. The monitor reads the final 8 KiB directly from that same regular file while the job runs. Invalid or unavailable registrations fall back to normal job output. This does not change the durable result or the continuation input; the runner removes the registration before starting the provider.

### Subscribe to an existing job

A successful `job | schedule --continue` submission prints a separate **Job ID** on stderr. With `schedule --json --continue`, stdout contains both `run_id` and `job_id`. The producer's run timeline also includes a `job_id` event. Share the full job UUID with any executor using the same account and state directory.

```sh
servitor schedule --after-job "$job_id" --provider codex \
  --prompt "Review the build result"
```

Use `--reuse --after-job "$job_id"` to carry the subscriber's own task forward. From an executor, each submission creates one child with the caller’s generation and countdown rules. For a root submission from an ordinary shell, pass `--generation 0` to skip the prompt. The scheduler records the dependency at creation. Its runner starts at `now` by default (or the requested `--at` time) and waits locally without invoking a provider or acquiring a build slot. Once the result exists it loads the current role and attachment files and starts the provider. Late subscribers read the same result immediately at runner startup. A nonzero command exit is delivered as evidence; stopping the producer before publication fails the waiting run. Stopping a subscriber follows its own run tree.

Job results, including combined output and exit status, are retained under the ServitorCLI state directory in `job-results/`. Each waiting runner checks once per second. Jobs submitted before this feature have no shareable ID.

## Provider failures

Every adapter supports `SERVITOR_<NAME>_FALLBACK`. Uppercase the adapter name and replace each hyphen with two underscores (`my-agent` becomes `MY__AGENT`). For example, `export SERVITOR_CODEX_FALLBACK=copilot` sends failed Codex turns to Copilot. Set `SERVITOR_COPILOT_FALLBACK=codex` for the reverse direction.

Adapters can signal temporary failure with exit status `75`. For other ordinary failures the runner also recognizes common network diagnostics on the final output line, including connection resets, connection timeouts, temporary DNS failures, and interrupted streams. It retries the same provider after 5 seconds and then 10 seconds. Other failures go directly to fallback or recovery. Each retry receives previous failure output and a reminder to check existing work before repeating actions. Retries and fallback in the same scheduled turn use the same materialized file contents; subsequent turns reload the files.

The fallback gets the same retry allowance and runs in the same generation with the task, attachments, prior job results, failed provider’s combined output, and exit status. The job itself runs only once. The previous provider may already have changed files or queued children.

If no fallback is configured or the fallback also fails, the runner prints a recovery file path and exits with the last provider’s status. Files are stored under `${XDG_STATE_HOME:-$HOME/.local/state}/servitor/failures/` and include the full handoff prompt. Successful runs print the provider’s combined output on completion.

## Bundled examples

The repository includes [Codex](../providers/codex) and [GitHub Copilot](../providers/copilot) adapters you can use directly or study when writing your own. See [Copilot permissions and SDK setup](#copilot-permissions) for the Copilot example. The following Codex examples illustrate how several provider names can select different settings for the same tool.

| Provider | Model | Reasoning effort |
| --- | --- | --- |
| `codex` | Native default | Native default |
| `codex-astra-high` | `gpt-6.2-astra` | high |
| `codex-sol-medium` | `gpt-6.2-sol` | medium |
| `codex-sol-low` | `gpt-6.2-sol` | low |

Select an adapter with `--provider`, for example `--provider codex-sol-medium`. The adapters above inherit the native Codex sandbox and approval configuration. All GPT-6.2 adapters require Codex CLI 0.166.0 or later and access to the selected model.

## Copilot permissions

Install the pinned Copilot SDK into the ServitorCLI checkout once to use the bundled adapter for workflow stages with a result contract.

```sh
npm ci --prefix "$HOME/ServitorCLI/lib/copilot-sdk"
```

The SDK uses your installed, authenticated Copilot CLI. The SDK requires Node 20.19+ on Node 20, or Node 22.12+. To choose the model and reasoning for a contracted Copilot run, export `COPILOT_MODEL` and `SERVITOR_COPILOT_REASONING_EFFORT` before scheduling. Plain-text runs and `schedule --result-json` without a contract use the CLI directly.

Scheduled Copilot sessions run unattended. To approve all tools for jobs submitted from your current shell, export the setting before you schedule them:

```sh
export COPILOT_ALLOW_ALL=1
servitor schedule --provider copilot --prompt "Review the changes" --generation 1 --countdown 0
```

For a single job, prefix the `servitor schedule` command with `COPILOT_ALLOW_ALL=1`. The queued job inherits the setting, and descendants can inherit it too. The value `1` auto-approves tools. The literal value `true` also trusts the working directory and loads its configured extensions and hooks.

To grant Copilot access to an additional directory, set
`SERVITOR_COPILOT_ADD_DIR` to its absolute path before scheduling.
The adapter passes it as `--add-dir` to the CLI or as an additional session directory to the SDK. The setting is inherited by descendants.

For narrower permissions, open Copilot interactively in the target project and choose **don't ask again in this repo** when approving a tool. Copilot saves location-specific approvals in `~/.copilot/permissions-config.json` by default. To allow a command for one Copilot invocation, use `--allow-tool` with its shell command pattern.

[Copilot CLI permission guide](https://docs.github.com/en/copilot/how-tos/copilot-cli/use-copilot-cli/allowing-tools) · [CLI environment variables](https://docs.github.com/en/copilot/reference/copilot-cli-reference/cli-command-reference)

## Stopping a branch

Use `servitor drain` to pause a project controller, reconcile its in-flight results, and stop it. [Controller drain guide](servitor.md#drain-and-stop-the-controller)

Run `servitor stop --run-id ID` with the ID from the receipt or a unique prefix from the monitor. Use the root ID for the entire chain. The command records the stop in SQLite before cleaning up. Future submissions and queued starts in that branch are refused, including retries and fallback. Finished work and files are retained.

On Linux, stop uses Perl and pidfds to terminate a recorded runner and its attached process tree. Before provider entry the scheduler records the process identity of the adapter or its deadline supervisor. If the runner dies, stop can terminate that surviving process tree independently. Confirmed interruption without a usage report leaves usage missing and the provider exit status unknown. Independently detached processes and remote work may need separate cleanup. The monitor shows `stopping` while cleanup is pending. If submission is still in progress, its queue receipt triggers cleanup when it arrives. If the submitter has exited, stop checks the queue for the run ID. It removes recorded runner temporary files after process cleanup succeeds. If cleanup is interrupted or fails, repeat `stop` with the same ID. A queue entry whose ownership cannot be verified is fenced from starting work. The stop fence also applies to previously queued scripts that use this checkout's recorder.


## Shared build/test resource queue

Builds and tests can be submitted as jobs with an explicit resource class:

```sh
servitor job --resource build-test --command make --arg test |
  servitor schedule --provider codex-sol-medium --continue
```

`build-test` is a single shared slot per operating system user. It is coordinated by an OS file lock under `${XDG_STATE_HOME:-$HOME/.local/state}/servitor/resources/`, outside the repository, so all projects and Git worktrees run by that user share the same slot. A job waits for the slot, runs while holding it, then releases it before its continuation provider starts. Queue wait and command execution time are reported separately in the job result. Process exit or termination releases the lock automatically.

Use this class for builds and test suites that should run one at a time. Ordinary jobs without a resource class remain parallel. The current lock serializes access without guaranteeing strict FIFO ordering.

## Find scheduled launches

From a fresh shell in the project, find outstanding launches and follow a parent ID.

```sh
servitor run list
servitor run list --parent "$parent_id" --all
servitor run show "$run_id"
servitor run sessions "$run_id"
```

`run list` emits one JSON object per launch in submission order. It excludes
`finished`, `failed`, `rejected` and `stopped`. Add `--all` if a launch may have
finished while you were away. `--parent` takes a full launch UUID and selects
only direct children. The parent can already have finished. You can also pass
`--json` explicitly. An empty list, including an unknown parent, exits 0 with
empty stdout.

Each row contains `run_id`, `root_id`, nullable `parent_id`, `generation`,
`state` and `updated_at` (Unix seconds). A launch that produced a command has
a `job_id`. If the recorded runner has disappeared, `runner_lost: true` flags
the observation. Check the latest command evidence with `run show`. A missing
runner alone gives no command exit code. Use `run sessions` to check each
provider attempt separately.

The current project sets the scope, including when you supply a parent.
Linked Git worktrees share a project. A separate clone has its own scope.
Outside Git the submission directory identifies the project. Servitor records
the control project on the root at submission, so children can change directories
and a temporary worktree can disappear without breaking discovery. Older roots
only carry their original checkout path. They rely on that path still being
registered to the project. Listing leaves the database unchanged.

For `run list`, `show`, `sessions` and `progress`, help exits 0, invalid arguments
exit 2 and a busy runs database exits 75 after the SQLite timeout. A lookup
by ID with no matching record exits 44. A known launch with no attempts
returns an empty session list. Diagnostics go to stderr.

## Scheduled dispatch receipts

For machine-driven dispatch, `schedule --launch-key UUID --json --result-json`
returns a JSON receipt containing `run_id`. For `--continue`, the receipt also
includes `job_id`. Both IDs are stored before submission to `at`. Replaying an
identical keyed request returns the same IDs, even if the caller lost the first
reply. Only one runner can enter for that launch key. Conflicting inputs exit
with status 2. In JSON mode, stderr carries the error code `launch_key_conflict`
and stdout is empty.

Use `servitor run show "$launch_key"` to recover the launch without submitting
anything. The key is the run ID. A launch that produced a job includes a
`job` object with its `id`, `resource`, `state` and `exit_status`.

| Job state | Meaning |
| --- | --- |
| `pending` | No recorded exit yet. The job may still be queued or executing. |
| `finished` | The command phase recorded an exit status, including a nonzero exit. If the result file exists, `job.evidence` gives its path. |
| `unavailable` | The launch ended or the recorded job runner disappeared without a recorded exit. |

A missing exit is null. A successful provider can follow a failed command.
The top-level state, result and producing attempt describe the launch separately.

Structured adapters write `{"outcome":"ok","refs":{}}` to
`SERVITOR_RESULT_FILE` or emit the object on stdout. The Codex
adapter captures its final message. `--guard PATH` optionally runs an executable
with the run ID immediately before each provider attempt.

## Provider session handles

`schedule` prints the ServitorCLI run ID when the run is queued. A scheduled Codex
adapter uses `codex exec --json` and records the `thread_id` as soon as Codex
emits `thread.started`. The handle is available while the provider runs and
remains in the run history afterward.

```sh
servitor run sessions "$run_id"
servitor monitor "$run_id"
```

The first command takes the full ServitorCLI run ID and emits one JSON object per
provider attempt in launch order. Each attempt has its own ID, timestamps,
exit status, and a nullable `session_handle`. Retries and fallbacks keep
their own records. A run created before attempt tracking can return no rows.
The monitor shows recorded session handles in the run timeline.

To continue a previous attempt, supply the whole task context for the next turn.

```sh
servitor schedule --resume-attempt "$attempt_id" --generation 2 \
  --prompt "Apply the review findings" --file pinned-task.md --file findings.md
```

The scheduler defaults to the previous provider. Use `--provider NAME` to
choose another. The provider receives the same rendered input it would get
for a fresh run. The source attempt must have exited. The new run records
`source_attempt_id` and each invocation reports `session_mode` through
`run sessions`.

A provider can use `SERVITOR_RESUME_PROVIDER` and
`SERVITOR_RESUME_HANDLE` to decide whether it can reuse the
session. The bundled Codex adapter resumes a handle from the same provider
and uses the continuation's checkout. Text-only and other providers can
start fresh. The Codex adapter starts fresh if Codex confirms the saved
session is missing before a turn starts. Other resume failures leave an
inspectable failed run for the caller to handle.
