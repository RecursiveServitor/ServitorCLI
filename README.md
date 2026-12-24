# ServitorCLI

ServitorCLI coordinates AI executors on Linux. Describe a project, answer any open questions and approve a specification. Servitor then chooses or creates workflows to produce the agreed deliverables and check them against the approved text.

[Get started](#setup) · [Operate a project](#operating-a-project) · [Configure providers](#providers) · [Browse the guides](#guides-and-reference)

## How Servitor works

Each project owns six [editable workflows](docs/telos-workflow.md).

- **Telos** interprets a brief, asks about consequential choices and records the intended result.
- **Explore** can produce a Markdown prototype for feedback or investigate a question while the specification is still a draft.
- **Spec** turns that understanding into a proposal for review. You can request changes, return to Telos or approve the exact text.
- **Work** opens a correction or investigation under an existing commitment. For example, a missing export row can be fixed under the original promise to export every row.
- **Setup** runs after approval or a Work request. It inspects the project, chooses or builds workflows and starts work on that revision.
- **Improvement** can investigate a stalled delivery and change the strategy under the same Run. [Earlier checks and completed work](docs/servitor.md#observe-one-stalled-delivery) remain available.

A [single follow-up brief](docs/telos-workflow.md#mixed-briefs) can ask for both a repair and a new feature. If the repair stands on its own, Telos can send it to Work while you answer questions about the feature or review its proposed specification. If your answer could change the repair, both wait.

By default, you can leave Servitor to deliver after approval. Workflows can also involve you throughout the project. For example, a workflow can show you a prototype, collect feedback and revise it before verification. The controller runs independently of the browser and the web server.

## Setup

Install Git, Perl with its standard modules, `sqlite3`, Node.js 22 or later and `at`. Start the `atd` service. The browser assets ship with the checkout.

```sh
git clone https://github.com/RecursiveServitor/ServitorCLI.git "$HOME/ServitorCLI"
export PATH="$HOME/ServitorCLI/bin:$PATH"
servitor --help
```

Add the `export` line to your shell configuration to keep it across sessions. Update with `git -C "$HOME/ServitorCLI" pull --ff-only`.

## Talk to Telos before creating a Project

With an authenticated Codex CLI on your PATH, run these commands from any directory.

```sh
servitor workspace init
servitor workspace telos
```

To use Antigravity for a new Workspace, run `servitor workspace init --preset agy` instead of plain initialization. The preset uses Gemini Neon Medium (`gemini-4-neon-medium`) unless you specify `--model`. It requires an authenticated `agy` CLI and Linux `setpriv` with Landlock support for every visit. Use the same `--preset agy` option with `servitor project init` or `servitor init` to choose it separately for a Project. The preset grants subscription access and reports input and output tokens. Use `--git-write` on Project initialization to authorize Git delivery. Sandboxed agy planning visits also auto-approve tools while keeping the checkout read-only. See [delivery capabilities](docs/servitor.md#check-delivery-capabilities).

For metered DeepSeek execution, see the [Verda provider setup, dependency installation and grant defaults](docs/verda-provider.md).

Describe your idea. Telos can ask questions and revise a Markdown brief. Type `/quit` to leave or `/save` to finish a draft. [Resume a conversation or change providers](docs/servitor.md#talk-to-telos-before-creating-a-project).

If a conversation stops after recording a draft or question, `servitor workspace telos --list` shows the [resume command](docs/servitor.md#resume-a-recorded-turn-before-its-decision-opens) for that turn.

Initialization makes no model calls. Conversations use the Workspace's selected subscription grant. Saving leaves your current directory untouched and creates no Project, specification or Work. Project setup is a separate step.

To [create a Project from the saved brief](docs/servitor.md#create-a-project-from-a-saved-brief), choose a name and a Project grant. For example, if the conversation ID is `receipts` and you want to authorize Codex subscription use for the Project, run

```sh
servitor project init Ledger --from receipts --preset codex
cd Ledger
servitor start
```

To choose the Project model and allow implementation stages to retain Git commits, add [`--model gpt-6.2-sol --effort medium --git-write`](docs/servitor.md#choose-the-initial-project-route) to `project init`. The Git grant is optional and applies only to stages that need to create commits.

This creates a local `Ledger/` checkout and a sibling `Ledger.Specification.git/` repository. The specification branch stays empty until approval. Open `servitor web` in a second terminal in `Ledger/` to review the proposal.

To [open an existing Project](docs/servitor.md#open-an-existing-project-in-a-workspace) from another Workspace, run `servitor project open ./Ledger.Specification --workspace review --show`. You can also open the local bare repository after its first publication. Opening resolves the Workspace's executor and repository mappings without authorizing Work.

To [discuss the opened specification](docs/servitor.md#discuss-the-opened-revision-with-telos), use the returned Project ID with `servitor workspace telos --name review --project "$project_id"`. The conversation keeps that revision and uses a separate Workspace Run. Saving keeps the response in your Workspace.

To [see what changed](docs/servitor.md#compare-a-saved-discussion-with-the-specification), run `servitor workspace telos --name review --id "$conversation_id" --diff` against the last opened revision, even offline. From the publishing Project, run `servitor project submit --workspace review --from "$conversation_id" --diff` against the current publication. Both commands are read-only. Use `--preview` in place of `--diff` for JSON.

Without a saved conversation, [compare two publications](docs/servitor.md#compare-published-revisions) from the publishing Project with `servitor telos spec diff --from 1 --to 3`. Omit `--to` for the current revision or add `--json` for structured changes.

To [find the commits that introduced each revision](docs/servitor.md#find-specification-revisions-in-git), run `servitor telos spec history --repository ./Ledger.Specification`. This skips intervening implementation commits.

With only a [local Git clone](docs/servitor.md#compare-specification-snapshots-in-git), run `servitor telos spec diff --repository ./Ledger.Specification --from HEAD~1` to compare the last two commits. Git comparisons show both commit IDs and leave approval unverified.

The publishing Project uses its own Run and [approval workflow](docs/servitor.md#submit-a-saved-change-to-the-publishing-project).

If the brief conflicts with the newer revision, reopen the Project and [revisit the saved brief](docs/servitor.md#revisit-a-saved-brief) with `servitor workspace telos --name review --from "$conversation_id"`. The new discussion keeps the original conversation intact.

## Telos project canvas

Start in a new directory or an existing project. Inside Git, Servitor uses the checkout root. Outside Git it uses the current directory. For an existing Servitor configuration, see [upgrading a project](docs/servitor.md#upgrade-an-existing-project).

**Terminal 1** — Initialize the project and run the controller in the foreground.

```sh
servitor init
servitor start
```

Plain `init` uses the bundled Codex subscription preset. It expects an authenticated `codex` CLI on your PATH for execution. New Runs can use the available subscription quota. To use your own subscription-backed [provider executable](#executable-interface), replace the first command with `servitor init --provider writer --executable ./my-adapter --subscription`. For metered services, [configure limits](docs/authorizations.md#set-project-run-defaults) before submitting work. See [initialization options](docs/servitor.md#initialize-and-start-a-project).

To [limit stalled Setup attempts](docs/servitor.md#recover-a-stalled-read-only-stage), add `--setup-timeout-seconds 150 --setup-timeout-retries 1` to either `servitor init` or `servitor project init` on first installation. If both attempts time out, the controller prints a retry command.

For Git delivery, [check the Project's execution capabilities](docs/servitor.md#check-delivery-capabilities). The controller can flag a read-only implementation route before spending a model attempt on it. Browser tests can run as separately granted checks on the submitted commit.

**Terminal 2** — From the same project, start the web server and open the printed loopback URL.

```sh
servitor web
```

For a first project, try a brief with a concrete output in the composer.

> Write a one-page Markdown guide to checking a bicycle before a ride. Include a checklist and explain which problems should stop the ride. Deliver the finished document as a retrievable artifact.

Answer any questions under **Needs you**. Review the Spec, including what will be delivered and how it will be checked. On approval, Setup can adapt a document or software example, reuse a project workflow or design a different one. You can close the browser and reconnect later.

To keep the specification in Git from its first publication, [configure a local specification branch](docs/cli-reference.md#publish-specifications-to-git) before approving the first proposal. Existing Projects can [migrate their published history](docs/cli-reference.md#migrate-existing-specification-history). Git publication is optional and independent of where the implementation is delivered.

### Inspect the result

```sh
servitor project deliveries
```

Each report links the approved revision to its workflows, checks, remaining gaps and outputs. For the guide above, save the verified document with `servitor project deliverable --export ../guide.md`.

For Git delivery, [open the verified commit](docs/servitor.md#open-or-export-a-verified-deliverable) with `servitor project deliverable --open ../review` or copy its files with `servitor project deliverable --export ../release`. Both work on an empty default branch. Publishing to a branch requires [explicit project configuration](docs/servitor.md#choose-an-execution-example).

When a Git delivery includes a test report, the receipt's `test_run.ref` lets you [retrieve the implementation log](docs/servitor.md#retrieve-a-test-report) after scratch cleanup. The reviewer's findings remain in `servitor project deliveries`.

If a later workflow verified the result but the publication remains incomplete, inspect each blocked selection in `servitor project deliveries`. [Review the later evidence](docs/servitor.md#resolve-a-selection-blocked-before-verification) before deciding whether it covers an earlier gap.

## Operating a project

On the canvas, select a node to inspect its prerequisites, dependents, and execution history. Open **Activity** in the **Canvas** menu to find decisions marked **Waiting for you**. Attach one to the composer to answer it in context.

If a node fails, inspect its output and use **Retry** to continue that work. If the outcome is uncertain, the node shows **Investigating**. Follow the [recovery guide](docs/servitor.md#workflow-retry-and-recovery) for that case.

Run these commands from the project directory.

| Command | When to use it |
| --- | --- |
| `servitor status` | Check controller state. |
| `servitor trace --instance ID` | [Find what is holding up a visit](docs/cli-reference.md#explain-blocked-work) or use `--work REF` for a pinned Work revision. |
| `servitor project subscriptions` | Inspect which workflows respond to project events. |
| `servitor run list` | Find outstanding scheduled launches in the project. |
| `servitor monitor --watch` | Follow scheduled runs and inspect live output. |
| `servitor pause` | Hold new launches and publication while existing work continues. |
| `servitor drain` | Wait for work already dispatched by the controller, reconcile results, and stop the controller. |
| `servitor resume` | Lift the pause. After a drain, also restart `servitor start`. |

To shut down cleanly, run `servitor drain` in the project directory. The pause survives shutdown. Run `servitor resume` before restarting `servitor start`. Stop the web server separately with Ctrl+C.

## Providers

A provider is an executable. You choose what runs for each task or workflow stage. A shell script can launch an agent CLI, call a remote API, run a local model, or perform a deterministic check without a model. Servitor uses the same interface for all of them.

### Add a project provider

From the Git checkout root (or the project directory outside Git), install your executable under the name you want to use in Servitor. For example, if your adapter is in `./my-agent`:

```sh
install -Dm755 ./my-agent .servitor/providers/reviewer
```

For a new project select it with `servitor init --provider reviewer`. In an initialized project edit `.servitor/executors.json` to configure the [default profile and fallback order](docs/executor.md#dispatch-an-executor-profile). Use lowercase ASCII letters or digits, optionally separated by single hyphens or underscores. Project providers take precedence over bundled providers of the same name.

Servitor discovers providers before each submission and lists them in delegation instructions. For managed workspaces, the controller selects the provider from the project's configuration and runs it in the task workspace.

### Executable interface

- **Input** — Read the assembled prompt from standard input. The program must be able to run unattended.
- **Completion** — Exit with zero on success. A nonzero exit can trigger a [configured fallback](docs/cli-reference.md#provider-failures).
- **Structured results** — For workflow stages such as interviews, read the allowed outcomes and required references from the file named by `SERVITOR_RESULT_CONTRACT`. Write the matching JSON object to `SERVITOR_RESULT_FILE` or emit it on standard output. See the [executor contract](docs/servitor.md#policy-and-executor-contract) and [result format](docs/cli-reference.md#scheduled-dispatch-receipts).

Fallback, resume, and reassignment use the same provider names. If a resume resolves to a different executable path, Servitor starts a fresh provider session with the supplied context.

### Usage and controls

Choose **Budget** in the composer to give an objective a [measured Run](docs/authorizations.md#set-a-budget-on-the-canvas) across interviews, delivery and recovery. Set the amounts before sending the brief. Each scheduled provider reports its consumption. When the allowance runs out, work waits. Open **[Runs](docs/authorizations.md#manage-a-run-on-the-canvas)** to inspect the balance and related work, pause or close a Run, or increase the allocation to continue from the same step. Calls already admitted can exceed the remaining amount. Configure [project Run defaults](docs/authorizations.md#set-project-run-defaults) to use available subscription quota or set limits per objective. An explicit canvas budget replaces those defaults for one Run. The CLI also supports shadow accounting.

Map provider names to a shared project resource in `.servitor/resources.json`. Inspect consumption with `servitor resource list` and `servitor resource usage --run RUN_ID`. Use `servitor resource quota` or `servitor executor quota NAME` to inspect [quota observations](docs/resources.md#observe-provider-quota). The [resource guide](docs/resources.md) covers provider reports, concurrency, attempt caps, usage thresholds and missing data.

### Bundled examples

See the [example adapters](providers/) for Codex and GitHub Copilot. The [provider examples](docs/cli-reference.md#bundled-examples) show how to expose several model and reasoning settings under different names.

### Copilot permissions

The bundled Copilot adapter uses a pinned SDK for structured workflow stages. See [SDK installation and unattended permissions](docs/cli-reference.md#copilot-permissions).

### Scheduled dispatch receipts

The scheduler returns a run ID when it queues a task. If you lose the receipt, [find the launch](docs/cli-reference.md#find-scheduled-launches) with `servitor run list --all`. Use `servitor run show RUN_ID` for the [command result](docs/cli-reference.md#scheduled-dispatch-receipts) and `servitor run sessions RUN_ID` for individual provider attempts.

## Guides and reference

| Goal | Guide |
| --- | --- |
| Understand Servitor’s design goals and current gaps | [Servitor’s purpose](docs/telos.md) · [Telos alignment audit](docs/reviews/telos-alignment-2026-12-13.md) |
| Share a Project specification across repositories | [Export a snapshot](docs/cli-reference.md#export-and-read-one-specification-revision) · [Link a checkout](docs/cli-reference.md#find-or-link-a-specification) |
| Verify a Feature across repositories | [Configure service and client checks](docs/telos-workflow.md#verify-work-across-repositories) · [Pin the commits](docs/cli-reference.md#pin-repository-commits) |
| Understand the approved specification design | [One living specification per Project](docs/project-specification.md) · [Implementation plan](docs/plans/project-specification.md) |
| Configure reflection when work settles | [Quiescence and reflection](docs/plans/quiescence-and-reflection.md) |
| Review or revise a specification | [Canvas](docs/telos-interview-web.md) · [Interview CLI](docs/telos-interview.md) |
| Deliver verified changes to a branch | [Delivery walkthrough](docs/actualization.md) · [Example team](docs/example-team/README.md) |
| Configure what happens after approval | [Workflow entry points and subscriptions](docs/servitor.md#project-workflow-entry-points-and-publication-subscriptions) |
| Build tools for workflow executors | [Executor API](docs/executor.md) |
| Inspect or automate project operations | [Controller guide](docs/servitor.md) · [CLI reference](docs/cli-reference.md) |

### Direct scheduling and recursive delegation

You can also run `servitor schedule` independently of the canvas and controller. Use it for a standalone task or let an executor delegate to children. Independently scheduled jobs continue through a controller drain. See [scheduling and delegation](docs/cli-reference.md#use-from-any-project), [job continuations](docs/cli-reference.md#jobs-and-continuations), and [stopping a run tree](docs/cli-reference.md#stopping-a-branch).

## License

GNU Affero General Public License, version 3 or later (AGPL-3.0-or-later). See [LICENSE](LICENSE).
