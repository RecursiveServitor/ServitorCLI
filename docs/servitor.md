# Servitor controller

Servitor tracks a control action for each configured Workflow visit. The
workflow definition controls which transitions are legal. The project policy
maps executor outcomes to those transitions. Serve a project from its checkout
with `servitor run --policy PATH`, or inspect a single
reconciliation step with `servitor step --policy PATH`.
The commands serialize by project. `pause` holds new launches and Git
publication while existing outcomes can still be recorded and applied.

Use `servitor run` without `--policy` for the bundled Telos workflows. The controller resumes eligible visits and reconciles unfinished actions from durable state. An open Telos Work record needs a workflow or dispatcher to execute it. For the bundled delivery loop, see [actualization setup and recovery](actualization.md).

## Talk to Telos before creating a Project

A Workspace gives Telos a provider and a place to keep conversations before you choose a repository. Start with Git, Perl, SQLite, a running `atd` and an authenticated `codex` or `agy` on PATH. The terminal interview drives the controller itself.

```sh
servitor workspace init --model gpt-6.2-sol --effort medium
servitor workspace show
servitor workspace telos
```

The example uses the default Codex preset. To use Antigravity for a fresh Workspace, run `servitor workspace init --preset agy`. This selects Gemini Neon Medium and permits subscription use. The adapter sends one turn over stdin and validates the final structured output against the workflow contract. Read-only and recovery visits require Linux `setpriv` with Landlock support. The adapter allows writes to the CLI's `~/.gemini` state and private temporary directory during those visits. Keep checkouts outside that state directory.

Omit the model and effort to use the selected preset's defaults. Initialization validates the bundled workflow, installs a `telos` executor profile and configures subscription access for Workspace interviews. Neither initialization nor inspection contacts a model. Each new conversation gets its own Run. Project grants and provider settings are independent.

