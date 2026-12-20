# Implementation plan for the Project specification

18 December 2026 · [Approved design](../project-specification.md) · [Roadmap](../../ROADMAP.md) · Baseline `156d84f`

The starter implements one Project root, decision authority and configurable decomposition. Telos can route an existing commitment to Work under the original approval.

## Current implementation

[Project scope](../../lib/ProjectScope.pm) locates the Project by Git common directory or plain directory. [ProjectSpecification](../../lib/ProjectSpecification.pm) assigns separate UUIDs for the Project and its specification. The first brief reserves a draft. The draft's text and subsequent proposals live in workflow records until approval publishes the first revision. A later brief pins that same specification at an exact revision. Work refers to a published revision or an exact provisional snapshot. The [Spec writer](../../workflows/spec-writer-v1.md) can supply complete Markdown or [reuse the pinned Project narrative](../telos-workflow.md#reuse-the-project-narrative) for review.

Keep the proven [amendment history](../reviews/live-spec-amendment-2026-12-15.md), [obligation assessments](../../lib/TelosObligations.pm) and [delivery evidence](../../lib/ProjectDeliveries.pm). Workflow and queue prerequisites already describe execution order. They cannot establish which product promises depend on a System.

## First acceptance case

- [x] Establish a stable Project identity and one specification with an initial draft. Separate Project identity from the location of source repositories. Demonstrate that opening the same Project from a linked worktree resolves the same specification and an unrelated project stays isolated.
- [x] Submit a first brief, publish an approved requirement and restart. Submit a second brief with no attached Spec. Recover the same specification and the precise base revision. Preserve both brief histories. Replay both submissions and check that neither creates another root.
- [x] Exercise two concurrent initial briefs and two amendments based on the same revision. Keep both requests, detect stale publication and preserve the operator's reviewed text. Never overwrite an intervening change.
- [x] Cover existing projects with zero, one and several independent Specs. Preserve old IDs, revisions, approvals, Work, evidence and running visits. Demonstrate how ambiguous history is surfaced before adopting a common root. Choosing the most recent Spec or concatenating approved bodies would lose meaning.

[Intake and migration tests](../../tests/project-specification.t) exercise linked worktrees, parallel submissions and publication races. They also preserve technical choices from schema 8 without inventing decomposition history, upgrade a version 6 database with two Specs, replay the other Spec’s publication, finish a reserved visit and compare prior approvals, Work and evidence. [Telos review](../../tests/telos-workflow.t) covers rejection, return, publication recovery and a stale follow-up. [Setup](../../tests/workflow-setup.t) exercises automatic adoption of the only existing Spec and delivery on successive revisions.

## Persistence and recovery

