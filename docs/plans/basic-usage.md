# Implementation tasks for basic autonomous usage

14 December 2026 · [Milestone specification](../basic-usage.md) · [Roadmap](../../ROADMAP.md) · Baseline `afbb86a`

**Next task is U03.** Work in dependency order. Each checkbox represents a reviewable change with its own acceptance check. Record the commit and evidence here when closing a task. Keep incomplete phases opt-in so an existing project can keep running throughout the migration.

## Architecture findings that affect the order

| Current behavior | Consequence for this milestone |
| --- | --- |
| [CLI dispatch](../../bin/servitor) starts the controller with `run` and already exposes `web`. [Project workflows](../../lib/ProjectWorkflows.pm) resolve both project artifacts and compatibility defaults. | Add a project initializer and a controller entry point. Keep one controller and reuse the web server. |
| [Workflow dispatch](../../lib/WorkflowDispatch.pm) selects providers directly. [Workflow checks](../../lib/WorkflowCheck.pm) already use `executor` for a local executable. The [provider loop](../../lib/provider-loop) consumes a single fallback. | Establish a distinct named capability reference before changing dispatch. Preserve local program execution and legacy provider selection. |
| [Resource admission](../resources.md) checks configured resources. [Measured Runs](../authorizations.md) require positive allocations and known counters. | Subscription quota belongs to a shared resource. Represent permission to use available quota explicitly. A missing grant must keep its current meaning for old measured Runs. |
| The [current interview](../../workflows/telos-interview.json) asks, drafts, collects approval and publishes in one workflow. | Separate interpretation from drafting. Preserve revision binding, decision replay and in-flight interviews. |
| [Subscription sources](../../lib/SubscriptionSources.pm) distinguish publication from quiescence. Normal new subscriptions start at the current event frontier. The existing delivery path can start directly on publication. | Route approved work through Setup once. Explicitly start newly installed work for the triggering revision. Avoid both a missed first Spec and double delivery. |
| [Workflow proposals](../workflow-proposals.md) can assess alternatives. [Reflection](../../workflows/reflection.json) observes quiescence. | Reuse available checks and observations. Add authorized installation and follow-through. A comparison or assessment alone changes no execution strategy. |

## A. Resolve capabilities and authority