Describe the idea in the terminal. Answer questions or request changes to the draft. Type `/quit` to leave and resume later with `servitor workspace telos --id ID`. Use `/save` to finish the conversation and keep the latest brief. The draft stays in Workspace history. Saving creates no repository, Project, published specification or Work. Use [Project initialization](#create-a-project-from-a-saved-brief) when you are ready to carry a saved brief forward.

### Choose a Workspace and provider

The default name is `default`. Supply `--name NAME` on each command for a different Workspace. The directory is `$XDG_CONFIG_HOME/servitor/workspaces/NAME` or `~/.config/servitor/workspaces/NAME`. Keep it private and outside Git checkouts. Servitor scopes the normal controller and Run databases under the XDG state directory by this path. Keep the same configuration and state locations when resuming.

Servitor asks Git to validate ancestor markers. A stray `.git` file pointing nowhere or a directory containing only `HEAD` cannot claim the Workspace. Discovery continues past those markers, so a real enclosing checkout or linked worktree still blocks Workspace initialization. If the Workspace directory itself contains a `.git` entry, choose a private location outside the checkout.

```sh
servitor workspace init --name lab --provider writer --executable ./my-adapter --subscription
servitor workspace show --name lab
servitor workspace telos --name lab
```

The installer copies the executable. Use a trusted [provider adapter](../README.md#executable-interface) that respects read-only requests. For metered execution, omit `--subscription` and [configure resource mappings and Run limits](authorizations.md#set-project-run-defaults) in the Workspace's `.servitor/` directory before starting. The caller's checkout cannot supply a missing grant. Edit `.servitor/executors.json` there to change routes. Repeating initialization preserves installed edits. Inspect the selected route and grants with `workspace show`.

### Script or resume an interview

```sh
servitor workspace telos --id receipts 'Help me design payout receipts. Ask which amount to show.'
servitor workspace telos --list
servitor workspace telos --id receipts --show
```

A message starts a conversation. Omit `--id` to generate an ID. Use `--file PATH` for a longer message or `--file -` for stdin. Both inspection commands return JSON without advancing the controller. The detailed view includes the original idea and ordered history.

If the question is at sequence 1 and the resulting draft is at sequence 3, answer and save as follows. Always use the actual sequence returned by Telos.

```sh
servitor workspace telos --id receipts --expected 1 'Display only the settled amount in EUR.'
servitor workspace telos --id receipts --expected 3 --save
```

To revise, supply feedback in place of `--save`. Replaying an identical reply at the same sequence is safe. A conflicting reply fails. After interruption, run `workspace telos --id ID` to continue. Controller steps can also advance previously authorized pending conversations in the same Workspace. If a failed launch reports a `retry` value, use `workspace telos --id ID --retry LAUNCH` with that exact value. The retry keeps the original Run. [Read-only deadlines](#recover-a-stalled-read-only-stage) are optional.

The older `workspace list`, `open`, `checkpoint` and `remove` commands still manage [task checkouts](#task-workspaces) inside a Project.

### Resume a recorded turn before its decision opens

If the controller stops between recording a draft or question and opening the operator decision, the text is already in history. Inspect the conversation from any directory using the same Workspace.

```sh
servitor workspace telos --name lab --list
servitor workspace telos --name lab --id market --show
```

Look for `pending_decision`. The list gives its `kind`, `sequence` and `resume` command. The detailed view also shows the recorded `text`. Neither command starts an executor. A premature save or reply at that sequence reports the resume command and leaves the turn intact.

```sh
servitor workspace telos --name lab --id market
```

Once the decision opens, the terminal shows the question or draft. For scripts, wait for the top-level `question` or `draft` field before answering with `--expected`. Opening the decision reuses the recorded turn, sequence, Project snapshot and Run. If a blocker persists, address it and repeat the same resume command. Use `--retry` only for an actual failed provider launch.

The [Market replay](reviews/workspace-resume-2026-12-21.md) recovered a revision 1 draft after the Workspace reopened revision 2 and the publisher went offline.

## Create a Project from a saved brief

From the directory where you want the new Project, choose a saved conversation with `servitor workspace telos --list`. This example uses `receipts` from the default Workspace.

```sh
servitor workspace telos --id receipts --show
servitor project init Ledger --from receipts --preset codex
cd Ledger
servitor project specification
servitor telos spec tracking
servitor start
```

For a deadline on the read-only Setup designer, add [Setup recovery options](#recover-a-stalled-read-only-stage) to the `project init` command. Use the independent [delivery verification options](#configure-delivery-verification) to bound verification.

Choose `--preset codex` or `--preset agy` explicitly to authorize subscription use for new Project Runs. Workspace settings do not carry over. Project initialization makes no model calls. The controller starts the normal Telos and Spec workflows when you run `servitor start`. Run `servitor web` from a second terminal in `Ledger/` to review the proposal.

| Created locally | Purpose |
| --- | --- |
| `Ledger/` | New Git checkout on `main` with the editable starter. Its local Git exclusions keep provider executables, executor routes, grant files, installation receipt and local repository registry out of an ordinary `git add`. |
| `Ledger.Specification.git/` | Dedicated bare Git repository. The first approval publishes revision one on `main`. [Clone the published branch](cli-reference.md#publish-specifications-to-git) to read it in an editor. |
| Project interview | The exact Markdown saved in the Workspace becomes the first brief. Its Run and the reserved Project and specification IDs are recorded in the JSON reply. |

The Workspace retains the interview and its usage history. Only the saved Markdown enters the Project interview. Saving a brief grants no approval. Neither repository has a remote or an initial commit. Use [plain initialization](#initialize-and-start-a-project) to install workflows in an existing checkout.

### Choose the initial Project route

Set the provider model and reasoning effort when creating the Project. Choose the Git grant explicitly if implementation should be able to retain commits.

```sh
servitor project init Ledger --from receipts --preset codex \
  --model gpt-6.2-sol --effort medium --git-write
```

For an existing checkout, use `servitor init --model gpt-6.2-sol --effort medium --git-write` on first installation. Both commands set the first route of the starter’s default executor profile in `.servitor/executors.json`. The Workspace keeps its own route. Omitting either value leaves it to the provider. A custom provider may also use `--model` and `--effort`. Use values supported by the selected adapter. Initialization does not call a model to check availability.

The bundled Codex and agy adapters accept the Git switches. `--git-write` grants stages that must retain commits write access to the checkout and its Git metadata. Read-only stages, recovery and ordinary visits receive no Git grant. Publishing requires separate authority. Omit the switch or specify `--no-git-write` to withhold the grant. [Check the installed workflow](#check-delivery-capabilities) to see which stages qualify.

The [CrateSplit repeat](reviews/cratesplit-init-2026-12-21.md) used these flags without editing JSON. All six Project launches used the requested model and effort. Only implementation received Git write permission.

The first installation reports `initial_route`. A completed `project init` replay with the same arguments returns the original creation settings and Run, even if the route has since changed. A different creation request fails. Plain `servitor init` preserves existing edits and rejects explicit settings that conflict with the current route. To change or revoke a setting after installation, edit the Project profile. Rerunning initialization never reinstates a removed grant.

### Choose Project resources

Use `--workspace lab` to select the source Workspace. Supply a Project provider independently. For a subscription-backed adapter, run

```sh
servitor project init Ledger --workspace lab --from receipts \
  --provider writer --executable ./my-adapter --subscription
```

For metered execution, supply [resource mappings and Run grants](authorizations.md#set-project-run-defaults) for the Project. The selected provider must map to a granted resource.

```sh
servitor project init Ledger --workspace lab --from receipts \
  --provider writer --executable ./my-adapter \
  --resources ./resources.json --run-defaults ./run-defaults.json
```

### Recover Project creation

Repeat the same command from the same parent directory with the original input files and XDG settings. The initializer checks the Workspace Run and draft, completes any outstanding repository move, and reuses the reserved identities and first Run. A completed retry checks the existing binding and brief. It leaves edited workflows, grants and Git history alone. A changed request, an unrelated destination or a removed publication target on a completed Project results in an error.

The [creation tests](../tests/project-create.t) cover two interrupted database writes, concurrent retries and publication after approval. The [payout trial](reviews/workspace-project-2026-12-20.md) used the saved brief from a live Sol conversation.

## Open an existing Project in a Workspace

Open a local specification checkout from a second Workspace. The example uses an existing `review` Workspace. Run `servitor workspace init --name review` once if you need to create it.

```sh
servitor project open ./Ledger.Specification --workspace review --show
servitor project open --workspace review --list
```

Opening validates the document digest and remembers the source in the Workspace. `--show` includes the full snapshot. Omit the path to use the current directory. The reply includes the Project and specification IDs, revision, digest, locally resolved executor, mapped commits and any unresolved repository names.

| Source | What Servitor reads |
| --- | --- |
| Dedicated checkout, embedded `specification/` or linked implementation | [The discovered specification](cli-reference.md#find-or-link-a-specification) on disk, including uncommitted edits. A digest mismatch fails the open. |
| Dedicated bare repository such as `Ledger.Specification.git` | Document files at one HEAD commit, without creating a checkout. |
| Publishing checkout such as `Ledger/` with no specification files | The locally tracked branch after the first publication. Its history and document must agree with the publishing ledger. |

Opening is read-only for the Project. The Workspace records local choices under `.servitor/projects.json` in its private configuration directory. It creates no Run, contacts no provider and grants no publishing, repair or spending authority. Approval is reported as `unverified`. A document digest alone cannot prove an operator decision. A portable checkout or bare repository can be opened without the publisher's SQLite databases.

### Discuss the opened revision with Telos

Use the `project_id` from `project open` or `project open --list`. Here `project_id` is a shell variable containing that ID. In a terminal, start a discussion with

```sh
servitor workspace telos --name review --project "$project_id"
```

Ask a question, explore a tradeoff or draft a change. Telos gets the complete specification snapshot, including any Systems, Features and decision metadata. It receives no implementation checkout, local repository paths or Project grants from the registration. The specification is unverified reference material. The interview uses the selected Workspace profile and a new Workspace Run. Opening alone spends nothing. Starting a conversation sends the specification and your message to a provider authorized by the Workspace.

The Workspace caches the validated snapshot in its private Project registry. Telos starts with the **last opened revision**, even if Git has advanced or the source is offline. If you opened the Project before snapshot caching was added, reopen it once. Run `servitor project open --workspace review --id "$project_id"` to refresh it for future conversations.

The first message pins the document, digest, profile and allowed provider routes for that conversation. Subsequent refreshes and profile edits leave those inputs intact. Admission still enforces the Run's budget and live resource availability.

For scripted use, supply a conversation ID and the initial message. Use only the conversation ID for later turns.

```sh
servitor workspace telos --name review --project "$project_id" --id receipts \
  'Which amount should a receipt show when the estimate and settlement differ?'
servitor workspace telos --name review --id receipts --show
```

The response includes the Project and specification IDs, revision, digest and profile under `project`. Inspection with `--show` includes the exact `project.snapshot` and history. The `draft` field can contain an answer or a proposed change. Use [the returned sequence](#script-or-resume-an-interview) to continue or save it. A saved discussion remains in the Workspace. It does not publish, approve, submit a change or create Work.

To customize the Project discussion, edit `policy.states.interpret.project_prompt` in the Workspace's `.servitor/workflows/telos.json`. Earlier installations use the bundled discussion prompt until a local value is supplied. The ordinary `prompt` still handles conversations started without a Project.

### Compare a saved discussion with the specification

Use `--diff` to inspect changes since a saved Project conversation. The starting point is the specification revision pinned when you began that conversation. The saved brief itself stays out of the text comparison.

From any directory, compare with the **last revision opened in this Workspace**. This works offline, even if the original provider profile has been removed.

```sh
servitor workspace telos --name review --id receipts --diff
```

From the publishing checkout, compare with the **current publication**.

```sh
servitor project submit --workspace review --from receipts --diff
```

Neither command refreshes the Workspace, starts a Run, contacts a provider or submits the brief. If the Workspace copy is behind, use `servitor project open --workspace review --id "$project_id"` to refresh it explicitly. A recorded submission retains its own target revision, which may fall between the two revisions being compared.

The text view shows the net change across the two revisions. Minus lines come from the discussion revision and plus lines from the newer revision. The narrative uses a unified diff with context and requires the Linux `diff` utility when the text changes. Decisions, technical choices and contracts appear under their own IDs. Generated appendices stay out of the narrative.

Replace `--diff` with `--preview` for JSON. Both commands return a `changes` object.

| Field | What it contains |
| --- | --- |
| `narrative` | Exact `before` and `after` Markdown, including whitespace. Omitted when unchanged. |
| `decisions` | Operator decisions with changed fields such as kind, value or basis. Reordering reports the old and new order of shared IDs. |
| `technical` | Technical choices, including changes to the value or basis under an existing ID. |
| `contracts` | Added, changed and retired Systems and Features. Changed contracts list direct edits to operator text, dependencies and linked technical choices. A `revision_only` entry means the revision advanced but the terms match again. |

A contract introduced and retired between the two endpoints has a retired ID and no active record at either end. Unchanged dependents do not appear as edits. Use [Project reconciliation](telos-workflow.md#reconcile-a-changed-specification) to inspect consequences for Work and delivery evidence.

The Workspace preview reports `opened_revision` and `opened_digest` with unverified approval. The publishing preview reports `current_revision`, the full snapshots, the saved brief and submission status. A comparison describes the documents. Review whether the proposal still makes sense before [revisiting it](#revisit-a-saved-brief) or [submitting it](#submit-a-saved-change-to-the-publishing-project).

### Compare published revisions

From the publishing Project, compare any two revisions in chronological order. For example, to see what changed between revisions 1 and 3 even after revision 4 has shipped, run

```sh
servitor telos spec diff --from 1 --to 3
```

Omit `--to` to compare with the current publication. Servitor selects that revision once at the start of the comparison. To see the contract IDs that changed since revision 3, run

```sh
servitor telos spec diff --from 3 --json | jq -r '.changes.contracts[].id'
```

The [same change fields](#compare-a-saved-discussion-with-the-specification) apply to each comparison. Comparing by number reads the bound Project’s local publication history. It needs no Workspace, saved brief or provider.

### Find specification revisions in Git

When code and specification changes share a branch, find the commits that introduced the snapshots before comparing them. Run this from anywhere with a local copy of the repository.

```sh
repo=./Harbour
servitor telos spec history --repository "$repo"
```

The list starts with the oldest observed revision and skips unchanged snapshots. A merge appears when it brings a new snapshot onto the branch. To inspect another branch or stop at a tag, add `--ref NAME`. A digest checks the content. Approval remains unverified.

For a script, select the two revisions by number and use the exact commit IDs. This example stops if either revision is absent.

```sh
history=$(servitor telos spec history --repository "$repo" --json) &&
from=$(printf '%s' "$history" | jq -er '.history[] | select(.revision == 1) | .commit') &&
to=$(printf '%s' "$history" | jq -er '.history[] | select(.revision == 3) | .commit') &&
servitor telos spec diff --repository "$repo" --from "$from" --to "$to"
```

The [history checks](cli-reference.md#find-git-snapshots) apply to the whole selected branch. A broken snapshot between two valid releases prevents listing history. If the two commits are already known, you can still check those endpoints directly.

### Compare specification snapshots in Git

With just a clone or a bare repository, choose two commits that contain the specification. For example, to review the last three commits on Harbour’s current branch, run

```sh
servitor telos spec diff --repository ./Harbour.Specification --from HEAD~3
```

The target defaults to `HEAD`. Git counts commits, so an implementation-only commit can leave the Spec revision unchanged. To compare two particular snapshots, select their tags or commit IDs. For example, if you tagged the releases `v1` and `v3`, run

```sh
servitor telos spec diff --repository ./Harbour.Specification --from v1 --to v3 --json
```

Use the repository root even when the specification lives in `specification/`. For a linked implementation, point the command at the specification repository itself. Servitor reads committed files directly and leaves staged and unstaged edits alone.

Both snapshots must pass the digest and identity checks. **Approval remains unverified.** Anyone who can edit a repository can also recalculate a digest. The [Git comparison](cli-reference.md#compare-git-snapshots) reports the net changes between the selected commits. It does not consult the publisher’s records or establish that one commit descends from the other.

### Revisit a saved brief

When the specification changes, you can ask Workspace Telos to reconsider a saved proposal. For example, the [Harbour trial](reviews/live-harbour-revisit-2026-12-21.md) used a saved brief requesting `Settled` after the Project had adopted `Paid`. Telos asked which label to keep.

Reopen the Project and start a fresh conversation from the saved ID in the same Workspace.

```sh
servitor project open --workspace review --id "$project_id"
servitor workspace telos --name review --from receipts
```

In a terminal, answer any question, refine the proposal and use `/save` when satisfied. For scripts, name the new discussion explicitly. Use the sequence returned by each call.

```sh
servitor workspace telos --name review --from receipts --id revised
servitor workspace telos --name review --id revised --expected 1 'Keep Paid and add a €7.50 example.'
servitor workspace telos --name review --id revised --expected 3 --save
```

The original conversation must be saved and tied to a Project. The Workspace must have opened a newer revision of that same specification. Once reopened, the cached revision works offline. The new discussion uses a fresh Workspace Run, the reopened profile and the exact saved Markdown. It starts with empty history. The reply identifies the source conversation, revision and digest under `from`, and the newer snapshot under `project` with `--show`.

Repeat the start command with the same two IDs to recover the discussion. Use only the new ID for replies, retries and inspection. Omitting `--id` generates a new conversation each time.

Telos uses `policy.states.interpret.revisit_prompt` alongside `project_prompt`. Earlier installations inherit the bundled instructions. Telos interprets conflicts in prose, so review the result before saving. To offer the revised brief to the Project, preview it separately with `servitor project submit --workspace review --from revised --preview` in the publishing checkout.

### Submit a saved change to the publishing Project

After saving a proposed change with Workspace Telos, run the following in the checkout that owns the Project’s publication history. Replace `receipts` with the conversation ID. Omit `--workspace review` for the default Workspace.

```sh
servitor project submit --workspace review --from receipts --preview
```

Review the [structured changes](#compare-a-saved-discussion-with-the-specification) and check `brief`, the exact saved Markdown, alongside `discussion` and `current`, the two specification snapshots. Servitor verifies the Project ID, specification ID and original digest against the local publication history. A portable clone alone cannot accept a submission. Preview creates no Run and calls no provider.

| Preview status | What to do |
| --- | --- |
| `ready` | The revisions match. Drop `--preview` to submit the brief. |
| `revision_changed` | Review the intervening changes. [Revisit the saved brief](#revisit-a-saved-brief) if it needs revision. To keep the exact saved text, explicitly accept the displayed current revision. |
| `recorded` | A Project Run already exists. Repeat the submission to recover its interview or retrieve its receipt. |

For example, after reviewing revision 3, run

```sh
servitor project submit --workspace review --from receipts --accept-revision 3
```

If the publication changes again before the Run is recorded, the command exits with code 3 and returns the new comparison. No Run or interview starts. Review the new revision before deciding whether to proceed.

Submission requires a Project specification workflow and [Project Run defaults](authorizations.md#set-project-run-defaults). It transfers the saved Markdown and the discussion revision and digest. The Workspace transcript, provider configuration and spending authority stay in the Workspace. The Project interview receives the selected publication as its base. Use `servitor start` and the normal Project review process. Accepting a revision only chooses the base for the interview. Publication still needs approval.

After interruption, repeat the command with the same Workspace and conversation ID. Once the Project Run exists, retries keep its original `target_revision` even if `current_revision` advances. The reply includes `authorization_id`, `brief_id` and the workflow `node`. To propose a separate change, start a new conversation.

### Map repositories and choose an executor

If the Project declares logical repository names, opening it lists missing names under `unresolved`. Supply local roots explicitly. An older specification without a declaration accepts local mappings and reports `membership` as `local`. Servitor never searches for similarly named siblings.

```sh
servitor project open ./Ledger.Specification --workspace review \
  --repository client=./ui --branch client=review \
  --repository service=./api --profile telos
```

Each name selects a distinct Git repository. The default local branch is `main`. Servitor reads the branch commit and leaves the working tree and index alone. The selected profile defaults to `telos` from the chosen Workspace. An unavailable route is reported in `executor.excluded`. Resolution previews a provider without exercising it or copying a grant.

Reuse the returned Project ID from any directory. The following example assumes you saved it in `project_id`.

```sh
servitor project open --workspace review --id "$project_id"
```

Reopening refreshes the specification, branch commits and profile selection. `--list` shows the last opened revision without refreshing it. A changed identity, a lower revision, conflicting content at the same revision or an invalid mapping leaves the prior registration intact. To switch to a moved checkout of the same Project, pass its new path and `--replace`. This resets the mappings and profile, so include the choices you want to keep. Identity and revision checks still apply.

### Share logical repository names

In the publishing Project, [configure the local registry](telos-workflow.md#verify-work-across-repositories). Export the names alongside `specification.json` in a working copy of the specification.

```sh
servitor project repositories --portable > ../Ledger.Specification/project-repositories.json
```

Review and commit the file in the specification repository to share it. This optional file contains only a format version, the two identity fields and a sorted array of repository names. It travels with the Git tree independently of the approved document digest. It supplies no checkout paths, branches, remote URLs, repair permissions or provider configuration. When membership changes, update the file explicitly. [The two-Workspace trial](reviews/project-open-2026-12-21.md) demonstrates independent mappings.

## Initialize and start a project

Run `servitor init` from the directory you want to use. Inside Git, Servitor selects the checkout root. Outside Git, it uses the current directory and leaves it outside version control.

The [starter bundle](../bundles/starter-v2/manifest.json) installs six [editable workflows](telos-workflow.md), three role files, the optional [Fold skill](telos-workflow.md#show-files-in-fold) and three optional examples. The [project registry](../bundles/starter-v2/files/workflows.json) selects Telos for new briefs and composer submissions. Before approval, [Explore](telos-workflow.md#explore-a-provisional-draft) can return research or request feedback on a prototype. Setup receives approved publications and [requests covered by existing commitments](telos-workflow.md#work-against-an-approved-commitment). Improvement observes stalled deliveries. The controller activates subscriptions during reconciliation, before it dispatches the first Spec workflow. Examples stay dormant until an executor selects or adapts them.

Choose one form of initialization for a new project.

| Command | Result |
| --- | --- |
| `servitor init` or `servitor init --preset codex` | Select the bundled Codex adapter, map it to one resource and allow new Runs to use its available subscription quota. |
| `servitor init --preset agy` | Use Antigravity with Gemini Neon Medium and allow new Runs to use the subscription. Supply `--model` to override the model. |
| `servitor init --provider writer --subscription` | Give the existing project or bundled provider named `writer` its own subscription resource and matching Run default. |
| `servitor init --provider writer --executable ./my-adapter --subscription` | Copy the [provider executable](../README.md#executable-interface) to `.servitor/providers/writer` and configure subscription access. |
| `servitor init --provider writer` | Use an existing provider with no new grants. You can also supply `--executable PATH` without `--subscription`. |

Any of these starter commands can include `--setup-timeout-seconds 150 --setup-timeout-retries 1` to [bound Setup design attempts](#recover-a-stalled-read-only-stage).

### Configure delivery verification

Use the Project verification policy to bound each eligible read-only delivery check. Both initialization commands accept `--verification-timeout-seconds N` with a positive integer from 1 through 999999999. Optionally add `--verification-timeout-retries N` with an integer from 0 through 999999999. Retries require seconds. Invalid combinations fail before installing files.

For example, in a new Project directory or when creating a Project from a saved Workspace brief:

```sh
servitor init --verification-timeout-seconds 120
servitor project init Ledger --from receipts --preset codex --verification-timeout-seconds 120 --verification-timeout-retries 2
servitor init --verification-timeout-seconds 120 --verification-timeout-retries 0
```

Use either initialization command with any of these settings. The result includes the effective `verification` object stored in `.servitor/workflows.json`. The field is absent when there is no Project verification deadline. Repeating `init` preserves installed settings and edits. Explicit settings must match the installed policy. Repeating `project init` requires the original creation request, including the distinction between an omitted allowance and zero. A completed creation replay reports the original settings and preserves later edits.

The shorter of a workflow deadline and the Project deadline applies. When only one is configured, that deadline applies. The selected workflow pins the deadline and retry allowance, so later configuration edits affect future selections. Inspect current effective settings with `servitor workflow check SELECTION`.

The initial attempt is followed by at most the configured number of automatic timeout repeats, also bounded by the workflow's follow-up limit. With an explicit allowance, confirmed timeouts repeat the same pinned check even if the workflow sends ordinary incomplete results to another stage. Zero permits no repeats. An omitted allowance preserves the workflow's existing timeout handling. Setup's own timeout and retry options are independent.

A supervisor-confirmed timeout retains an incomplete check and its usage. A repeat starts a fresh session with the same candidate and retained report. The controller ignores unfinished provider results. On exhaustion the check is unresolved and delivery cannot succeed. Inspect `servitor project deliveries` for prior findings and the timeout receipt, which identifies the launch, attempt, deadline, repeat count and disposition (`repeat` or `exhausted`). Use `servitor run sessions RUN_ID` and `servitor action show ACTION_ID` for supervisor and usage evidence. Operator stops and ordinary execution errors retain their existing handling.

Use a subscription configuration only with a subscription account. Servitor checks for the preset's required command on PATH. It never contacts the provider during installation or determines how the account is billed. A project executable named `codex` shadows the bundled adapter, so the preset refuses that combination. Use `--provider codex` to choose that executable explicitly.

Subscription defaults create one measured Run per new objective. For a metered provider, choose `--provider NAME` and configure [resource reports and Run limits](authorizations.md#set-project-run-defaults) before submitting work. Without defaults or an explicit Run, submissions can be unbound, calls can still cost money and automatic Improvement is unavailable. Use `servitor resource defaults` to inspect grants and `servitor executor resolve default` to see the selected route. Edit `.servitor/executors.json` to add [fallback routes](executor.md#dispatch-an-executor-profile).

Run `servitor workflow check telos` to check a selection, or `servitor workflow catalog` to inspect all installed selections and available examples. The [initializer tests](../tests/project-init.t) cover preserved edits, conflicting files and interrupted publication. The [loopback tests](../tests/web/project-init.mjs) exercise a fresh directory and a checkout without a commit using scripted providers.

Run the foreground controller in one terminal.

```sh
servitor start
```

Open the loopback canvas in another terminal in the same project.

```sh
servitor web
```

`start` uses the same controller, options and project lock as `run`. Closing the browser or stopping the web server leaves the controller running. Use [drain](#drain-and-stop-the-controller) to stop it. Inspect scheduled launches with `servitor run show ID`, `servitor run sessions ID` or `servitor run progress ID`. See [setup](../README.md#setup) for prerequisites.

### Repeat or recover initialization

Repeat the original command after an interruption. Servitor validates a staged project before publishing files. A fresh configuration appears in one directory rename. In an existing `.servitor` directory, complete files are added individually, with `workflows.json` last. Initialization never replaces an existing file. Before the installation receipt exists, an identical file counts as a completed copy. A different file at that path stops initialization and names the conflict.

Keep `.servitor/init.json` with the project. It records the bundle, provider choice and managed file names. Subsequent runs preserve edits, including removed grants, and validate the resulting configuration. Change the installed files directly to customize them. Use the same bundle when repeating an installation.

### Upgrade an existing project

Existing projects keep their workflows when Servitor is updated. Plain `init` honors a recorded `starter-v1` installation, including its provider and grants. To finish a partial old installation that predates the receipt, specify `--bundle "$HOME/ServitorCLI/bundles/starter-v1"` with the original provider options. Use your actual ServitorCLI checkout path.

To adopt the new workflows in a customized project, compare the [registry](../bundles/starter-v2/files/workflows.json) and [asset map](../bundles/starter-v2/manifest.json) with your project. Keep the existing installation receipt, archived workflows, active provider settings and grants. The [workflow guide](telos-workflow.md#opt-in) shows how to add each piece separately.

1. Drain the controller before editing. Copy the desired assets from the checkout's `workflows/` directory to the paths under `.servitor/` shown on the left of the asset map. Preserve project edits. If you omit examples, omit their registry entries too.
2. Merge the selections, entry points and installation grants. Review publication routing before adding Setup. Check that the selected executor profile and [Run defaults](authorizations.md#set-project-run-defaults) cover the work. Existing unbound visits keep their original authority.
3. Check each selection using `servitor workflow check NAME`. Use `servitor resume` and `servitor start` before approving the next Spec. Setup subscribes to future publications. Improvement may observe existing [stalled deliveries](#observe-one-stalled-delivery).

### Supply a starter bundle

Use `servitor init --bundle DIR` with a trusted [version 1 manifest](../bundles/starter-v2/manifest.json). Its `files` list names paths under `files/` to copy into `.servitor/`. An optional `assets` map pairs destination paths with files from the ServitorCLI checkout's `workflows/` directory. Each preset can require commands and add files from `presets/NAME/`. Specify a `provider` or a `default_preset` for fresh installations. An explicit provider bypasses that preset. Include a workflow registry and its referenced artifacts. Servitor generates `executors.json` and `init.json`.

## Scheduling a step

[ControllerSchedule](../lib/ControllerSchedule.pm) takes observations as data. It reads no clock, database, or provider. The controller holds the project lock and supplies one timestamp and action rows in insertion order. The schedule contains action IDs, so advancing an action can change its decoded payload without changing the observation.

After drain and composer handling, the controller tries immediate actions in order. If none progresses, it checks delivery and subscriptions, then prepares uncovered active visits in workflow order. Due retries follow in deadline order with insertion order breaking ties. Workspace cleanup comes last. The first result ends the step. Future retries keep the project waiting even when nothing can advance.

Workflow observation is lazy. When delivery needs the full instance list, preparation reuses it and checks pinned terminality. A receipt covers only its exact instance and sequence. Before persisting a preparation, decision policy, or preparation blocker, the controller checks that the visit is still current. Workflow and controller writes use separate databases, so another transition can still race the write. Existing sequence checks and supersession handle that case.

During drain, the controller probes only the evidence needed for each action. A dispatched launch can progress even if its controller receipt is missing. A parked action with a live runner keeps the drain open without restarting work.

Run `prove tests/controller-schedule.t tests/controller-stale-visit.t` for deterministic scheduling and cancellation during policy lookup.

## Drain and stop the controller

Run `servitor drain` from the project checkout. It pauses new dispatches and publication, waits for jobs the controller already handed off, and reconciles their results before the controller exits. A job already queued with the scheduler counts as in flight. Jobs scheduled independently of this controller have their own lifecycle.

Drain requires the controller process to have been started with a version that supports it. If that controller has already stopped, the drain command reconciles its outstanding work itself. The pause survives shutdown. Run `servitor resume` before restarting `servitor run` to continue dispatching.

The Telos canvas header shows when dispatch is paused or draining. Its **Pause**
and **Resume** buttons update the same project setting as the CLI. Resume becomes
available in the canvas when an active drain finishes.

Press Ctrl+C to stop waiting without discarding the drain request. A running controller continues draining. Run `servitor drain` again to continue waiting or take over reconciliation. Use `servitor resume` to cancel the drain and reopen dispatch. Drain waits for a live submitter. If the submitter dies before recording the queue receipt, the controller takes the scheduler lock and parks the launch as `resubmit` unless a runner has already claimed entry. Resume reuses the same key even when the queue accepted the first submission.

If `atq` confirms that an acknowledged job is gone before runner entry, the controller parks the launch as `resubmit`. Drain leaves it parked. Ordinary dispatch resubmits it with the original launch key and queue claim, and the entry receipt allows one runner through even if a late copy starts. An unreadable scheduler queue leaves the previous observation in force. If a runner exits during result inspection, the controller checks again for the completion receipt before escalating to recovery.

## Policy and executor contract

Supply a local JSON file. The policy is copied into the controller database
when the instance first advances under Servitor. Executor paths resolve from
the controller's working directory and are pinned with their file digest.
Start the controller in the checkout the executors should use.

```json
{
  "definition": "delivery",
  "states": {
    "implementing": {
      "provider": "codex",
      "tags": ["worker"],
      "outcomes": {"ok": "submit_candidate", "failed": "worker_failed"}
    },
    "reviewing": {
      "executor": "/absolute/path/to/review",
      "provider": "reviewer",
      "outcomes": {"ok": "approve", "rejected": "request_changes"}
    },
    "integrating": {
      "publish_ref": "refs/heads/delivered",
      "outcomes": {"integrated": "record_integration"}
    }
  }
}
```

Add an entry for each visit Servitor should handle. A caller can advance
unconfigured visits through the Workflow CLI. A null outcome mapping records
an outcome for the visit and leaves the next transition to the caller. The
provider selects a scheduler adapter for a stage configured with `provider` alone.
An explicit `executor` selects the local executable protocol. Optional `tags`
and `prerequisites` arrays are passed through to the Workflow handoff and
queue item. A pending prerequisite delays the claim.

Scheduled stages use their launch ID as the launch key. The first launch
uses the action UUID. `run show RUN_ID`
returns the run state and, on structured success, the result, producing attempt
ID and actual provider. For a repeated stage, Servitor looks for the newest
earlier applied attempt in this instance with the same Work ref and matching
output candidate. Its actual provider must match the requested provider,
even when neither visit has roles. Both role bundles must match or both
must be absent. A result supplied by a recovery verifier cannot establish
that the failed session produced the candidate.

Changing providers during reassignment or delivery retry clears the automatic
continuation. Explicit `schedule --resume-attempt` still supports a provider
override. Both fresh and resumed sessions receive the full current request,
including outcome mappings, required references, and review findings.

For a scheduled visit, Servitor passes the scheduler a provider-neutral result contract mapping each outcome to its required executor-supplied refs. Providers receive its file path in `SERVITOR_RESULT_CONTRACT`. The Codex adapter supplies an `--output-schema`, and the Copilot adapter supplies the same schema through the SDK's `responseSchema`. Each outcome has its own required refs and permits extra key/value references. Both adapters convert the accepted answer back to the standard outcome and refs object in `$SERVITOR_RESULT_FILE`. Other providers can continue returning that object directly. For `schedule --result-json` without a contract, Copilot extracts the final assistant answer from the CLI's JSONL stream and validates the generic result shape.

Local adapters read one JSON request from stdin and write one JSON result to stdout.
Use stderr for logs. The request includes the visit, sequence, launch ID,
references from Workflow history, and the resolved Telos work revision when
a `work` reference is available. For example, a reviewer can return:

```json
{"outcome":"rejected","refs":{"candidate":"COMMIT_ID","findings":"REPORT_REF"}}
```

The next implementation request includes the findings, candidate and pinned
work definition. A report that requests retry or review changes still
completes its queue item. For visits with a Telos work revision, Servitor
records the execution and an evidence reference to the durable result. Telos
acceptance remains an explicit decision.

### Interpreting results

A stage can bind an outcome to a built-in validator. The bundled interview's
assessing stage includes this field in its policy.

```json
"result_interpreters": {"propose": "telos.proposal.v1"}
```

Policy validation rejects unknown interpreters and outcomes missing from the
stage's outcome map. The action pins the binding for retries. Renaming a
workflow preserves this behavior when you copy its policy.

The proposal requires a nonblank `draft`. When the instance starts with a
`delivery_target`, the same result must include version 1 `obligations`.
A result cannot introduce or change the target. An invalid proposal fails
the action with `proposal_error` before any transition or review request.
Retry the failed action to submit a corrected proposal.

A `delivery_review` uses the initial target and reads both the draft and
criteria from the incoming transition. This prevents a revision from
inheriting earlier criteria. The preview and subject digest cover the same
proposal.

Existing project policies without the binding keep their previous outcome
handling. Add the field to project copies for new instances. The original
revision 2 Telos interview retains validation even on older actions.

### Roles from tags

Attach task tags with repeatable `--tag` options on `telos work create` or `telos work revise`.
A revision inherits the previous tags when these options are omitted.
Use `--clear-tags` to remove them. Stage `tags` are the activity's tags.

An optional top-level `role_bindings` policy entry selects an ordered role bundle.
For example:

```json
{
  "role_bindings": {
    "common": ["roles/common.md"],
    "rules": [
      {"scope": "task", "all": ["backend"], "files": ["roles/backend.md"]},
      {"scope": "activity", "all": ["reviewer"], "files": ["roles/reviewer.md"]}
    ],
    "skills": [
      {"scope": "activity", "all": ["fold"], "files": [".servitor/skills/fold.md"]}
    ]
  }
}
```

Roles and skills share one namespace across the Project's configured workflows
and their children. The name is the case-sensitive filename with its final
extension removed. For example, `roles/fold.md` and `skills/fold.txt` both
declare `fold` and conflict even if their tags never match together. Multiple
selectors can reference the same path with the same kind. Tags are conditions,
so a single tag can select several differently named instructions.

Every matching selector contributes its files. Each requires all its tags in
the given scope. Servitor includes each file once, in this order.

1. Common instructions.
2. All matching roles from `rules`, in declaration order.
3. All matching skills from `skills`, in declaration order.

Keeping roles first gives the model the same prompt prefix when only skills
change. Neither kind grants permissions. Task instructions apply to every
activity on that Work. For example, use an activity tag for implementation
instructions that should stay out of review.

Servitor pins the exact bytes during preparation. A missing selected file
blocks before launch. The scheduled prompt starts with the pinned roles
and skills under project-relative labels. Stage instructions, the work request
and run-specific metadata follow. Local executors receive ordered entries
in `roles` with `path`, `sha256` and `base64` fields. Skill entries also carry
`"skill": true`.

Use `servitor action show ACTION_ID` to inspect `data.role_binding.matches`,
the ordered files and their bundle digest. Resume preserves the pin. A later
visit resolves its own instructions. Provider session reuse requires a matching
bundle and provider.

### Reassign a pinned activity

Use the current `data.launch_id` from the action record. For a scheduled run
already in flight, pause the controller and stop the outgoing run first.
A claimed activity awaiting launch or one with a failed scheduled run can be reassigned
directly. A local executor can be reassigned before launch or after a durable
executor error. An uncertain local outcome remains blocked for inspection.

```sh
servitor action reassign ACTION_ID --expected-launch LAUNCH_ID --provider copilot
```

For a local activity, use `--executor PATH` instead of `--provider`. Omit
both to keep the current adapter or executable. Resume the controller if
paused. The original activity and Work stay in place. The controller fences
the outgoing launch, transfers the queue claim to the new launch, and
supplies the same pinned role bundle. Repeating the request with the same
expected launch and inputs returns the same replacement launch ID.
Reassignment keeps the current Telos execution. The replacement launch owns
the transferred claim and supersedes any previous retry token.

## Workflow Retry and recovery

A failed controller action appears with **Retry** on its workflow node and in its details. In the Project directory, copy `retry.command` from the failure event or run the following to find the command again.

```sh
servitor action list --state failed
```

Check the instance and blocker before running the command. The same command appears in `servitor status`, `servitor action show ACTION` and the visit in `servitor trace --instance ID` while the retry is available. It includes the numeric visit sequence, the controller's current attempt token and a stable operation ID. The provider attempt ID in `run progress` is for inspecting the provider and reconciling usage.

Retry waits up to three seconds for a controller step to release the Project lock. Exit 75 means the lock remained busy and no retry started. Reuse the operation ID after that timeout or a lost acknowledgement. An ordinary retry preserves the workflow visit, pinned inputs, and role instructions. Its new attempt links to the old one.

The canvas shows the latest provider progress in the execution inspector. After ten minutes of running, an attempt also appears under **Notices** with its elapsed time and latest observation. A silent adapter may still be working. A full or unavailable progress log limits what Servitor can report. The notice has no effect on execution.

A delivery check can lose its runner before the scheduler confirms the launch has ended. If the investigation blocks, **Retry** rechecks that original launch. The canvas labels this action **Repeat check** when the previous launch has settled and the check is eligible. Once it has settled, a scheduled read-only delivery check can run again with the same candidate and pinned inputs. This requires a check without a task workspace, external effect, publication or explicit recovery verifier. The new attempt retains the failure and investigation history. A proposed result from the investigator alone cannot verify a delivery. An interrupted resource reservation may still need [reconciliation](resources.md#reconcile-a-gap).

Retry and verified resume start a new execution for managed Work. Inspect
`data.previous_attempts` for the previous launch's failure and workspace
revision. A verified checkpoint becomes `data.required_workspace_revision`
when opening the workspace. The replacement records its own
`data.workspace_revision` only after a checkpoint succeeds.

Older delivery failures may already have advanced a workflow to a blocked visit. [DeliveryRetry](../lib/DeliveryRetry.pm) checks the original project authority, Work revision, specification, delivery target and manifest. It selects the failed child, any dependents cancelled by that failure, and the parent if dependency reconciliation blocked it.

[WorkflowStore](../lib/WorkflowStore.pm) appends a compensating transition for each selected instance in one transaction. Each transition returns to the source of the immediately preceding operation at the expected visit. A reserved or stale member prevents the whole batch from committing. History retains the original failure and cancellation receipts.

The project, compensation name and operation ID identify the batch. Replay must match the complete set of instances, sequences, prior operations, states and references. An exact replay leaves later visits untouched. This internal operation has no public command for reversing arbitrary transitions.

The workflow commit, reopening a Telos admission and recording the replacement controller attempt are separate steps. If interrupted after the workflow commit, the controller replays the saved request and completes the remaining steps. The replacement still needs its retained workspace checkpoint and ordinary resource admission.

Servitor queues an investigation when an invocation or external effect may have completed without a usable result. The investigator inspects the recorded inputs, result or logs, and available workspace evidence. A failed investigation leaves the original node in place with a reason and a retry action. If an investigator requests operator evidence, the response starts a new investigation of the same original attempt. Respond from the canvas or through `workflow decision respond`. A workflow can also declare choices that advance a visit.

Select the recovery provider for the whole project with `recovery.provider` in `.servitor/workflows.json`. A file containing just `{"version":1,"recovery":{"provider":"investigator"}}` is valid. Adapter names follow the usual lookup rules and the default name is `codex`. To use a [named profile](executor.md#dispatch-an-executor-profile), set `{"version":1,"recovery":{"executor_profile":"reviewer"}}` instead. Set only one of `provider` and `executor_profile`. The controller pins the investigator's route separately from the original visit when each investigation is queued. A project adapter used for recovery receives `SERVITOR_RECOVERY=1` and runs in an evidence directory. It must honor the inspection-only contract. The bundled Codex adapter runs recovery with a read-only sandbox. The bundled Copilot adapter provides inline evidence and uses a tool allowlist with no tools for recovery.

Each executor stage can declare a `recovery` object in its policy.

| Field | Behavior |
| --- | --- |
| `read_only` | A settled failed invocation without a managed writable workspace can be retried directly. The bundled adapters restrict tool access for this stage. |
| `instructions` | Adds inspection instructions to the recovery request. |
| `verify` | Pins a project executable. Servitor invokes it with `verify` and a JSON request containing the finding, pinned refs, original attempt, and available checkpoint. |
| `resume` | Allows automatic continuation when the verifier confirms the exact recorded workspace checkpoint. |
| `decision` | Supplies the normal decision choices and target transitions for an investigator's question. Without a declared decision, the operator can provide evidence for another investigation. |

A verifier returns `{"verified":"completed","result":{"outcome":"ok","refs":{}}}`, `{"verified":"retry"}`, or `{"verified":"resume","checkpoint":"REV"}` after checking the evidence. Servitor checks recovered results against the original outcome contract. A recovered candidate submission must match the checkpoint retained for the failed attempt. Resume requires the investigator, verifier, failed attempt and current workspace to agree on the same revision. The workspace must still be open and have no owner. A mismatch blocks recovery. With automatic resume disabled, a verified checkpoint remains available for an explicit retry. Git and external effects use their existing observation and conditional application contracts. The investigator's report remains visible on the action.

## Integration and recovery

### Choosing evidence for Git publication

By default, the two transitions into publication supply a `report` followed by a
`verdict`, each with the same `candidate`. The stage names are arbitrary.
Retries that stay in the publication state with that candidate retain the pair.
The workflow decides which outcomes may advance. Work-bound evidence must
apply to the same Work revision.

A project can instead designate one result from its own executor. For example,
the following stage accepts an `observation` from the transition into `ship`.

```json
{
  "ship": {
    "publish_ref": "refs/heads/preview",
    "verification_ref": "observation",
    "outcomes": {"integrated": "finish"}
  }
}
```

With `verification_ref`, the incoming transition must carry both the candidate
and the selected ref from a recorded result under the pinned policy. The
publication cites that operation and returns the selected value as
`verification`. Accumulated refs, a copied transition without its producing
action, and a result for a different candidate or Work cannot supply it.
A new visit needs its own incoming result. Recovery of a write on the same
visit uses its recorded intent.

The project controls which paths reach this stage. Route a disputed outcome
to whatever follow-up the project needs. Servitor passes the selected value
through without scoring it or interpreting its contents. This option delegates
the evidence decision to the project. It does not establish independent
review on its own. The bundled delivery workflow retains its existing checks.
See the [real Git example](../tests/project-publication.t) for a project that
reproduces a disputed observation before authorizing a preview.

### Writing and recovering a branch

The built-in publication stage fast-forwards an existing local branch with
no checkout. It records the expected target commit and uses Git's
compare-and-swap ref update. A
retry recognizes a candidate already contained in the target. A divergent
target blocks the action so the project can prepare and review a new
candidate. Before publication Servitor reserves the Workflow visit for the configured
transition. Cancellation can win before the reservation. Once reserved, the
publication and its receipt can finish across a controller restart. A confirmed
conflict before the write releases the reservation so an operator can retry
or retest. If Git cannot verify ancestry or inspect the target, Servitor
keeps the reservation for recovery. After a failed update command, Servitor
reads the branch again. If it contains the candidate, Servitor records the
receipt without repeating the write. Otherwise recovery must establish the
outcome before retry.

The mapped transition can require `candidate`,
`integrated_commit`, `target_revision` and `verification`. If the branch
already contains the candidate, `target_revision` reports the observed
branch tip and `integrated_commit` identifies the approved candidate.

Queue submissions replay by key, and queue claims replay by the action's
token. A superseded dispatch withdraws its pending item or closes its own claim and cancels any open Telos execution. Preparation failures are recorded against their visit and independent work continues. The local runner records the launch request and uses a durable start
marker to fence executor entry. If the executor has entered and dies without
publishing a result, Servitor reports the uncertain launch as blocked. It
keeps the original attempt available for inspection. Use the existing queue
override and Workflow operations for operator recovery of abandoned work.
The runner is a detached local process. Deploy a service with executor
lifetime in mind when configuring how its process group is stopped.

### Executor entry

The local runner and scheduled provider guard check the workflow visit,
queue claim and current controller launch before entry. A managed task also
requires open Work and an open workspace owned by that action, with the
workspace gate pointing to the current launch directory. An outgoing launch
loses eligibility when reassignment starts, even before the queue token changes.

Recovery runs use the active investigation ID and original visit. They do
not need the failed executor's queue claim. These checks happen before
entry and do not stop an executor that has already started.

## Inspection

```sh
servitor status
servitor action list --instance delivery-42
servitor action show ACTION_ID
servitor action history ACTION_ID
servitor event list --after CURSOR
```

Inspection emits JSON lines and works while the controller runs. Events are
committed with their state changes. External observers can consume them by
cursor. Hook execution can be added as a separate consumer. State and local
run artifacts live under ServitorCLI's state directory.

The [delivery workflow](delivery-workflow.json) defines the branches.
`prove tests/servitor.t` exercises a locally isolated delivery, including a
failed test, review rejection, pinned work handoff, Git publication, lost
receipt replay and foreground reconciliation.

See the [workflow examples](workflow-examples/README.md) for a project that used scheduled providers, a test command and a release command in the same workflow.

## Task workspaces

Each Telos task gets one workspace. A Git project defaults to a linked,
detached worktree. Other projects configure an executable provider. If the
provider is missing or fails, the action blocks before executor dispatch.
Visits without a task reference use the policy checkout.

Configure the provider once in `.servitor/workspace.json` in the
project root (the main checkout for linked Git worktrees). For example:

```json
{"provider":"git","options":{"remote":"origin"}}
```

Omit `options.remote` for local Git storage. Provider-specific options are
passed through to the executable. Relative executable paths containing a slash
resolve from the project root. Optional `source`, `source_ref` and
`revision_ref` configure initialization. The Git provider defaults to HEAD
on first open. Each task keeps its original provider settings across visits.
Move legacy workflow-level workspace settings into this project file before
starting new instances. Previously acquired tasks keep their stored settings.

The outgoing run and its tracked scheduled jobs drain before checkpoint.
Independent runs using the task directory serialize. An executor that queues
a child for the same workspace must return before that child can run. Join
ordinary subprocesses before returning. A missing executor receipt keeps
the workspace available for recovery.

The Git checkpoint snapshots working-tree contents, including new non-ignored
files, in a private ref while preserving the original checkout and index.
Git ignore rules apply to new files. Remote handoff transfers file contents;
staging layout, ignored files, and machine-local configuration stay on the
originating machine. Pushes use an expected remote ref value. An offline
remote delays handoff, and divergence is reported for operator resolution.
The acknowledged revision appears in `servitor workspace list`, in the action,
and as the `workspace_revision` reference on its Workflow transition.

A receiver with a clone of the same repository and access to the named remote
can materialize the receipt with the provider command below. Supply the same
Telos task ID and initial source along with the acknowledged revision.
A receiving project may set `revision_ref` to the Workflow reference carrying
that receipt. The caller coordinates host assignment so one controller owns
dispatch for the task at a time.

```sh
servitor workspace open < handoff.json
```

```json
{"task":"TASK_ID","source":"INITIAL_COMMIT","revision":"ACKNOWLEDGED_COMMIT"}
```

Providers implement `open`, `checkpoint`, and `remove`. Each reads one JSON
request on stdin and emits one JSON receipt on stdout. Open returns `cwd`,
checkpoint returns `revision`, and removal returns `{"state":"removed"}`.
Failures exit nonzero and report a reason on stderr.

### Candidate submission

When the worker returns an outcome mapped to `submit_candidate`, it can return
`{"outcome":"ok","refs":{}}`. The controller drains the writers and asks the
provider to checkpoint with an immutable `candidate_key` for this submission.
The provider must retain that exact revision and acknowledge the key before
Servitor records the candidate in the queue result, Telos evidence and
Workflow transition. A worker-supplied candidate must match that receipt.
For another workflow, the producing stage can set `candidate_transition`
to its submission edge. Testing and review continue to identify the candidate
they received. Their ordinary checkpoints leave the submitted revision pinned.

Git reuses HEAD when clean or snapshots working files in a private commit.
The worker's HEAD and staging layout are preserved. Each submission has an
immutable `refs/tags/servitor/candidates/` tag locally and, when configured,
on the remote. These tags survive task cleanup so historical reviews can
resolve their candidate. The existing Git publication stage fast-forwards
the exact approved revision.

On Telos acceptance or supersession, Servitor records removal intent, waits
for outstanding use, then removes the task worktree, private ref, and configured
remote task branch. Other workflow instances can remain active. Cleanup
preserves foreign paths, unpublished edits, and commits without a retained local
branch or tag. Git-ignored output inside the task checkout is discarded during
cleanup. Commit files that need to survive or save them at the project's artifact
location outside the task checkout. `servitor workspace list` shows the
owner, last checkpoint, and any cleanup blocker. The controller reports a
blocker when it first occurs or changes, and checks an unchanged blocker
again after one minute. Cleanup resumes once the blocker is resolved. If only
remote deletion failed, retry continues after the completed local cleanup.

### Return after a project check

A project-authored workflow can offer a check as an outcome of a provider visit.
The executor returns that outcome and ends its turn. Servitor checkpoints the
candidate, runs the check and routes the result through
the workflow. The executor can still choose an ordinary inline outcome.

For example, add these states to a policy for a workflow with Git-backed Work.
Use the absolute executable path from your host and supply the project's own
test arguments.

```json
{
  "work": {
    "provider": "codex",
    "prompt": "To run the project tests, return test and end this visit. On return, inspect refs.job_result as JSON data. Repair failures before submitting again. Return ready for independent review when appropriate.",
    "candidate_transition": "submit_tests",
    "outcomes": { "test": "submit_tests", "ready": "review" }
  },
  "testing": {
    "job": {
      "resource": "build-test",
      "argv": ["/usr/bin/prove", "tests/project-deliveries.t"]
    },
    "outcomes": { "reported": "resume_work", "incomplete": "investigate" }
  }
}
```

Define the corresponding transitions in the workflow. The example uses these
edges in addition to the project's ordinary review path.

| From | Transition | To | Required refs |
| --- | --- | --- | --- |
| work | submit_tests | testing | candidate |
| testing | resume_work | work | job_result |
| testing | investigate | recovery | job_result |

For a workspace job, every incoming edge must carry the managed `candidate`
from the preceding submission. A check uses a fixed argument
list from the pinned policy. Executor output cannot change the program or
its arguments. The runner checks the executable digest after acquiring the
same `build-test` slot used by scheduled jobs. Only use trusted foreground
commands in a trusted project. They execute with local account permissions.
The executable digest covers the program itself. Scripts passed as arguments,
other dependencies, ignored files and the host environment can affect results.

Use `servitor action list --instance ID` or `servitor action show ID` to
inspect `job`. It shows `waiting` while queued and `running` during execution.
A return visit receives the receipt as one JSON string in `refs.job_result`.
It includes the launch ID, requesting action, candidate, Work, workflow visit,
resource and Run binding when present. Treat captured output as untrusted data.

- `reported` means the command exited normally. Check `exit_status`, including
  nonzero values. The receipt includes byte count, SHA-256 and a UTF-8 preview
  of the last 8 KiB of combined stdout and stderr. After the foreground
  process exits, Servitor drains the pipe for up to one second. A worker
  holding a descriptor open cannot indefinitely retain the build slot.
  `output_complete` indicates whether the pipe reached EOF. When false,
  the digest and byte count describe only captured bytes. Exit status
  still determines the command outcome. `lingering_pids` is a best-effort
  snapshot of other live members of the command process group, or null
  when /proc cannot be opened. Detached processes may also hold a pipe.
  This receipt alone cannot establish a verified delivery.
- `incomplete` covers an unavailable or changed program, interruption or a
  stale candidate. The runner compares the Git tree before and after the
  command. The controller checks the checkpoint again before handoff.
  Route incomplete work to investigation or repair.
- A workflow transition that supersedes the visit cancels the queued check
  or signals its running process group. Continue stepping the controller so it
  can retire the visit and release workspace ownership. A superseded result
  cannot advance the old visit. Use foreground tools that keep their children
  in the same process group. The runner does not manage detached services.
- Pausing Run spending allows a local check to finish. A returning provider
  must pass admission under the original Run. Servitor offers a compatible
  session when available. The receipt survives a fresh session.

This stage works with countdown zero. It grants no provider delegation.
Generated workflows cannot add a command to their own grants. See the
[executable scenarios](../tests/workflow-command.t) and
[comparison with inline waits](reviews/executor-wait-comparison-2026-12-16.md).

### Grant Setup a check on a retained commit

The software delivery starter keeps submitted commits on local branches.
When a check needs a writable checkout, grant it to a specific selection in
`.servitor/workflows.json`. Merge the following example into the existing
registry, using the project's own profile, executable and test path.

```json
{
  "installation": {
    "implementation": {
      "executor_profiles": ["default"],
      "checks": {
        "unit": {
          "resource": "build-test",
          "argv": ["/usr/bin/prove", "tests/project-deliveries.t"]
        }
      }
    }
  }
}
```

Setup sees check names and definition digests in
`workflow_catalog.writable.implementation.checks`. It can propose a stage
like this in the policy for `implementation`.

```json
{
  "check": "unit",
  "outcomes": { "reported": "inspect", "incomplete": "repair" }
}
```

Define both transitions and their destinations. Each transition into the
check must require `candidate` from the immediately preceding scheduled
provider. The provider submits the full commit ID without a managed Work
workspace. Keep that commit reachable from a local branch or tag. Outgoing
transitions can require `candidate` and `job_result`. Inspect the exit status
on the reported route and preserve independent delivery verification.
Return to the implementer when it needs to interpret the result, or
[send a passing check directly to verification](#send-a-passing-check-directly-to-verification).

The project controls the command. A generated stage can specify only
`check` and `outcomes`. An installer can use a grant only while its pinned
and current definitions agree. Changing a referenced definition changes
the catalog revision. Already selected visits keep their pinned policy.
Project-authored workflows can also specify `"source": "retained"` inside
a direct `job` declaration. Omitting `source` uses the managed workspace.

After acquiring the shared slot, Servitor fetches the exact commit into
a temporary, depth-one repository without initializing submodules. Moving a
branch never substitutes another commit. Servitor checks reachability before
and after execution and again before queue settlement. Loss of reachability
at any of these checks makes the result incomplete. Keep build products
ignored or clean them up before exit. Changing the checked-out commit or
source tree invalidates the result.

The private checkout isolates ordinary Git operations. The command still
has the local account's permissions, including access to other directories.
Grant only trusted commands on trusted source. See the
[retained check trial](reviews/retained-checks-2026-12-16.md).

### Send a passing check directly to verification

If the exit status decides where to go next, use three outcomes instead of
`reported` and `incomplete`. For example, with the grant above, add this stage
to the software delivery policy.

```json
{
  "suite": {
    "check": "unit",
    "outcomes": { "passed": "inspect", "failed": "repair", "incomplete": "repair" }
  }
}
```

Add `suite` to the state list and `"test": "run"` to the implementer's
outcomes. Keep its original inline `submit` route. Add these transitions.

| From | Transition | To | Required refs |
| --- | --- | --- | --- |
| implement | run | suite | candidate |
| suite | inspect | test | candidate, job_result |
| suite | repair | implement | candidate, job_result |

Use `passed` for exit zero, `failed` for other normal exits and `incomplete`
when the check could not produce reliable evidence. A failed check can take
a separate diagnosis route if needed. Avoid mixing `reported` with the split
outcomes. The two-outcome form still returns every normal exit for inspection.

The verifier uses the most recent submission in transition history. Inline
submissions carry [a retained `test_run` report](#retrieve-a-test-report). A direct transition supplies a JSON string in
`job_result` with the exit status, check name, command output summary and
candidate. Earlier submissions can leave old values in the combined refs.
Check the current receipt against the committed source and independently
probe the Spec's obligations.

Servitor checks the retained job's identity and receipt before settling the
queue. A missing or mismatched receipt takes the incomplete route. During
delivery assessment the controller also checks the applied job, exit status
and continued reachability of the commit. A passing provider assertion cannot
override failed evidence. The verifier still needs Run admission. A pause
holds it even when the local check has finished.

`servitor project deliveries` records the originating action as `job_basis`
through consecutive delivery checks on that submission. Inspect it with
`servitor action show ID`. A new submission establishes a new basis.
See the [comparison and failure cases](reviews/direct-verification-2026-12-16.md).

## Decision evidence and applicability

`servitor decision list [--subject REV] [--work REF]` returns controller decisions about a candidate. The subject, applicable Work and spec revisions, latest spec revision observed at decision time, policy digest, executor identity, evidence ID and basis operations travel together. Findings and verdicts are in the action's durable result. For integration the basis identifies the specific test and review transitions. Historical actions without a decision row retain their original records. An optional `telos work accept --authority REF` records the caller's stated authority alongside the rationale. Authentication and grants belong to the host.

The built-in branch publisher admits the tested, reviewed candidate under the pinned Work revision. A spec revision published later does not change that scope. To admit a replacement or combined revision under revised Work, take the workflow's retest path with the new candidate and Work reference, test it and review it. The receipt includes the actual observed target revision when a replay finds the candidate already contained in the branch.

## External publication

A local stage can declare an inspectable effect. The adapter path is resolved from the policy checkout and its digest is pinned. For GitHub publication, copy the [bundled adapter](../effect-providers/github-release) into the project or supply its installed path. Configure a `published` outcome and carry the approved candidate on the incoming transition.

```json
{
  "effect": {"adapter": "./.servitor/publish", "target": "OWNER/REPOSITORY@v0.1.0"},
  "outcomes": {"published": "publish_release"}
}
```

Before reserving a visit, Servitor checks that the mapped transition can
advance with the receipt's `candidate` and `release` references. A missing
transition or an additional required reference blocks preparation. A null
mapping retains the result without advancing. Required and optional effect
inputs must use distinct names. An older pending action can still reconcile
an existing receipt and must pass the transition check before a new write.

Use `initial.NAME` as an effect input source to bind the original instance value, even if a later result uses the same name. An ordinary name still reads the accumulated visit references.

To restrict publication to reviewed text, set `approved_input` to the required input key, such as `body` in the [Spec workflow](../workflows/spec.json). The preceding decision must show that text as its preview, use its UTF-8 SHA-256 digest as the subject and bind the selected choice's subject to `candidate`. The controller verifies the resolved decision, instance, visit, operation, preview and digest before reserving the effect. The intent carries the approval ID.

The controller reserves the visit and records the operation ID, target, candidate, policy and precondition before applying the effect. Each invocation receives the same intent on stdin. The adapter implements two operations:

- `observe` reports `{"state":"absent"}` only if a conditional attempt is safe. `present` must include the exact target, candidate and a nonempty release reference. `conflict` identifies an incompatible destination. `unknown` means the outcome cannot be established.
- `apply` conditionally creates the requested result and returns a receipt in the same format. The controller persists `effect_observing` immediately before invoking `apply`. From that point the controller only calls `observe` for this intent. The adapter must protect against races at the destination.

The built-in [coordinated repository repair](telos-workflow.md#coordinate-repairs-across-repositories) uses a separate local protocol. The controller records a prepared plan, then may advance one pending branch per step after checking all inputs and receipts. Recovery follows the same plan. Every member must have a matching Git receipt, so `effect confirm` is unavailable. Abandoning a partial set leaves its published commits intact.

The GitHub adapter publishes a lightweight tag and fast-forwards main in one non-forced push, creates the release, then observes the tag and release. It needs Git credentials for the named repository and an authenticated GitHub CLI. A tag at a different revision or a draft occupying the release is a conflict. An inaccessible destination leaves the action blocked. The ability to inspect a release by tag assumes that the repository controls who may move that tag.

If the write acknowledgement is lost, the controller schedules up to three observations after 1, 5 and 30 seconds. A restart in `effect_observing` without a timer checks immediately. A matching receipt completes publication. Even an apparent absence after dispatch leaves the outcome uncertain. A conflict parks immediately. Exhaustion parks the visit in `recovery_blocked` with its reservation and observation history intact. Retry requests one more observation. This also covers a crash between recording dispatch and starting the adapter, when the destination may genuinely be empty.

If observation is unknown and an operator has independently established success, `servitor effect confirm --id ACTION --target TARGET --candidate REV --release REF --authority REF --reason TEXT` records an attributed receipt. The target and revision must match the intent. Inspect the action for the observation, intent and receipt. If access returns during backoff, reconciliation is automatic. After the budget runs out, use Retry when access returns. To retire a blocked intent, use `servitor effect abandon` with the same ID, target, candidate, authority and reason. The controller releases the reservation and leaves the visit available for a project-specific recovery transition. The disposition makes no claim that the external operation succeeded or failed.

## Hand off a result to another workflow

Use a `handoff` stage when the source has finished its part and a project workflow should continue the same Run. The stage takes no worker. Place it after a result or operator decision. Its named transition must end at a terminal state. A single destination can require `successor` and `selection`.

For example, the following entry in `policy.states` sends the incoming draft to the project selection `review` in `.servitor/workflows.json`.

```json
{
  "send": {
    "handoff": {
      "selection": "review",
      "transition": "sent",
      "inputs": {"brief": "initial.brief", "candidate": "result.draft"},
      "optional_inputs": {"notes": "result.notes"}
    }
  }
}
```

Each key names an input on the new instance. `initial.NAME` reads the source's original inputs. `result.NAME` reads only the transition that entered this visit. A missing required input aborts the transaction. An absent optional input stays absent. The source's Run binding is inherited directly, including when there is no binding. Project defaults and result fields cannot grant a new budget.

For independent destinations use `targets` with at least two distinct selections. Give each its own `inputs` and optional `optional_inputs`. The terminal transition can require `successors`, an ordered JSON list of the created instances and selections.

```json
{
  "handoff": {
    "transition": "dispatch_both",
    "targets": [
      {"selection": "repair", "inputs": {"request": "result.request", "spec": "initial.spec"}},
      {"selection": "review", "inputs": {"brief": "initial.brief", "proposal": "result.proposal"}}
    ]
  }
}
```

The controller pins all destination policies during preparation. `workflow successor start-many` creates the instances and closes the source in one transaction. If a required binding is missing on any destination, none start. Retrying the same operation recovers the original instances. Each can progress independently within the same Run. Use [child workflows](#child-workflows-and-joins) when the parent must wait for results.

To request a correction, route the review decision to a handoff selecting the drafting workflow. Map `previous` to `initial.candidate`, `feedback` to the decision's `result.note`, and `brief` to `initial.brief`. This opens a fresh instance with the earlier draft and feedback. Prior reviews and drafts remain intact.

Run `servitor workflow check SELECTION` on each selection. It checks the handoff edge and resolves the immediate destination. The controller pins the destination definition and policy when it prepares the handoff. Later edits can affect future handoffs. The low-level `workflow successor start` operation commits the terminal transition, input bindings, Run attribution and successor together. After interruption the controller replays the prepared action and records the destination policy before dispatch. A competing transition retires a stale request.

Follow `refs.successor` on the terminal transition or inspect `instance.predecessor` in `servitor executor trace INSTANCE`. The predecessor identifies the source instance, incoming sequence and operation, input bindings, selection and destination policy digest.

### Opening a question at handoff

A receiving workflow can expose an operator decision as an alternative starting point. For example, [Telos](../workflows/telos.json) declares `"decision_entries": {"interview": "clarify"}` at the top level. A handoff can use `"selection": "telos", "decision_entry": "interview"` to show the question immediately. Ordinary intake still starts at `interpret`.

The sending policy must bind all references used by the prompt, subject and preview in required `inputs`. The entry must name a declared nonterminal decision. Executor stages, terminal states and delivery reviews are ineligible. Run `servitor workflow check` on both selections after editing. The chosen starting state is part of the pinned definition, and the entry name is part of the replayed bindings. The operator response is the first transition in the receiving workflow.

## Child workflows and joins

For a project-specific planning loop, register each child at the parent visit that requested it. The caller supplies a stable child ID, pinned definition, expected terminal state, optional required terminal result refs (`--require NAME=VALUE`), and initial refs. Registration and instance creation share one Workflow transaction. Retrying the identical request recovers the child. A child ID cannot be rebound to a different parent, visit, definition, inputs or condition.

```sh
servitor workflow child start --id campaign --expected 1 --child engine \
  --definition delivery --revision 1 --until done --ref "work=$work"
servitor workflow child list --id campaign --expected 1
servitor workflow child join --id campaign --expected 1 --child engine \
  --operation-id assemble-1 --name assembled --ref "integrated=$revision"
```

List every registered child in the join (repeat `--child`). The caller decides when the plan is complete. A join checks exact membership and terminal conditions and advances the parent atomically. Its transition includes a `children` reference containing the terminal state, sequence and final transition refs of each child. Replaying a join returns the same receipt. A joined child names the consuming parent operation in `child list`. An unexpected terminal outcome is visible as failed. Independent requests may still start. If the parent leaves the visit by another edge, its child requests remain inspectable as closed; the caller can decide whether to reuse or cancel outstanding work.

Leave waiting visits unbound in the controller policy. No executor is allocated to wait for a child or an operator. An external operator response uses `workflow transition apply` with the original instance, expected sequence, stable operation ID and answer reference. A late answer cannot advance a newer round.

See the [ownership contract](ownership.md) for the distinction between workflow completion, Work acceptance and release publication.

## Project workflow entry points and publication subscriptions

Select project workflows in `.servitor/workflows.json`. A workflow artifact with a `composer.submitted` trigger appears in the canvas workflow picker. Set `entry_points.composer` to choose the initial selection and trigger. With no configured default, the composer starts the bundled interview through its declared trigger.

```json
{
  "version": 1,
  "entry_points": {"composer": {"selection": "intake", "trigger": "intake"}},
  "workflows": {"intake": ".servitor/workflows/intake.json"}
}
```

An artifact declares `version` 1, an `id`, a Workflow `definition` object, and the controller `policy` with its stage settings. A composer trigger declares the prompt, attachment support, and input bindings. The bundled interview binds `text` to `brief` and resolves revision inputs from the pinned spec. `servitor project composer` lists available triggers. Submissions are acknowledged when they enter the durable queue, including while dispatch is paused. A controller step creates the workflow from its pinned submission. Optional `subscriptions` start instances from durable events. Run a controller step after selecting a workflow to activate its subscriptions for future events.

Select `builtin:telos-interview` to use the [bundled interview artifact](../workflows/telos-interview.json) explicitly, or copy it to change its stages or provider. Existing `entry_points.brief` selections also set the composer default when no `entry_points.composer` is configured. The `servitor project brief` command continues to use `entry_points.brief`. It waits up to three seconds for a controller step to release the project lock. If the lock stays busy, the command exits with status 75 before starting a brief. Retry with the same input and ID. See the [composer trigger contract](plans/telos-composer-workflows.md).

```json
{
  "subscriptions": [{
  "id": "published",
  "event": "telos.spec.published",
  "version": 1,
  "require": ["subject"],
  "inputs": {"spec": "subject"}
  }]
}
```

Inspect publications with `servitor telos event list` and subscription outcomes with `servitor project subscriptions`. A project workflow can publish a spec through the `builtin:telos-publish-spec` effect. Bind the effect's `inputs.body` and `inputs.title` to workflow refs for a new spec. For a revision, bind `inputs.body`, `inputs.spec_id`, and `inputs.base_revision`. The stage's incoming transition carries the pinned `candidate` and its `published` outcome receives the exact spec ref as `release`.

A publication subscription can map `title`, `body`, `authority` and `contracts` from the exact published revision and require `approval`. Map `reconciliation` to include a [snapshot of earlier Work and evidence](telos-workflow.md#reconcile-a-changed-specification) at subscription intake. Add a stable `consumer` name to share one start per project and publication across renamed or copied subscriptions. Without it, each selection and subscription ID consumes events independently. The [Setup example](telos-workflow.md#add-setup-after-approval) uses these bindings.

Use `"routing": "exclusive"` with a named consumer to take responsibility for matching publications. Required fields include the subscription's inputs. The optional `unless_present` list excludes events carrying any listed event field. Derived document fields such as `body` and `title` are available on every publication and cannot be exclusions. Only one exclusive consumer and match rule can be active per event source. A conflicting declaration fails activation.

Ordinary subscribers record matching events as ignored. Mark a separate observer with `"routing": "independent"` if it must receive those events too. Other events continue to follow each subscription's own filters. Activation pins these rules to the event range, so removing or adding an exclusive consumer leaves earlier events on their original route.

The [bundled delivery artifact](../workflows/telos-delivery.json) uses the same start mechanism. Its subscription binds the published spec revision and admission to the `telos.delivery` preparation operation. That operation checks the approval and target lane and supplies the source commit and gaps before the instance starts. The selected artifact supplies the parent and child definitions and stage policies. The subscription receipt links the publication to the batch even if the controller restarts between recording intent and acknowledging the start.

### Observing a quiet project

Two workflows can subscribe to the same `project.quiescent` event. Include this entry in each artifact's `subscriptions` array.

```json
{"id":"quiet","event":"project.quiescent","version":1,"inputs":{"basis":"snapshot"}}
```

A local executor can read `refs.basis` from its request and run `"$SERVITOR_CLI" project snapshot --ref "$basis"`. The snapshot contains the facts at the offer, including ordinary workflow visits, initial inputs and transition results. A result tuple is `["result", instance, sequence, name, value]`. Use the snapshot for a repeatable comparison. A fresh [executor trace](executor.md) can contain later transitions.

The [two-observer example](../tests/observer-judgment.t) records costs, repeated failures and operator questions as project-defined measurements on successful runs. Two project executors weigh them differently and record their own recommendations. No failure, recovery grant or built-in scoring rule is required. Inspect `servitor project subscriptions` for the shared snapshot ref and the separate instance IDs. Observer visits and their ordinary reports do not wake each other. A new measurement changes the snapshot. Advice on its own starts no follow-up.

### Declaring terminal outcomes

A workflow definition may give terminal states an explicit meaning for the CLI and canvas.

```json
{
  "initial": "checking",
  "states": ["checking", "sealed", "shelved"],
  "terminal": ["sealed", "shelved"],
  "terminal_outcomes": {"sealed": "succeeded", "shelved": "blocked"},
  "transitions": [
    {"name": "finish", "from": "checking", "to": "sealed", "requires": []},
    {"name": "defer", "from": "checking", "to": "shelved", "requires": []}
  ]
}
```

Keys must be declared terminal states. Values can be project-specific names. `workflow instance show`, `workflow instance list` and `executor trace` expose the terminal `outcome` alongside the original state. The graph exposes `workflow_status.outcome`. The canvas groups `failed`, `blocked` and `rejected` under Blocked, `cancelled` under Cancelled and other terminal outcomes under Completed. An unrecognized state without a declaration displays **Unknown outcome**. Existing state-name conventions still apply where the mapping is omitted.

The definition revision pins this mapping. Only the terminal list determines whether execution ends. A reported success cannot grant access, supply missing evidence or satisfy a child join that required a different state or result. Workflow commands upgrade the local workflow database to schema 8. Older instances keep their prior interpretation.

## Check a workflow before submission

```sh
servitor workflow check quality
servitor workflow check quality --probe auditing
servitor workflow check quality --probe auditing --refs-file fixture.json
```

Pass a selection from `.servitor/workflows.json` or a bundled workflow name such as
`builtin:telos-interview`. The check validates the workflow and child definitions,
policy stages, transition bindings, required reference names, and adapter availability.
It emits one JSON report and exits nonzero when a check fails.

For a stage with [`executor_profile`](executor.md#preview-an-executor-profile), the report
lists all configured routes in order. Static validation checks even the last
fallback. Use `servitor executor resolve NAME`
to inspect the first installed route outside paused resources.

The optional startup probe runs one local executor with a synthetic visit in a
disposable snapshot of a Git checkout. It requires Bubblewrap, Linux namespaces,
and Node.js. The probe includes tracked and unignored working files, uses isolated
Servitor state, and has no network access. A refs file can supply additional synthetic
inputs as a JSON object of string values.

The supported startup boundary is Servitor's Copilot SDK launcher. The probe
exercises its actual result-contract reader, then stops before importing the SDK
or launching Copilot. Each stage reports whether it was validated and whether its
startup was exercised. A probe that stops early or uses a different adapter path
reports that it did not reach the supported boundary.

### Check delivery capabilities

Run `servitor workflow check implementation` in the Project, substituting the installed selection name. The controller also checks the workflow before its first visit and checks the current stage again on later visits. A missing capability leaves the action in `preparation_blocked`. Correct the Project profile and leave the controller running. It retries preparation under the same approval and Run. Earlier charges, including Setup, stay on that Run. Already prepared visits keep their pinned routes.

For Git delivery, the bundled `codex` and `agy` adapters must be able to retain a commit. Servitor exercises the local filesystem restrictions with a disposable repository and reads back the committed file. It leaves the Project index, refs and files alone. This requires a regular writable checkout with its own `.git` directory. The probe makes no model call. It cannot establish that authentication, Project hooks or a particular build will work.

On a new Project, choose [`--git-write` during initialization](#choose-the-initial-project-route). On an existing Project, if you trust the implementation workflow to write the checkout **and its Git metadata**, add `"git_write": true` to its provider entry in the Project's `.servitor/executors.json`. Preserve existing model and effort settings. For example, a route can be

```json
{"provider":"codex","model":"gpt-6.2-sol","effort":"medium","git_write":true}
```

For Antigravity, use `servitor project init Ledger --from receipts --preset agy --git-write`. The adapter uses `setpriv` with Landlock for every session. Commit stages can write the checkout including Git metadata. For a required `test_run`, Servitor adds a private staging directory and copies only the selected, rehashed report into the Project store. Git write executors and all sandboxed read-only planning visits receive `--dangerously-skip-permissions`. This lets agy approve tool calls automatically while keeping `--sandbox` and Landlock enabled. Planning executors, including Telos and Workflow Designer, retain a read-only checkout. Other read-only visits and recovery visits never receive this flag. Independent delivery checks retain session-local permissions for Bash, Git, Node and Servitor. Bash can launch other programs. Landlock limits filesystem writes, without isolating reads or network access. The Git probe tests local writes, leaving CLI authentication and terminal availability for live execution.

See the [live agy delivery trial](reviews/cratesplit-agy-2026-12-22.md) for a large binary report recovered after a verification timeout and automatic retry.

For Codex, the example requests `workspace-write` with the checkout's `.git` added only for stages that need to retain commits. Read-only and recovery calls keep their restrictions. A dedicated implementation profile limits which workflows can request the grant. Granting write access carries the authority to change local branches and configuration. Publishing remains a separate workflow operation.

In the [CrateSplit trial](reviews/cratesplit-2026-12-21.md), this route let the implementation retain its first commit. The separate review route stayed read-only. The [delivery receipt](#map-the-checked-branch-in-a-workspace) supplied the branch and exact commit for opening the result in a Workspace when the implementation had no `main` branch.

For a new workflow, add `"requires_capabilities":["git_commit"]` to the executor profile stage that creates the commit. Servitor also follows candidate transitions back from Git delivery checks and retained jobs to identify producers in existing workflows. Mark additional writers explicitly, particularly in cycles. Passing a commit ID to the next verifier needs no write grant.

For browser tests, prefer a [named check on the retained commit](#grant-setup-a-check-on-a-retained-commit). The report shows its `named_check` after the Project binds the grant. The command runs only once a candidate is submitted. The grant establishes permission, while the actual job result supplies evidence. The read-only verifier still evaluates that evidence.

If a provider itself must launch a browser, declare `"requires_capabilities":["browser"]` on its stage. Include both names when a single visit must perform both operations. Servitor does not infer a browser requirement from prompt text. A trusted custom adapter can declare `"capabilities":["git_commit","browser"]` on its route. These declarations describe existing permissions. They do not change the adapter's sandbox.

Each stage's `capabilities` report lists route errors and checks in profile order. `exercised` means the sandbox retained the test commit. `declared` records the operator's assertion. For compatibility, an adapter without declarations can still handle an inferred Git requirement as `unverified`. Explicit requirements need positive evidence. One route must cover the entire visit. Only eligible routes enter the dispatch plan, subject to normal resource and Run limits. Validation with `--file` remains static.

## Inspect and install workflows

`servitor workflow catalog` returns the project's selections, their source paths, revision identifiers, portable artifacts, optional examples and installation grants. An example stays dormant until selected. The [draft and review example](../workflows/draft-review.json) supports intermediate work. Use the [delivery examples](#choose-an-execution-example) for verifiable outputs. Set `examples` in `.servitor/workflows.json` to a map of names to paths or bundled sources to replace the example list. An empty object hides all examples.

Installation is opt-in. Merge this grant into the registry to let Servitor install or replace the selection named `writing` using only the existing `default` profile.

```json
{
  "installation": {
    "writing": {"executor_profiles": ["default"]}
  }
}
```

With the default example list and a configured profile, try the following in a project where `writing` is unused. This example uses `jq` and `uuidgen`.

```sh
servitor workflow catalog | jq '.examples["draft-review"].artifact' > candidate.json
servitor workflow check writing --file candidate.json
jq --arg op "$(uuidgen)" '{operation_id: $op, selection: "writing", expected: null, artifact: .}' candidate.json > request.json
servitor workflow install --file request.json
```

For a replacement, set `expected` to the exact `workflows.writing.revision` returned by the catalog you used to prepare the edit. An explicit `null` permits creation only. A candidate check compiles in scratch and checks every route without launching a provider. Installation repeats the checks. It accepts a copied, edited or newly authored artifact.

Use the same request file after an interruption. Reusing an operation ID with changed inputs fails. An exact replay returns the original receipt even after another replacement. A stale selection requires reading the new version and making a new proposal with a fresh ID.

### Let a workflow propose changes

Set `"workflow_catalog": true` on a scheduled stage to include a snapshot in `servitor executor context`. Have the executor return a string ref named `proposal` containing the JSON request above, omitting `operation_id`. Declare that ref as required on the transition into this project-owned stage.

```json
{
  "workflow_install": {
    "selections": ["writing"],
    "request_ref": "proposal",
    "installed": "keep",
    "rejected": "revise"
  }
}
```

The controller reads only the immediately preceding result and reserves the visit before writing. Its action ID supplies the operation ID. Declare both outgoing transitions. Each can require the `installation` ref, a JSON string carrying either the receipt or an error. Route `revise` back to the designer for a fresh catalog and corrected proposal. This stage uses no worker and starts no newly installed workflow. The [integration test](../tests/workflow-install.t) includes a complete example.

### Choose workflows from a catalog

A scheduled stage with `workflow_catalog` receives the catalog snapshot, project root and a sample of top-level entries, other active workflow summaries, executor routes, Run balance when bound, and the policy's selectable and writable names. The scheduler still checks live admission. A catalog snapshot grants no authority.

Have the executor return a required string ref containing JSON such as `{"selections":["writing","review"],"rationale":"Draft the guide and check the index independently."}`. Bind this ref to an immediately following stage.

```json
{
  "workflow_select": {
    "selections": ["writing", "review"],
    "request_ref": "plan",
    "selected": "record",
    "rejected": "revise"
  }
}
```

The controller checks for a nonempty list of distinct allowed names. It resolves revisions from the recorded executor request, compares them with the current selections and checks each workflow. Success supplies a `selection` ref with the ordered names, revisions, definitions and rationale. The `rationale` ref also makes the explanation available for display. Rejection supplies a `selection` ref with the error. Both refs contain text, with the selection receipt encoded as JSON. Route rejection back to the catalog stage so it can consider new evidence. By default this records a choice only.

#### Start the selected workflows

Add a `handoff` object inside `workflow_select` to start the chosen workflows together. For example, a project can forward a source document and an optional note from the immediately preceding visit.

```json
{
  "handoff": {
    "inputs": {"document": "initial.document"},
    "optional_inputs": {"note": "result.note"}
  }
}
```

The same [input binding rules](#hand-off-a-result-to-another-workflow) apply to each destination. The selected edge must be terminal and can also require `successors`, a JSON string listing the ordered selection names and instance IDs. Each target must be able to start from these inputs without a subscription preparer. Use independent selections for complementary work. If one task requires another's result, express that dependency within a workflow.

The controller saves the checked definitions and policies with the selection, then installs those definitions. The `workflow successor start-many` transaction starts every instance, inherits the source Run, records predecessor links and closes the source. A failed member rolls back the whole group. Recovery replays the pinned plan and commits all policy bindings before dispatch. Later registry edits apply to later choices. Scheduling and provider admission still govern when the work runs.

### Authority and recovery

- The project grants named selections, profiles and optional checks. A workflow can write only the subset named by its pinned installation stage. A later revocation takes effect before the write. An existing installer cannot use newly added profiles or checks, or a changed check definition.
- Candidates can use granted executor profiles, [named checks](#grant-setup-a-check-on-a-retained-commit), operator decisions, presentation fields and read-only recovery. They cannot add executable paths, direct providers, external effects, publication steps, installation authority or spending permissions. Existing composer triggers and subscriptions must remain identical. A replacement for a workflow triggered solely by stalled deliveries may retain the same installation and selection stages verbatim and keep existing catalog stages read-only. Adding or expanding those privileges is rejected.
- Operator CLI access and project files remain trusted. The executor context rejects direct `workflow install` calls. Restrict filesystem and command access separately when running untrusted programs.
- Servitor stores content-addressed artifacts in `.servitor/installed/`. The receipt's `previous` path preserves the prior artifact even if its original file later changes. To restore it, submit that artifact as a replacement against the current revision. Earlier visits keep their pinned definitions and policies.
- Installers serialize on the `.servitor` directory lock. One rename commits the selection, `installation_heads` and `installations` receipts in `workflows.json`. Preserve these fields and the archive together. Coordinate manual edits with the same lock. A crash before the rename can leave an unselected artifact, which the retry can reuse.

## Inspect delivery against an approved Spec

Use `servitor project deliveries` to see approved publications on the Setup path in the current project. To compare the reported revisions of one Spec in publication order, pass its bare UUID to `--spec-id`.

```bash
servitor project deliveries --spec-id 7ad82faf-d369-4ee2-9a73-7e96b33150b7
```

To inspect one revision, copy its exact `subject` from `servitor telos event list` and pass it to `--spec`. Use one filter per command.

```bash
servitor telos event list
servitor project deliveries --spec telos:spec:7ad82faf-d369-4ee2-9a73-7e96b33150b7:1
```

UUID matching ignores letter case. Repeating `--spec-id` with different IDs is an error. Empty output from `--spec-id` means the current project report has no eligible rows for that ID. An unknown UUID also succeeds with empty output.

Each report identifies the Spec, approval, publisher and publication. When a [delegated technical revision](telos-workflow.md#revise-a-delegated-technical-choice) carries an earlier approval, `approval_spec` points to the original reviewed revision even with an exact `--spec` filter. The publisher, Run and delivery checks belong to the reported revision.

The `workflows` list names the originating selection, pinned revision, execution instance and Run. Follow `checks` in order to see failed submissions, missing evidence, repairs and later verification. Each check identifies its candidate, issuing action, preceding operation, evidence or open gap. Use `servitor executor trace INSTANCE` for the whole history.

A report starts as `incomplete`. It becomes `verified` when every selected workflow has succeeded with a final verified output or its authorized Git publication. A successful intermediate stage, an empty queue or a workflow without delivery checks is insufficient. Inspection checks the local objects again. If a previously verified output is missing or corrupt, the gap reopens in the report and the original evidence remains in history. This does not start new work. Legacy delivery admissions retain their existing accounting.

To see which earlier results still have the same contract scope, run `servitor project reconcile` or select a target with `--revision N`. The [reconciliation report](telos-workflow.md#reconcile-a-changed-specification) includes in-flight Work and late evidence. Historical verification stays attached to the original revision.

### Open or export a verified deliverable

Run these commands from the Project checkout. They work even when its default branch has no commits.

```sh
servitor project deliverable
servitor project deliverable --open ../review
servitor project deliverable --export ../release
```

The first command prints a receipt. The other two create independent copies of the checked commit. `--open` creates a shallow Git repository with a detached HEAD and no remote. `--export` writes only the tracked files. For a stored artifact, use `--export ../guide.md` to save a single file with its digest checked. No command starts the delivered program or publishes a branch.

The default requires one Spec and one verified result on its latest reported revision. An incomplete revision stops the command even if an earlier revision succeeded. Use `--spec REF` for a particular revision. To choose among several outputs or retrieve one verified workflow from an incomplete publication, copy its `instance` from `servitor project deliveries`.

```sh
servitor project deliverable --spec "$spec" --instance "$instance" --open ../earlier
```

The receipt reports the selected workflow's `status` and the publication's `delivery_status` separately. Reading a result leaves every outstanding obligation in place. For a verified repository set, inspect `repositories` and add `--repository NAME` to copy one member. The whole set must still match verification.

Choose a new path in an existing directory outside Git and Servitor metadata. Servitor stages the copy privately and installs it using Linux no-replace rename. Git copies preserve the raw blob contents and executable bits, including files marked `export-ignore`. Checkout filters and archive substitutions do not run. Trees containing symlinks or submodules are refused.

#### Retrieve a test report

For a verified Git commit with a submitted implementation report, use the same Project and Servitor state directory. This example uses `jq` to select the report.

```sh
ref=$(servitor project deliverable | jq -er '.test_run.ref') &&
  servitor executor get "$ref" > report.log
```

The receipt's `test_run` records the submitting action, full candidate ID, SHA-256 reference and byte count. `verification_action` identifies the separate check. For earlier attempts, inspect `workflows[].checks[]` in `servitor project deliveries`. Each check retains its own `verification` and validated `observations`. A timeout can retain the submission even when there are no completed findings.

**For implementers**, run `servitor executor put < report.log` before cleaning up. Use the returned `ref` string as `test_run` alongside `candidate`. This preserves arbitrary bytes. If the executor cannot write to the artifact store, return the report text inline. Servitor stores that text as UTF-8. Include the commit ID, commands, exit statuses, results and gaps. Never submit just a filename. The controller does not open executor-supplied paths.

On the bundled Codex route, a Git-writing attempt with a required `test_run` gets a private staging directory. `executor put` writes there and `executor get` can read those bytes during the same attempt. **Return the exact `ref` as `test_run`** on an outcome that requires it. Only that report is imported. Unselected uploads disappear with the attempt. The adapter checks the digest while copying into Project storage before returning the result. The subsequent delivery check binds the report to the submission and commit.

This requires no additional operator setting. Keep Project state outside the checkout and other sandbox-writable roots. The adapter grants access only to the new staging directory in addition to the normal Git-writing roots. Review and recovery receive no staging grant. Other providers and operator invocations retain direct storage.

**For reviewers**, read `delivery_check.test_run.ref` with `servitor executor get`. Compare the contents to the submitted commit and independently probe the requirements. The binding identifies who submitted which bytes for a commit. It cannot certify what commands actually ran. A fresh submission starts a new binding even if the commit is unchanged. Direct named checks continue to supply `job_result`.

The Project's local artifact store survives removal of the test scratch directory. Keep Servitor state outside that directory. A Git clone or source export alone does not carry the reports. Missing or corrupt evidence triggers repair during verification and makes a previously verified result appear incomplete on inspection. Earlier path-only receipts remain unchanged.

#### Map the checked branch in a Workspace

`git.retained_by` lists local branches and tags containing the commit. A newer branch can contain the commit but show different files. Only branches pointing directly at the commit and supported by Project mappings appear in `git.workspace_mappings`. Each entry's `options` is an argument array for `servitor project open`. For a single Git output the suggested name is `app`. Use the declared name if your Project requires a different one. Repository sets use their configured names.

For example, from the [LastCall checkout](reviews/deliverable-access-2026-12-21.md) the operator can save this mapping in a Workspace.

```sh
servitor project open ../LastCall.Specification.git \
  --repository app=. --branch app=private/lastcall-rev2-ab5ec13e \
  --expect-commit app=249bcaf0962e0453f322c2c01f81c70f1f4621b1
```

If the branch has moved, the guard rejects the mapping before saving it. The mapping changes only the Workspace. Later opens follow the branch unless you repeat the guard. Use `project deliverable --open` when you need an independent copy at the verified commit.

### Resolve a selection blocked before verification

A later workflow can verify the exact file that an earlier workflow could not test. Its successful check belongs to the later request. The [LastCall replay](reviews/delivery-resolution-2026-12-21.md) shows why the earlier gaps still matter.

1. Run `servitor project deliveries --spec "$spec"`. On a blocked workflow, inspect `blocked.visit`, `blocked.reason`, `blocked.candidates` and `required.obligations`. For the full stop record, run `servitor action show` with `blocked.action`.
2. Inspect `later_verifications` on that workflow. If no eligible result exists, request verification against the same approved revision and selection, including the retained candidate and all required obligations. If the matching Work is still open, [review it for acceptance](cli-reference.md#accept-verified-work) separately.
3. For an accepted result, run the argument array in `later_verifications[].preview`. Use the **blocked** instance and the **later** verifier action.

```sh
servitor project resolve-delivery --instance "$blocked" --verification "$action"
```

Compare the request, criteria and original stop with the source Work, its acceptance rationale, observations and contract coverage. The operator judges whether the evidence satisfies the original intent. If it does, record that decision with the exact `digest` from the preview.

```sh
servitor project resolve-delivery --instance "$blocked" --verification "$action" \
  --accept "$digest" --authority "$authority" --rationale-file decision.md
servitor project deliveries --spec "$spec"
```

The decision applies to one selection. Repeating it with identical inputs returns the same receipt. A conflicting decision is rejected. The host controls access and the authority field records the caller's attribution.

Servitor checks the following before offering or applying a link.

- The original workflow ended blocked before its first delivery check. Its pinned policy has one Git commit or artifact check and no job, effect, handoff or decision stage. Existing failed checks and repository sets are outside this route.
- The verifier action came later on the same publication, approval, selection and technical choices. The output is still available, the obligation IDs match exactly and any recorded candidate agrees.
- The source Work acceptance cites that exact verifier action. Its report passes for the original scope. For an initial selection this covers every active contract. For a blocked correction the request must still be current and its direct and dependency pins must match the source request.

The original workflow keeps its `incomplete` status and gap. The `resolution` records the decision. A live `covered_by` link counts toward aggregate delivery status. If the evidence disappears or the target Work is superseded, the link stops counting and the decision remains visible. Only the source workflow supplies a deliverable. This decision never accepts another Work request, edits a check or dispatches execution.

### When an accepted correction covers an earlier delivery

A Project can report `verified` even though the original repository delivery still shows `incomplete`. In the [payout repair](reviews/live-payout-repair-2026-12-20.md#project-status-after-acceptance), a new commit restored the correct client behavior. The original delivery still refers to the previous client commit. Its `covered_by` link identifies the correction's Work, workflow instance, verifier action, candidate and acceptance evidence. The newer workflow holds the current deliverable.

Servitor checks this link each time you inspect deliveries. The following conditions apply.

- The original selection succeeded with a final verified repository check. Only a change to available implementation commits made that check stale. The approved Specification commit is unchanged.
- A later verification for the same selection, publication and technical choices covers the current set of named commits. The workflow implementation may have changed.
- One accepted correction covers every original obligation. Each passing observation must match the explicit repository names, contract IDs, revisions and dependency relationships of the observation it covers. Order may change. Repeated observations still require matching counts.
- The acceptance cites that exact verifier action and matches the Work request and recorded delivery evidence. Use `telos work accept --verified-delivery` to record these references.

Moving a branch again can reopen the gap. A correction cannot cover another Work request, a previously failed delivery or a different selection. For this automatic repository comparison, investigations, incomplete checks, missing inputs and legacy reports without explicit scope receive no credit. Inspection leaves all stored receipts, historical reconciliation and controller scheduling unchanged.

### Observe one stalled delivery

The [Improvement example](telos-workflow.md#reconsider-a-stalled-delivery) subscribes to `project.quiescent` with `"scope": "stalled_delivery"`. A scoped offer inherits the Run of the selected execution and its selecting workflow, and rechecks the approved publication. The initial delivery also inherits the publisher's Run. Corrective Work carries its own Run. Workflow names and state names are project choices.

An offer requires the selections for the same Work revision to settle. For an initial delivery, the group is the publication's initial selections. Recovery can run while unrelated Work is active. A terminal unresolved check qualifies, as does a blocked or successful execution with no delivery checks. Waiting for quota, an active operator decision and a missing previously verified output do not qualify. Executions with recorded external effects, publications or subsequent handoffs are excluded.

Corrective recovery requires the pinned Work revision to be current and open. Superseding, revising or accepting the Work invalidates an outstanding offer and prevents further recovery launches. The earlier attempts and checks stay in delivery history.

The scoped event exposes `instance`, `selection`, `evidence`, `spec`, `spec_body`, `title`, `approval`, `publisher` and `publication` alongside the ordinary snapshot reference and digest. Only one observer starts per original execution. Repeated idle passes, changes elsewhere and replacing the observer do not reset this allowance. If several copies subscribe, the earliest active binding gets the first offer.

The controller removes sibling selections from the observer's writable and selectable lists. A continuation chooses one changed or additional workflow under the current installation grant. It cannot invoke a project-only publication stage or reuse the same artifact. A continuation that stalls remains visible for diagnosis and does not start another automatic investigation.

### Choose an execution example

The [bundled catalog](../bundles/examples.json) includes two optional delivery examples. Neither starts on its own. [Setup](telos-workflow.md#add-setup-after-approval) can install, adapt and choose either through the same operations as any other project workflow. Both use the project's `default` executor profile.

- [Document delivery](../workflows/document-delivery.json) stores finished bytes with `servitor executor put`. The reviewer retrieves that exact artifact. To read the result, run `servitor executor get "$ref" > manuscript.md` using the returned `deliverable.ref`. No repository or build is required.
- [Software delivery](../workflows/software-delivery.json) submits a full Git commit ID, tests it and reviews it. Inspect the result with `git show "$ref"`. The example assumes a Git project and a Spec that accepts a local commit. Keep a branch or another durable reference to the commit. An executor that creates a private checkout should verify that its commit is retained and remove its own clean checkout before returning. Servitor leaves arbitrary user worktrees alone. The installer cannot grant publication rights.

A read-only check may have no writable temporary directory. On the software example's inline route the implementation stage runs tests on the committed tree before cleanup. Its `test_run` records the commit ID, commands, exit statuses, results and gaps. The verifier checks the report against the candidate and performs independent read-only probes. A report from another commit cannot demonstrate success. When acceptance requires a separate executor to build or run the tests, schedule that work in an authorized stage before the read-only check. Keep any missing evidence visible.

If the Spec requires branch publication, the project owner can route the review's acceptance to a stage with `publish_ref` set to the authorized branch and `verification_ref` set to `verification`. Map `integrated` to a terminal transition requiring `candidate`, `integrated_commit` and `verification`. This uses the existing checked fast-forward operation. The report records the target at publication time. See the [integration test](../tests/spec-delivery.t) for both forms of Git delivery.

### Define a delivery check

A scheduled read-only verifier can declare a `delivery_check` on its policy stage. The project chooses obligation IDs, verification instructions, outcome transitions and a follow-up allowance. The examples use two additional visits per check stage. Set the allowance to zero to leave the first gap unresolved. Match each obligation to concrete commitments in the approved text. When one output contains multiple files, account for every promised file.

```json
{
  "executor_profile": "default",
  "include_history": true,
  "recovery": {"read_only": true},
  "delivery_check": {"kind": "artifact", "obligations": ["coverage", "constraints"], "followups": 2},
  "outcomes": {"verified": "accept", "incomplete": "repeat", "repair": "revise", "unresolved": "stop"}
}
```

The optional [contract coverage policy](telos-workflow.md#link-findings-to-contracts) adds `entities` to each verification observation for a decomposed Spec. Use `"contract_coverage": "complete"` for a whole assignment or `"contract_coverage": "observations"` for one contribution. A workflow without this option retains the original format.

#### Recover a stalled read-only stage

The starter leaves Setup untimed by default. To stop each design attempt after 150 seconds and allow one automatic retry, use one of these commands on first installation.

```sh
# In an existing checkout
servitor init --setup-timeout-seconds 150 --setup-timeout-retries 1

# From a saved Workspace brief
servitor project init Ledger --from receipts --preset codex \
  --setup-timeout-seconds 150 --setup-timeout-retries 1
```

The options apply only to the read-only `design` stage of Setup. A deadline alone grants zero retries. The retry count requires a deadline. The JSON reply reports the configured pair under `setup_recovery`. Repeat the original command after an interruption. Replaying a completed `project init` returns the original installation settings. Use `servitor workflow check setup` for the current settings.

For an existing installation, edit `policy.states.design.recovery` in `.servitor/workflows/setup.json`. Keep other recovery settings. Other read-only stages with an executor profile can use the same fields.

```json
{
  "read_only": true,
  "attempt_timeout_seconds": 150,
  "timeout_retries": 1
}
```

This allows one fresh launch if an attempt times out. The limit measures elapsed execution time per provider attempt, including time after writing a result and before returning. Admission waits and operator decisions are outside the timer. The provider must keep its work within the local process group. Detached processes and remote jobs can outlive it.

For a shared ceiling, add `"read_only": {"attempt_timeout_seconds": 300}` to the top level of `.servitor/workflows.json`. The shorter deadline wins. The Project ceiling alone grants zero automatic retries. Workflows set `timeout_retries` to a nonnegative integer and must have an explicit or inherited deadline when setting it. Both numbers accept up to nine digits. Existing workflows with neither deadline remain untimed. Run `servitor workflow check setup` to inspect the effective settings. The catalog exposes the ceiling as `workflow_catalog.read_only`. Changing it affects new selections, including child workflows, and leaves pinned visits alone.

The ceiling excludes writable stages, tasks with a workspace, local commands, effects, and stages with a recovery verifier. An explicit deadline on an ineligible stage is an error. Delivery checks retain their [verification budget](#set-a-verification-budget) and workflow transitions.

Servitor stops the adapter process group and discards premature output. A supervisor timeout appears as `timed_out_after_seconds` in `servitor run sessions LAUNCH`. A provider exiting with code 124 alone, an operator stop, or a lost runner cannot trigger this retry. On `timeout_retry`, the action keeps its inputs, role instructions, catalog and Run. The replacement gets a fresh launch ID, queue claim and provider session. Every attempt requires resource admission. Reported usage stays charged and missing usage stays unknown.

Inspect `servitor action show ACTION` for `data.previous_attempts` and `data.timeout_retries_used`. When the allowance runs out, `timeout_exhausted` leaves the action failed. Copy [`retry.command`](#workflow-retry-and-recovery) to request another launch without replenishing the automatic allowance.

For a timed-out attempt with a resource record, inspect `data.usage_state` or the matching entry in `data.previous_attempts`. A `missing` report leaves consumption unknown. If the Run limits that counter, the next attempt waits for [reconciliation](resources.md#reconcile-a-gap). Supply verified usage for the affected provider attempt. A later successful retry cannot settle that gap.

#### Set a verification budget

To give each eligible read-only delivery check up to fifteen minutes per provider attempt, use `--verification-timeout-seconds 900` at [initialization](#configure-delivery-verification) or add `"verification": {"attempt_timeout_seconds": 900}` at the top level of the existing `.servitor/workflows.json`. Add `"timeout_retries": 2` inside that object to allow up to two automatic timeout repeats, subject to the workflow follow-up limit. A value of zero disables automatic timeout repeats. Omitting the field preserves the workflow's existing timeout handling.

Setup sees the ceiling in `workflow_catalog.verification`. It applies to newly selected workflows, including revisions and child workflows. The controller pins it with the selected policy. Changing the setting invalidates stale catalog revisions for workflows containing delivery checks. Work already selected retains its budget. The portable workflow artifact and its digest stay unchanged.

A workflow can set its own `delivery_check.attempt_timeout_seconds`. The shorter limit applies. A provider reassignment retains that limit, including across resource admission waits. Both settings take a positive integer of up to nine digits. Omit both for no deadline. Run `servitor workflow check implementation` with your selection name to see the resolved `attempt_timeout_seconds` for each eligible stage. Progress messages and silence have no effect on the deadline. Admission waits and operator decisions are outside the timer.

When the limit expires, Servitor ends the local adapter process group, waits for the adapter to exit and records an incomplete check. It ignores any premature result and accounts for the invocation. Only the matching supervisor deadline receipt establishes a timeout. The Project timeout retry allowance, workflow follow-up allowance, transition and Run grants determine whether another visit can start. A repeat uses a fresh session. The delivery report retains the gap, candidate, test report and timeout disposition. Exhaustion leaves verification unresolved. An explicit operator stop still requires an explicit retry.

Choose a Project ceiling only if all affected adapters keep their work within the local process group. Detached processes and remote jobs can outlive that group. Checks owning a task workspace or specifying a recovery verifier do not inherit the ceiling. Declaring an explicit timeout on such a check is an error.

#### Supply verification evidence

Use `artifact` for project-scoped SHA-256 refs, `git_commit` for a full Git commit ID or [`git_repositories`](telos-workflow.md#verify-work-across-repositories) for a Specification publication and named implementation commits. Every incoming transition must supply `candidate`. The initial `spec`, `spec_body`, `publication`, `approval` and `publisher` must match one immutable publication. The verifier receives these as `initial_refs`. For `verified`, return `refs.verification` as a JSON string containing an object of this form, substituting the actual references and observations.

```json
{
  "version": 1,
  "spec": "telos:spec:guide:1",
  "candidate": "sha256:0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef",
  "observations": [
    {"obligations": ["coverage"], "outcome": "pass", "detail": "All six requested entries appear in the index."},
    {"obligations": ["constraints"], "outcome": "pass", "detail": "The finished guide is 940 words against a 1,000 word maximum."}
  ]
}
```

For a corrective delivery, check the instructions and criteria in `initial_refs.work_request`. Include two additional fields at the top level of the verification object. Copy `requested_work` from `initial_refs.requested_work` and `work_digest` from `delivery_check.work_digest`. The digest covers the complete recorded request. Even if the candidate is unchanged, a report for another request or revision cannot verify this correction. Earlier reports remain available for inspection.

Each assigned ID needs an explicit passing observation. A failure requests repair. Missing, stale, malformed or inconclusive evidence requests another check. For a direct `incomplete`, `repair` or `unresolved` response, supply a concrete `refs.gap`. A settled read-only attempt that omitted its result can follow the same bounded path. Uncertain execution still needs recovery. The controller supplies `candidate` and a JSON `delivery` receipt for every check, plus `verification` on success or `gap` otherwise. Route unresolved work to a non-success terminal state.

#### Preserve findings when a check fails

When checks ran, include the same version 1 `refs.verification` JSON string alongside `refs.gap` on `repair`, `incomplete` or `unresolved`. In a structured provider response whose required references contain only `gap`, send the JSON string as the value of an `extra_refs` entry with key `verification`. A gap alone still works when no observations are available.

Describe each observation with its own `pass`, `fail` or `inconclusive` outcome. Identify the same candidate, publication and requested Work as on success. Include the configured contract and repository scopes, including explicit joint checks. Missing or invalid scope, a stale input or a malformed sibling prevents the report from supplying reusable observations. A failed result containing only passing observations cannot grant credit.

For [selective reverification](telos-workflow.md#recheck-only-affected-obligations), supply only the required observations. The controller binds reusable passes and records their original action and observation index.

Inspect `checks[].observations` in `servitor project deliveries`. Match its zero-based index to `coverage` and `repository_scope` on the same receipt. An explicit stop stays stopped. A failed observation in a claimed success still triggers bounded repair. Only a successful check supplies a `verification` transition reference. The action retains the provider report for diagnosis.

Servitor checks identity, availability and evidence coverage. The project verifier judges the content and the adequacy of the actual checks. A local artifact or commit cannot establish that an external deployment happened.

## Present a workflow on the canvas

Add an optional `presentation` object to the workflow's `policy`. The label identifies the visit on the canvas and in Runs. Each optional field names a distinct transition output to show as Markdown in the selected detail panel.

```json
{
  "presentation": {
    "label": "Assessment",
    "fields": [
      {"ref": "findings", "label": "Findings"},
      {"ref": "evidence", "label": "Evidence"}
    ]
  }
}
```

The panel uses the pinned policy and the latest transition containing any declared field. It omits missing fields so that an earlier result cannot fill gaps in a later assessment. A label alone enables decision history. The graph overview omits the transcript.

The canvas follows recorded handoffs and numbers successive visits, including returns to the same selection. Mapping the successor's `brief` to `initial.brief` preserves the original brief node. When a presented workflow finishes with one published Spec, the panel can follow it to that revision. For parallel destinations the panel follows a unique forwarded brief and shows sibling paths under **In parallel**. If several branches forward the brief, choose a path explicitly. Run membership still comes from the recorded authorization bindings.

## Workflow decisions

Set `decision` on a stage to request operator input. The stage waits without allocating an executor. The request can carry a `subject_ref`, `prompt_ref`, and `preview_ref` that resolve from the workflow's pinned refs.

```json
{
  "review": {
    "decision": {
      "prompt": "Approve the candidate or describe what should change.",
      "subject_ref": "candidate",
      "choices": [
        {"id": "approve", "label": "Approve", "edge": "accepted"},
        {"id": "change", "label": "Request changes", "edge": "revise",
         "text": "required", "text_ref": "feedback"}
      ]
    }
  }
}
```

When a transition expects the decision's subject as an output ref, set `bind_subject` on the choice to that ref name. The controller copies the pinned subject into the transition. A choice can also set `bind_preview` to pass the exact displayed preview to a later stage. Use separate names for text, subject and preview. Inspect the request ID, visit, and subject with `servitor workflow decision list --open`. Use `servitor workflow decision respond --id REQUEST --file PATH` with a JSON object containing `expected`, `choice`, and `operation_id`, plus `subject` and `text` where applicable. The canvas uses the same decision receipt.