The [original design](https://github.com/RecursiveServitor/Servitor/blob/bd87f9a6c4cea0cfccaad7dbdbc066cc25ba07b1/telos/README.md) keeps canonical records in protected Git history under `Telos/`. That would allow rebuilding projections from a portable history. The CLI already commits revisions, publication receipts, approvals by reference and delivery admissions in SQLite. Moving only the root to Git would require coordinating two writers and recovering partial commits, including for projects without a source repository.

[Telos schema 14](../../lib/telos-v14.sql) records the local binding and migration receipts. Tracked Projects keep published content in Git and retain the local revisions for pinned Work and review. First intake resolves the binding in a write transaction. The [adapter](../../effect-providers/telos-publish-spec) checks for an existing receipt before checking for drift. Publication checks the draft identity or expected revision inside the write transaction. A lost acknowledgement can be recovered by operation ID even after the head changes. Earlier briefs retain their inputs.

The canvas and delivery reports can be regenerated from the state databases. To recover the Project after storage loss, restore a consistent backup of the Servitor state directory, including workflow decisions, submission receipts and artifacts. A checkout can identify the Project from its exported specification or a link. Restoring local approvals and runtime state still requires the original state records. For tracked Projects, preserve the publication repository together with the state directory. The [portable specification plan](#portable-specifications) covers relocation, multi-repository Projects and Git history. See [adoption instructions](../telos-workflow.md#one-specification-per-project).

## Portable specifications

20 December 2026 · [Snapshot commands](../cli-reference.md#export-and-read-one-specification-revision) · [Repository naming and layout](../project-specification.md#where-the-specification-lives)

[Git publication](../cli-reference.md#publish-specifications-to-git) is opt-in. The local ledger binds the branch and records approvals, publication receipts and admissions. Workflows continue to resolve their pinned Telos revisions in SQLite.

- [x] **Round-trip both layouts.** Export one undecomposed Project and one with Systems, Features, delegated choices and retired contracts. Read each from a clean clone of both layouts without a Servitor database. Compare IDs, exact text, authority, dependency edges and revision references. Moving the root between layouts must preserve the same logical snapshot.
  [Snapshot tests](../../tests/portable-specification.t) compare three revisions in clean clones with Git line ending conversion enabled. [Technical amendment tests](../../tests/telos-technical.t) cover publications that share the same reviewed Markdown. An offline check of [GateSlip](../reviews/live-gateslip-meter-2026-12-20.md) revision 1 produced the same digest in both layouts and matched the original publication, including both entities, five decisions and four technical choices.

- [x] **Resolve one root.** [Discover the Project](../cli-reference.md#find-or-link-a-specification) from either layout or a linked implementation. [Tests](../../tests/specification-root.t) cover linked worktrees, repository moves, a stale snapshot with a newer local head, conflicting identities and plain directories. In an offline GateSlip trial, a dedicated checkout and two linked implementation clones returned byte-identical publications. Both links retained their IDs when repaired after the specification moved.
- [x] **Preserve authority.** [Inspection](../cli-reference.md#inspect-an-edited-specification) matches the complete publication to a resolved decision and its pinned inputs. [Tests](../../tests/telos-technical.t) cover edits, a merge, an unrelated implementation commit, consecutive delegated amendments and rebuilding the dependency index in a clean clone. [Work tests](../../tests/telos-work.t) require a verifiable decision for new requests and recover existing receipts after decision loss.
  In an offline copy of GateSlip revision 1, removing the `admission-slip` dependency on `capacity` and recomputing the manifest digest preserved the reviewed Markdown byte for byte. Inspection reported `modified`. Removing the workflow ledger from the unchanged copy yielded `unverified`. Restoring it reproduced the original `approved` inspection byte for byte.
- [x] **Recover publication.** [The publisher](../../lib/SpecificationPublication.pm) validates the proposed revision in a rolled-back transaction. It journals the request, expected parent, exact commit and content digest before [updating the branch](../../lib/SpecificationGit.pm) with a compare-and-swap. A final transaction records the revision, event, optional admission and receipt together. A reader can see the Git commit before this transaction finishes. Subscribers see only completed publications.
  [Recovery tests](../../tests/specification-publication.t) interrupt both sides of the Git update, prune dangling objects, abort SQLite finalization, race a competing writer and replay an approved admission. [The starter workflow](../../tests/telos-technical.t) recovers a lost Git acknowledgement through controller observation and publishes two subsequent delegated revisions.
  A fresh Project published two revisions into a bare repository. A linked reading copy fast-forwarded to the second receipt's digest. An offline upgrade of GateSlip from schema 12 to 13 attached the exported branch without republishing. Its original approval and digest matched, with one publication, zero new Git writes and clean SQLite integrity and foreign-key checks.
- [x] **[Migrate existing history](../cli-reference.md#migrate-existing-specification-history).** The [migration](../../lib/SpecificationMigration.pm) shares the publication lock and verifies each committed snapshot against its Telos reference before one branch update. The [migration tests](../../tests/specification-publication.t) cover interruptions before and after the ref update, object pruning, changed source history, a concurrent writer, failed activation, rollback and subsequent publication. [Offline reads](../../tests/portable-specification.t) cover retired contracts. [Adoption tests](../../tests/project-specification.t) preserve an open draft and reserved visit across migration.
  On a schema 12 copy of [LabelEditions](../reviews/live-delegated-editions-2026-12-17.md), three migrated commits in a fresh clone matched three original digests. Inspection with the copied decision ledger recovered the original approval, a delegated revision under that approval and the second approval. A forced SQLite failure after Git accepted the same chain on a second branch left activation pending. Rollback restored local publication and retained all three commits. Reattaching the branch preserved all three event records and publication receipts. Git and SQLite integrity checks passed.
- [ ] **Exercise cross-repository Work.** Use a dedicated specification repository and two implementation repositories for one Feature. Pin the specification and both implementation commits in verification evidence. Advance one repository and check which evidence still applies. Repository membership alone grants no permission to provision, write or push.

## Authority checkpoint

The [scripted authority test](../../tests/telos-authority.t) exercises two projects through approval and technical planning. The proposed SQLite switch reaches implementation where the choice is delegated. Where PostgreSQL is required, the workflow rejects the switch, accepts a corrected plan and keeps the index choice delegated, all under the same operator approval. The test supplies classifications. Semantic accuracy on live interviews still needs evaluation.

[Workflow policy](../telos-workflow.md#decision-authority) selects the interpreters and correction transitions. The approved text and the initial technical proposal are recoverable per Spec revision. Subsequent implementation choices are pinned to workflow history. A [delegated technical revision](../telos-workflow.md#revise-a-delegated-technical-choice) can also persist a changed choice as the basis for future briefs.

## Work checkpoint

The [scripted comparison](../../tests/telos-work.t) delivers an approved statement, opens Work for a missing row, and sends a PDF request to review. It checks exact quotations, invalid IDs, dependency cycles, a lost acknowledgement, a fresh Run, the pending delivery gap and Work-bound verification. It exercises feedback submitted as a follow-up brief. An in-workflow feedback decision still follows the routes its author configured. In the [StageCards trial](../reviews/live-stagecards-2026-12-17.md), Sol distinguished a missing cue from a new timing requirement. The correction reused a stored artifact and produced its own verification. The amendment also moved a layout decision from delegated to required.

The [exploration test](../../tests/telos-exploration.t) records two drafts under one specification, recovers a lost acknowledgement, binds operator feedback to a preview and sends research findings directly to Telos. Both drafts remain provisional when the first publication occurs. The [canvas test](../../tests/web/canvas.mjs) opens the draft from Work and sends feedback after a reload. The [migration test](../../tests/project-specification.t) preserves accepted Work, revisions, requests, tags, evidence and acceptance authority from schema 10.

## Mixed brief

The [starter](../telos-workflow.md#mixed-briefs) supports the [design's](../project-specification.md#interpret-every-brief-in-context) multiple outcomes from one brief. The [scripted trial](../reviews/mixed-brief-2026-12-18.md) exercises the following cases.

- Let the configured workflow determine whether the repair is independent. Cite an existing commitment and preserve its exact publication and Work scope. A repair that depends on a proposed change must wait for that decision.
- Exercise approval and rejection of the new capability while the independent correction is in flight. Preserve the correction and keep the new scope out of the old delivery. Verify that replay cannot duplicate either outcome or expand the Run grant.
- Keep a workflow that sends the whole brief to review available. The controller must not infer the split. Exercise a separate decomposition stage on just the amendment.

[RowProof](../reviews/live-rowproof-2026-12-18.md) compared two live briefs against the same revision and damaged copy. Telos sent a PDF-only change through review. When asked for the corrected CSV too, it opened independent Work that completed after the PDF proposal was withdrawn.

The [interview scenario](../reviews/work-during-interview-2026-12-18.md) exercises the [design's feedback rule](../project-specification.md#interpret-every-brief-in-context) before a proposal is ready. The starter can ask a question in parallel with independent Work. Projects can also keep both requests on hold. The test covers a corrected premise, an answer, cancellation, lost acknowledgement and replay.

In [PrintChoice](../reviews/live-printchoice-2026-12-18.md), live Telos asked which format the recipient required. Only the unconditional repair started while the question was open. It retained the same Work and approval across a controller restart, then verified after the trial operator ended the interview.

## Focus a brief

The [CLI and canvas](../telos-workflow.md#focus-a-brief) can identify a System or Feature within a pinned Project revision. The configured workflow decides which commitments apply.

- In the [contract tests](../../tests/telos-contracts.t), a brief about a report leads through a separate decomposition workflow to a change in the shared ledger. The export and report both depend on that System. Replaying the brief after publication preserves the earlier ledger revision. Unknown selections and attempts to substitute another Feature fail.
- The [canvas test](../../tests/web/canvas.mjs) exercises selection, reload, a renamed workflow, a parallel question and the original brief history. The provider responses are scripted.

In [TillPair](../reviews/live-tillpair-2026-12-18.md), two live briefs selected the same cashier slip. The correction pinned the cashier slip directly and settlement as a dependency. A new fee rule advanced settlement and changed both reader outputs. The earlier acceptance stayed attached to the original revision. Replaying the briefs after publication retained their original context.

## Recovery during corrective Work

The TillPair verifier had a follow-up allowance and no deadline. The trial operator stopped one silent visit. [Read-only deadlines](../reviews/live-verification-deadline-2026-12-15.md) already support automatic repeat when a workflow sets a time budget.

The [controlled recovery trial](../reviews/project-verification-2026-12-18.md) applied a [Project ceiling](../servitor.md#set-a-verification-budget) to Setup's new and revised selections. A stopped verification retained its reported usage. The fresh verifier checked the same candidate and Work against the original approval and contract revisions. An untimed control exceeded the test deadline in one successful visit. Silence alone cannot establish that an executor has failed.

The [live GateSlip trial](../reviews/live-gateslip-2026-12-18.md) let Setup choose the workflow and follow-up allowance. A controlled delay interrupted the first correction verifier. A fresh Sol session automatically verified the same candidate and pinned Work under the same approval. Both usage reports settled in the corrective Run and the downloaded artifact matched all 33 expected bytes.

In the [scripted exhaustion trial](../../tests/telos-work.t), a theme correction reached review under its own Run while the invoice verifier was queued. Once released, the invoice check and its two follow-ups each reached the pinned two-second ceiling. The delivery stayed incomplete and the corrective Run settled all three usage reports. Improvement received the exact Work, approval, candidate, and failed checks. Its separately configured workflow performed a new verification on the retained candidate under the same Run. The theme correction verified after the original invoice candidate recovered. The delivery report kept both results and the earlier checks.

The [recovery regression](../../tests/telos-work.t) holds the independent theme verifier in review until the invoice correction has recovered. Eligibility waits for sibling selections with the same Work reference. Superseding an exhausted request before the offer, after the offer, or after the assessor is queued prevents further provider attempts. The original delivery checks remain available in history.

## Reconciliation checkpoint

The [reconciliation tests](../../tests/project-reconciliation.t) cover technical changes, late evidence, retirement, Project constraints, historical targets and delayed or omitted workflow inputs. The [delivery scenario](../../tests/telos-work.t) holds an independent review across a change to ledger rounding. Setup sees the affected Features and records a plan to keep the theme. A late success stays on the earlier publication. Replaying its verification against the same candidate on the new revision requires another check. The fixture supplies the workflow judgment.

In the [live StallClose trial](../reviews/live-stallclose-2026-12-17.md), Setup cited the original verification action, changed the writer and reviewer instructions and checked both dependent payouts. The new Project text also required a byte comparison against the old card. All prior findings required review. The [LabelPair follow-up](../reviews/live-labelpair-2026-12-17.md) isolated a delegated format change. Setup kept the unrelated marker finding as a baseline while verifying both changed labels and the exact marker on the new candidate.

## Technical revision checkpoint

LabelPair required two decisions with the same approval digest. The configurable Spec workflow now offers a separate `technical` route. The [scripted scenario](../../tests/telos-technical.t) exercises the following acceptance cases. A read-only replay of the saved LabelPair handoff selected the first approval and advanced only the date System. In the [live repeat](../reviews/live-delegated-editions-2026-12-17.md), the unmodified starter selected the technical route. Changing the required marker text then triggered a second operator review. All three deliveries verified independently.

- Start with a published, approved Spec and an explicitly delegated topic already cited by one System. Change only that choice and its basis. Keep Project prose, operator decisions, contract identities, operator text, dependencies and topic bindings fixed for this first case.
- Validate against the exact Project head at publication. Preserve the approval reference and record the technical revision's own publisher, operation and inputs. Show that replay returns the same publication, concurrent changes cannot overwrite the head and a missing approval cannot be supplied by an executor.
- Let Setup use the new contract revisions and reconcile evidence under the new Run. Preserve every earlier delivery and its accounting. A reused approval grants no additional resources or external effects.
- Exercise a changed requirement, a new topic, a different dependency and a stale proposal. Keep operator review available for changes beyond this route. Workflows may still ask for feedback.

## Subsequent acceptance cases

- [x] **Authority.** In two otherwise identical projects, let Telos choose SQLite or PostgreSQL when storage is delegated. Require PostgreSQL in one project and reject an autonomous switch there. Distinguish a preference, a requirement and a report about an existing installation. Preserve technical discretion over indexes in both.
- [x] **[Configurable decomposition](../telos-workflow.md#configurable-decomposition).** Define a Project-configured workflow that proposes independently versioned Project, System and Feature contracts. Run the same brief through the default and a replacement with different stages and different boundaries. Neither the controller nor storage should infer the split. Validate references, revisions and authority consistently across both workflows. Exercise a Feature spanning two Systems and two Features sharing a System. Trace each technical decision to its basis. The [scripted comparison](../../tests/telos-contracts.t) checks an empty draft, both workflow routes, invalid proposals, retirement and historical dependency resolution. In StallClose the default workflow independently identified the shared System, its two consumers and a third independent Feature.
- [x] **Exploration.** An undecomposed Project draft can support read-only research or a Markdown prototype with feedback. Keep the assumptions and result separate from approved commitments.
- [x] **Brief interpretation.** Compare a request for a new capability with a defect already covered by an approved requirement. The latter should open corrective Work without republishing unchanged intent. Show how prototype feedback can lead to either outcome.
- [x] **Work and evidence for a covered brief.** Pin the relevant contract revisions when planning and dispatching. Exercise one Work item affecting several entities, including the constraints inherited from the Project. Show the applicable contracts to implementation and independent review.
- [x] **[Coverage beyond follow-up briefs](../telos-workflow.md#link-findings-to-contracts).** The [delivery tests](../../tests/delivery-evidence.t) exercise configurable coverage, incomplete reports and forged pins. [Manual Work tests](../../tests/project-reconciliation.t) check revision-specific scope, dispatch, trace and evidence. The [end-to-end test](../../tests/telos-work.t) retains a theme finding from the same delivery as an affected export. A delegated acceptance decision cites verified actions separately from delivery.
- [x] **[Reconciliation](../telos-workflow.md#reconcile-a-changed-specification).** Change a shared ledger rule during delivery. Identify the affected Features, reassess evidence against the new rule and retain unrelated results. Verify that a stale success cannot silently satisfy the changed contract.
