# One living specification per Project

17 December 2026 · Approved design · [Implementation plan](plans/project-specification.md) · [Current workflows](telos-workflow.md)

**A Project has one enduring specification.** Telos maintains it from the first exploratory brief through delivery and subsequent changes. A brief can change the specification, request Work against it, or do both. The operator can start with an idea and an incomplete draft.

## Where the specification lives

20 December 2026 · Approved naming convention · [Migration plan](plans/project-specification.md#portable-specifications)

Each Project has one specification root. Use the same layout in either location.

| Layout | Specification root | Example Project document |
| --- | --- | --- |
| Dedicated repository | Root of `<Project>.Specification` | `Favn.Specification/project.md` |
| Embedded | `specification/` in a Project repository | `Favn/specification/project.md` |

Use **Specification** in repository names and **specification** for the embedded directory. “Spec” remains convenient shorthand in conversation. Existing CLI commands and references such as `telos:spec:<id>:<revision>` keep their spelling.

The goal is for a fresh clone to explain what the Project should do and why. Keep the narrative in readable Markdown. A decomposed specification can add documents under `systems/` and `features/`, with structured metadata for stable identities, dependencies and decision authority. A small Project can start with one document.

A Project can span several repositories. The publishing Project [maps repository names to local branches](telos-workflow.md#verify-work-across-repositories) for verification. An optional [portable repository manifest](servitor.md#share-logical-repository-names) lists the names so a second Workspace can map them to local Git roots. Each Workspace can [open the Project](servitor.md#open-an-existing-project-in-a-workspace) with its own executor choice. Repository names, paths and remotes can change while Project and contract identities remain stable. A Feature can span several repositories and a single repository can implement several Systems.

Git tracks specification content and its history. Servitor records which exact content the operator approved, which technical changes were delegated and which Work ran against it. Editing or merging a file proposes a change. Telos checks it against existing authority before using it for new Work. In-flight Work retains its original basis. Evidence identifies the specification snapshot and the implementation revisions independently.

**Current status.** ServitorCLI can [export and read one publication](cli-reference.md#export-and-read-one-specification-revision) in either layout. Projects can [publish new revisions to a local Git branch](cli-reference.md#publish-specifications-to-git). SQLite retains the approval history, publication receipts and runtime state. [History migration](cli-reference.md#migrate-existing-specification-history) verifies each published revision before activating the branch. [Checkout discovery](cli-reference.md#find-or-link-a-specification) works in both layouts and through explicit implementation links. [Inspection](cli-reference.md#inspect-an-edited-specification) rebuilds the content index from a checkout and checks the local decision history. External edits remain proposals. Publishing those edits from Git is planned.

## Decide what belongs to the operator

Telos first establishes the domain the operator cares about. It uses the brief, prior decisions and project context to identify which outcomes and decisions the operator wants to control. Expertise alone tells us little about that boundary. The same programmer may delegate an entire application stack and care deeply about the compilation target of a language.

The specification has two complementary parts. Both are inspectable and the operator can intervene in either.

| Part | What it expresses | Who can change it |
| --- | --- | --- |
| Operator-facing specification | Purpose, requirements, priorities, non-goals, acceptance criteria, preferences and decisions the operator reserves | The operator approves changes to these commitments. Telos presents the meaningful change and its consequences. |
| Technical specification | Derived requirements, architecture, interfaces, invariants, stack choices, dependencies and verification requirements | Telos maintains these within delegated authority. Ordinary technical elaboration can proceed without another approval. |

A topic can cross this boundary. In a finance application the operator might specify how to round transactions and leave storage to Telos. If the operator later requires PostgreSQL, that requirement belongs in the operator-facing specification. The technical specification links the storage design to that constraint. Telos can still choose an indexing strategy. It can no longer replace PostgreSQL on its own.

The starter supports [technical revisions under an existing approval](telos-workflow.md#revise-a-delegated-technical-choice) for one explicitly delegated choice cited by one System. The original decision continues to govern the operator-facing text. Publication and delivery history distinguish each technical revision.

Preserve the force of the operator's words. “I prefer PostgreSQL” leaves room for judgment. “Production must use PostgreSQL” reserves the choice. “We're using PostgreSQL today” is evidence about the current system. Keep the provenance of each, including any earlier delegated decision. Surface genuine unresolved conflicts and continue independent Work.

## Keep specification work configurable

Telos owns the meaning of the specification. The Project chooses the workflows that maintain it. Interpretation, authority assessment and decomposition into Systems and Features belong in configurable workflow definitions. The starter can provide defaults. A Project can replace those workflows, split a stage into several visits, add a prototype feedback round or keep a small specification undecomposed.

Servitor records inputs, proposals, approvals and revisions. It validates declared constraints, identity, dependencies and concurrency at the write boundary. The runtime has no fixed design sequence and makes no semantic decision about where a System ends. A replacement must preserve the same approval and history guarantees.

## Decompose by meaning

Telos owns specification decomposition. The two parts above describe **who decides**. The entities below describe **what the decision concerns**. A System can have operator requirements and a Feature can have technical constraints.

| Entity | Enduring responsibility |
| --- | --- |
| Project | Overall purpose, cross-cutting requirements, priorities, scope and constraints |
| System | A coherent responsibility, its interfaces, invariants and dependencies on other Systems |
| Feature | A capability or behavior, its acceptance criteria and the Systems it relies on |

Keep meaning in natural language. Give entities stable identities and revisions. Record explicit, directed dependencies so Telos can follow them in either direction. A Feature can span several Systems and a System can serve several Features. Project membership and dependency are separate relationships. Create finer clause identities when a dependency, decision or evidence needs that precision.

For example, bank reconciliation depends on both transaction import and the ledger. Monthly reporting also depends on the ledger. A change to ledger rounding warrants checking both Features. It says nothing about which implementation job must run first. Setup designs workflows and execution plans establish their own prerequisites.

The [current workflow](telos-workflow.md#configurable-decomposition) supports both combined and separate decomposition visits. Each publication pins all active contract revisions. Setup and Improvement receive that snapshot. [Work under existing commitments](telos-workflow.md#work-against-an-approved-commitment) pins affected entities and transitive dependencies for planning, dispatch and review. [Explore](telos-workflow.md#explore-a-provisional-draft) records provisional Work against a draft snapshot. [Reconciliation](telos-workflow.md#reconcile-a-changed-specification) follows dependencies across revisions and gives Setup the prior evidence to reassess. [Initial delivery findings](telos-workflow.md#link-findings-to-contracts) and [manual Work](cli-reference.md#pin-contracts-on-manual-work) can also identify the precise contracts they concern.

## Interpret every brief in context

The operator selects a Project. Telos resolves the effective specification automatically. Attaching a particular Feature or revision can focus the discussion. Omitting that context still addresses the same Project.

| Brief | Telos response |
| --- | --- |
| “Add CSV export.” | Identify the new capability and affected Systems. Present the proposed change to operator commitments. |
| “The export sometimes drops rows.” | Check the existing promise. If it already requires complete exports, derive corrective Work against that revision. |
| “Investigate slow exports.” | Attach investigation Work to the relevant contracts. Findings may justify technical changes. |
| “Show me a prototype.” | Link exploratory Work to the Project draft and relevant assumptions. Keep the artifact and feedback tied to the version shown. |

One brief may imply several of these outcomes. A workflow can request feedback at any stage. An unanswered prototype question holds only the work that needs the answer. Servitor owns technical recovery. Existing budgets, permissions and external-effect grants remain independent of specification approval.

## Connect every Work item to purpose

Every Work item refers to one or more applicable specification entities at exact revisions within the Project. Project-wide research, setup and early experiments can refer directly to the Project, including a provisional draft. Preserve which assumptions were provisional. A draft by itself grants no execution authority.

Telos determines which contracts apply. Setup selects or creates workflows. Execution works against the relevant specification and records results. Improvement can revise the strategy. An executor that discovers an inadequate contract can propose a change to Telos.

When a contract changes, follow its dependencies to affected Work, tests and evidence. Keep the original basis of work in flight. Before counting a result toward current satisfaction, check whether it still applies. Preserve unrelated work and evidence. A completed Work item remains a historical fact even if its Feature later regresses.

## Design lineage

The original Servitor notes describe [Project, System and Feature contracts](https://github.com/RecursiveServitor/Servitor/blob/bd87f9a6c4cea0cfccaad7dbdbc066cc25ba07b1/datum/notes/self-executing-specifications.md) and [semi-structured specifications](https://github.com/RecursiveServitor/Servitor/blob/bd87f9a6c4cea0cfccaad7dbdbc066cc25ba07b1/datum/notes/semi-structured-specifications.md). This decision sets the direction for ServitorCLI. The exact metadata format, migration mechanics and the presentation of changes remain implementation questions.