- [x] **U01 — Define executor profiles and ordered resolution.** No prerequisites. Add a versioned project configuration with named providers and executor profiles. Each alternative carries its provider reference and invocation settings. Resolve policy separately from provider I/O. Use a distinct field for a profile reference because local stages already use `executor`. Extend [workflow checks](../../lib/WorkflowCheck.pm).
  - **Pass when** a workflow can be checked against a profile with two differently configured routes. Missing references, ambiguous stage declarations and malformed settings fail before launch. The resolver preserves order, returns reasons for exclusions and handles a shared resource. Existing local and direct-provider fixtures still pass.

  - **Completed 15 December 2026** in [03508d3](https://github.com/RecursiveServitor/ServitorCLI/commit/03508d3fac5e161da8d4c16e09e5557438cc31a9). [83 checks](../../tests/executor-profiles.t) cover [profile previews](../executor.md#preview-an-executor-profile), child workflows, exclusion reasons, invalid settings and legacy paths. The 18 regression suites passed another 689 checks.

- [x] **U02 — Dispatch a named executor through a real adapter boundary.** Needs U01. Carry profile, pinned settings and actual route through [dispatch](../../lib/WorkflowDispatch.pm), scheduled attempts, recovery, retries and session handling. Reuse executable discovery. Keep credentials out of receipts. Provide one supported preset and a scripted executable implementing the same contract.
  - **Pass when** two profiles using one executable receive different model or effort settings. Trace shows the selected route. After restart the same visit uses its pinned request. A route change cannot send a session handle to an incompatible provider. Run [dispatch](../../tests/workflow-dispatch.t) and [session](../../tests/provider-sessions.t) regressions.
  - **Completed 15 December 2026** in [1d4b34c](https://github.com/RecursiveServitor/ServitorCLI/commit/1d4b34c1c43b17b22f39077423d166672e61c441). [Dispatch tests](../../tests/profile-dispatch.t) exercise two profiles on one executable, paused routes, launch replay, retry, admission waits and independent recovery after configuration edits. Session reuse requires matching settings. The bundled Codex adapter forwarded model and effort to a local stand-in. [Trace and receipt details](../executor.md#dispatch-an-executor-profile) are documented. All 858 checks across 21 suites passed on Forge without a live subscription call.

- [ ] **U03 — Resolve project defaults into a Run.** Needs U01. Extend [authorization](../../lib/Authorization.pm) and [accounting](../../lib/RunAccounting.pm) with explicit subscription access and optional counter limits. Resolve project defaults and deliberate per-Run overrides before the first call. Persist the effective grants and their origin. Reuse the same Run on submission replay. Preserve legacy unbound, measured and shadow semantics.
  - **Pass when** a subscription works without a made-up token ceiling, a Run can impose a smaller budget and another Run remains independent. Project edits do not widen an existing grant. An unauthorized metered fallback cannot start. Pause, closure, missing reports and late settlement still work. Extend [measured Run tests](../../tests/measured-runs.t).

- [ ] **U04 — Observe provider quota separately from usage.** Needs U01. Define an optional provider observation and a typed invocation outcome for quota exhaustion. Include shared quota scope, observation time, source and reset hint when available. Support providers that reveal exhaustion only on invocation. Implement the supported preset using recorded or synthetic responses. Keep actual consumption reports independent.
  - **Pass when** fixtures distinguish known availability, exhausted quota, unknown or stale information, authentication failure, temporary error and malformed output. Profiles on the same subscription see the same exhaustion. A missing observation never fabricates a balance or an exhaustion event.

- [ ] **U05 — Apply ordered fallback and durable suspension.** Needs U02, U03, U04. Recheck authority, quota, resource capacity and launch guards for the actual route at provider entry. Extend [admission waits](../../lib/AdmissionWait.pm) and existing controller claim release. Preserve completed attempts and reported usage. For an ambiguous invocation reconcile effects before starting another route.
  - **Pass when** an exhausted first route selects the second, shared exhausted aliases are skipped and a newly refused alternative incurs no attempt. If all quotas are exhausted, the visit parks, unrelated work advances and a recheck after restart resumes once. Exercise a quota error after entry, a multi-step fallback, a paused Run and a lost acknowledgement in [controller tests](../../tests/controller-admission.t).

- [ ] **U06 — Emit availability events and expose them on the canvas.** Needs U05. Record exhaustion and recovery transitions with project, executor, cause, affected work and next check when known. Expose a replayable consumer hook. Use the web interface as its first consumer. Support rechecking without a browser. Show inherited Run settings and allow overrides in the composer.
  - **Pass when** repeated polls, simultaneous waiting visits and reconnects yield one exhaustion notification per executor per outage. Recovery clears the active notice and a later outage emits again. A budget hold, busy slot or individual failed route does not claim that all quotas are exhausted. Verify with a second test consumer and [Chromium](../../tests/web/canvas.mjs).

## B. Establish intent and approval

- [ ] **U07 — Add the project command foundations.** Needs U02, U03. Teach [the CLI](../../bin/servitor) to initialize a project from a versioned bundle and start the existing controller. Support optional preset configuration, custom executables and clear prerequisite diagnostics. Preserve existing files. Stage and validate before activation. Use a fixture bundle until U17 installs the complete defaults.
  - **Pass when** a blank directory and an existing checkout can initialize twice, recover from an interrupted copy and retain edited files. A conflict names the affected file without overwriting it. Initialization invokes no inference. `start`, existing `run` and loopback `web` operate on the same project. Scheduled launch inspection still works.

- [ ] **U08 — Hand off a workflow result durably.** Needs U02, U03. Use [composition](../workflow-composition.md), [project receipts](../../lib/ProjectWorkflows.pm) and existing effects where possible. Let policy identify a destination, bind inputs to an immutable result and retain the initiating Run and causal history. Add only missing general operations. Support returning feedback to a new visit without mutating earlier results.
  - **Pass when** two arbitrary, renamed workflows hand off a result, return a correction and continue. A crash on either side of the handoff does not lose a result, duplicate a child or change the Run. A result cannot choose new spending authority.

- [ ] **U09 — Ship the Telos workflow.** Needs U08. Bind composer input to an interpreter, persist the evolving intent and store pending decisions separately from established commitments. Implement the [interview behavior](../basic-usage.md#interview-and-specification) in the artifact and its role instructions. Preserve relevant project context and prior revisions.
  - **Pass when** a complete brief reaches drafting with zero questions, a discoverable fact is investigated, a real conflict produces a concise choice, and a correction invalidates a stale question. Resume after disconnect with the earlier answers and their rationale intact.

- [ ] **U10 — Ship the Spec workflow and approval boundary.** Needs U09. Draft from the interview result. Carry concrete deliverables and acceptance evidence. Use the existing decision and publication operations to bind approval to the reviewed candidate. Allow a direct redraft or a return to Telos. Preserve approval provenance, the Run and any narrower effect grants.
  - **Pass when** rejection starts no implementation, stale approval fails, and replay publishes one approved revision. Both correction paths retain the operator's feedback. An existing [combined interview](../../tests/telos-interview.t) can still finish.

- [ ] **U11 — Follow the objective across the UI.** Needs U06, U10. Connect the brief, interview record, reviewable Spec, correction and approval through the existing composer, decision UI, graph and Runs panel. Use declared relationships and capabilities to follow the handoff.
  - **Pass when** a reload between any two decisions restores the correct revision, draft text and Run. Renaming workflow and state IDs leaves the operator interaction usable. No second routine approval appears after publication. Extend [browser tests](../../tests/web/canvas.mjs).

## C. Establish and improve execution

- [ ] **U12 — Expose a catalog and a safe workflow installation operation.** Needs U01, U08. Let an authorized workflow inspect installed selections and optional examples, check a candidate, and install or replace an explicitly scoped selection. Reuse [workflow checks](../../lib/WorkflowCheck.pm) and policy pinning. Bind each write to its expected prior selection, candidate content and operation ID. Preserve the prior revision. Installation cannot confer new executable, spending or external-effect permissions.
  - **Pass when** original, edited and newly authored artifacts can be installed. Invalid inputs leave the prior selection usable. A competing edit conflicts, a lost receipt replays and existing visits retain their definitions. Test interruption between artifact creation and selection change.

- [ ] **U13 — Ship Setup for each approved Spec.** Needs U10, U12. Subscribe the default Setup workflow to approved publications, with durable identity per project and publication. Give its executor the exact approved revision, project context, catalog, active workflows and applicable grants. Let it reuse, install, adapt, combine or create workflows. Include the option to customize or replace Improvement.
  - **Pass when** the first Spec needs installation, a second reuses a selection unchanged and a third requires a new workflow. A direct publication without the required approval cannot authorize work. Replaying a publication produces one Setup decision. Concurrent Setup visits respect intervening project edits.

- [ ] **U14 — Start the selected work for the triggering revision.** Needs U13. Record the chosen workflow revisions and start them through the durable handoff. Keep optional implementation templates dormant until selected. Resolve overlap with existing publication subscribers and compatibility delivery explicitly. Preserve existing project behavior until migration.
  - **Pass when** a workflow installed after publication receives exactly the Spec that caused installation. Restart between selection, activation and the first child. Each intended child starts once with the correct Run. No older Spec is replayed. A pre-existing delivery path cannot start duplicate work. Extend [publication](../../tests/project-publication.t) and [subscription](../../tests/subscription-dispatch.t) tests.

- [ ] **U15 — Deliver against the actual Spec.** Needs U14. Package the existing software delivery path as an optional example. Exercise a second, non-software workflow that produces a document. Link each deliverable, verification result and remaining gap to its approved revision. Reuse [evidence handling](../../lib/ObligationEvidence.pm) and [workflow recovery](../../lib/WorkflowRecovery.pm). Let project policy judge sufficiency.
  - **Pass when** a missing verification result triggers follow-up, a repairable execution problem is resolved within authority and the terminal result identifies what was actually delivered. A document can be delivered without a Git merge or build. A quiet controller with missing deliverables cannot report success.

- [ ] **U16 — Ship a distinct Improvement workflow.** Needs U12, U14. Start with [quiescence and reflection](quiescence-and-reflection.md). Inspect prior work and outcomes, distinguish a legitimate wait from a failing strategy, and choose whether to investigate, add work, change a selection or leave it alone. Use U12 for changes and U08 to continue the affected objective. Attribute paid work explicitly. Avoid charging a mixed project snapshot to an unrelated Run.
  - **Pass when** an inadequate strategy is replaced and the stalled objective continues without rerunning Setup or repeating completed effects. A quota wait and unchanged idle snapshot do not trigger repeated paid investigations. Setup can replace Improvement. Earlier evidence survives. Exercise [quiescence](../../tests/quiescence.t) and [selection recovery](../../tests/selection-recovery.t).

## D. Make the ordinary path the acceptance test

- [ ] **U17 — Install the four defaults together.** Needs U07, U11, U15, U16. Wire editable Telos, Spec, Setup and Improvement artifacts into `init`. Publish examples as options. Include role files, provider setup, project defaults and subscription activation. Update the [quick start](../../README.md), CLI help and upgrade instructions only when the paths work.
  - **Pass when** the three commands work on a fresh project without manual registry edits. Repeat with an existing project and renamed copies of all four workflows. Confirm independence from the example software workflow, provider brand, browser lifetime and an existing Git branch.

- [ ] **U18 — Exercise the milestone end to end.** Needs U17. Implement the [duplicate-file acceptance case](../basic-usage.md#acceptance-case) in a disposable project. Drive the public CLI and web interface. Capture the agreed Spec, exact deliverables, independent checks, executor attempts, recovery history and final Run state. Include a second objective in the same project.
  - **Pass when** a scripted regression covers the checkpoints below. Separately record a trial in which an executor must diagnose the obstacle without a scripted answer. Use existing authorized resources only. If that trial is pending, report orchestration coverage and leave the judgment claim open.

## Release evidence

| Check | Evidence to retain |
| --- | --- |
| Fresh start and reconnection | Commands, initialized files, preserved edits, resumed interview and one approved revision |
| Correct delivery | Run the delivered command against nested identical files, equal-size different files and a unique file. Verify exact groups, savings under the agreed convention, unchanged content and no created, removed or renamed input files. |
| Independent recovery | Introduce a solvable obstacle such as an unavailable optional utility. Record discovery, chosen repair, resulting evidence and any operator intervention after approval. |
| Quota and authority | Force an ordered fallback, then exhaust all alternatives. Observe one event, progress on an unrelated executor, a restart and one resumption. Verify each attempt's Run, resource and actual provider. |
| Reuse and adaptation | Show a second approved revision reaching Setup, an unchanged selection reused, an inadequate strategy improved, and earlier work still attributable. |

Release evidence must identify the tested revision and distinguish scripted, observed and outstanding results. Keep credentials and private provider transcripts out of fixtures. R6 remains deferred. Its earlier proposal to create a workflow creator should be reconsidered against the capabilities Setup now has when that trial is revisited.
