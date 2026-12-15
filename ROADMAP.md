# ServitorCLI architecture roadmap

14 December 2026 · Discretion audit baseline `370df77` · [Operator intent](docs/telos.md) · [Executor discretion audit](docs/reviews/executor-discretion-2026-12-13.md) · [Earlier alignment audit](docs/reviews/telos-alignment-2026-12-13.md)

**Goal** — The operator describes an intent. Machine intelligence works out how to realize it, resolves obstacles and learns from outcomes. Workflows can invite participation throughout delivery, including repeated prototype feedback. Escalate unresolved conflicts between objectives when the available context cannot settle them. Continue safe independent work and make reversible assumptions visible. Respect actual limits on authority.

**Basic autonomous Servitor usage completed 15 December 2026.** The [implementation plan](docs/plans/basic-usage.md) for the [14 December interview](docs/basic-usage.md) is complete. [U18 evidence](docs/reviews/basic-usage-2026-12-15.md) covers two scripted deliveries and a separate live repair visit. R1–R5 remain the foundation for authorization and accounting. R6 is deferred and I1–I3 remain paused.

**Change of direction.** M1–M4 delivered working defaults. M5 delivered optional proposal, comparison and assessment tools. Further dedicated M5 development is paused. The audit found the same problem across the controller. A project can change a workflow and still be bound by state names, prescribed next actions or a built-in scoring rule. The sequence below supersedes the earlier M5 queue. Reversible improvement remains a goal.

## Basic autonomous usage

The operator starts a fresh or existing project with `servitor init`, `servitor start` and `servitor web`. The default path goes from a brief through clarification as needed to an approved Spec. Setup selects or creates workflows for each approved revision. Improvement can change a failing strategy. These are replaceable project workflows. The runtime supplies general primitives.

| Tasks | Outcome |
| --- | --- |
| [U01–U06](docs/plans/basic-usage.md#a-resolve-capabilities-and-authority) | Named executors, ordered provider fallback, shared quota observations, Run defaults and availability events |
| [U07–U11](docs/plans/basic-usage.md#b-establish-intent-and-approval) | Project commands, durable handoffs, separate Telos and Spec workflows, and review on the canvas |
| [U12–U16](docs/plans/basic-usage.md#c-establish-and-improve-execution) | Installation, Setup, delivery against the actual Spec and independent Improvement |
| [U17–U18](docs/plans/basic-usage.md#d-make-the-ordinary-path-the-acceptance-test) | Editable defaults, ordinary first use, autonomous recovery and a second objective in the same project |

**Milestone evidence.** Demonstrate the [duplicate-file case](docs/basic-usage.md#acceptance-case) from initialization through verified deliverables. Distinguish scripted orchestration from observed judgment. The operator should not have to repair a problem an executor can solve within its authority.

**U01 complete, 15 December 2026.** [Executor profiles](docs/executor.md#preview-an-executor-profile) support ordered route inspection and static workflow checks. A provider outage excludes that adapter, while a resource pause excludes every route sharing the pool. On Forge, 772 checks across 19 suites passed, including [83 profile checks](tests/executor-profiles.t). No provider calls were needed to inspect the profiles.

**U02 complete, 15 December 2026.** [Profile dispatch](docs/executor.md#dispatch-an-executor-profile) pins the provider, model and effort across restarts, retries and admission waits. Recovery selects its own profile. Traces expose the selected routes and session reuse requires compatible settings. On Forge, 858 checks passed across 21 suites using scripted providers.

**U03 complete, 15 December 2026.** [Project defaults and Run overrides](docs/authorizations.md#set-project-run-defaults) authorize subscriptions without an artificial ceiling and paid resources with explicit limits. Replaying a submission preserves the original Run, effective grants and provider names. On Forge, 1,117 checks passed across 28 Perl suites plus 29 web tests, including 20 Chromium scenarios.

**U04 complete, 15 December 2026.** [Quota observations](docs/resources.md#observe-provider-quota) can come from an external observer or from an invocation. Profiles share evidence through their mapped resource. Expired evidence yields unknown availability. The optional Codex observer and session adapter were exercised with synthetic responses. On Forge, 1,061 checks passed across 27 suites.

**U05 complete, 15 December 2026.** [Executor profiles](docs/executor.md#dispatch-an-executor-profile) check routes in order at each attempt. A visit with no eligible route releases its queue claim and waits for the controller to resume it. Ambiguous writable failures go through recovery. [Controller tests](tests/profile-admission.t) verify that restart preserves the visit, route history and usage.

**U06 complete, 15 December 2026.** [Replayable availability events](docs/executor.md#follow-executor-availability) drive one active notice per affected executor. The controller rechecks evidence independently of the browser. The [composer](docs/authorizations.md#set-a-budget-on-the-canvas) shows inherited settings and lets the operator replace or remove individual grants for one Run.

**U07 complete, 15 December 2026.** [Project initialization and startup](docs/servitor.md#initialize-and-start-a-project) install an editable starter Interview and reuse the foreground controller. The installer preserves customizations and validates a staged bundle without calling providers. U17 supersedes this first bundle for new projects.

**U08 complete, 15 December 2026.** [Workflow handoffs](docs/servitor.md#hand-off-a-result-to-another-workflow) preserve the incoming result and Run across restarts. A correction starts a fresh visit linked to the earlier review. Project policy selects the destination and inputs.

**U09 complete, 15 December 2026.** The opt-in [Telos workflow](docs/telos-workflow.md) separates interpretation from drafting. It records commitments, evidence and rationale, can proceed without questions and preserves corrections across restarts.

**U10 complete, 15 December 2026.** The opt-in [Spec workflow](docs/telos-workflow.md#review-a-spec) keeps both correction paths under the initiating Run. Approval binds the published text to the exact review. Interrupted publication resumes from its receipt.

**U11 complete, 15 December 2026.** The [canvas and Runs panel](docs/telos-workflow.md#follow-a-brief-on-the-canvas) connect the brief, interview, corrections and exact approval across reloads. A project can rename workflows and states while retaining this navigation.

**U12 complete, 15 December 2026.** The [workflow catalog and installer](docs/servitor.md#inspect-and-install-workflows) support scoped, validated replacement with conflict detection, replay and preserved prior revisions. The draft and review example is optional.

**U13 complete, 15 December 2026.** The opt-in [Setup workflow](docs/telos-workflow.md#add-setup-after-approval) receives each approved revision once, can reuse or change project workflows, and records the selected revisions and rationale. Stale choices return to the designer.

**U14 complete, 15 December 2026.** [Setup](docs/telos-workflow.md#add-setup-after-approval) now starts the chosen revisions together under the same Run. Recovery preserves the approved Spec and every selection across controller restarts. Publication routing keeps legacy admissions on the existing delivery path.

**U15 complete, 15 December 2026.** The optional [delivery workflows](docs/servitor.md#inspect-delivery-against-an-approved-spec) verify Git commits or stored artifacts against the approved Spec. Missing checks and failed outputs can return to execution. Use `servitor project deliveries` to follow the evidence and remaining gaps.

**U16 complete, 15 December 2026.** The opt-in [Improvement workflow](docs/telos-workflow.md#reconsider-a-stalled-delivery) can investigate, rest, change a selection or add missing work for one stalled delivery. The continuation retains the approved revision, Run and earlier evidence. Quota waits and completed siblings stay out of automatic reconsideration.

**U17 complete, 15 December 2026.** [New projects](README.md#telos-project-canvas) get editable Telos, Spec, Setup and Improvement workflows, role files and optional execution examples. The starter includes a subscription preset and supports a custom provider. Earlier installations retain their configuration. See [upgrade instructions](docs/servitor.md#upgrade-an-existing-project).

**U18 scripted acceptance passed, 15 December 2026.** The [duplicate-file regression](tests/acceptance/duplicates.mjs) delivered two approved revisions through the CLI and web API. It covered ordered fallback, work during a quota outage, restart, repair, Setup reuse and Improvement. Both commits passed independent command checks. All 22 attempts reconciled with usage and Run history.

**U18 independent recovery passed, 15 December 2026.** [Sol](docs/reviews/basic-usage-2026-12-15.md#independent-recovery-with-sol) reproduced the first candidate's failure, isolated the cause, tested a correction in memory and returned the repaired executable. The adapter committed it unchanged. The other visits remained scripted. The next trial used live executors throughout.

**Live project trial, 15 December 2026.** [The Markdown link checker](docs/reviews/live-markdown-link-checker-2026-12-15.md) reached verified delivery with Sol on every visit. Improvement installed a new workflow after the repair limit. A stalled read-only visit needed manual stop, usage reconciliation and an explicit retest. [0e9191e](https://github.com/RecursiveServitor/ServitorCLI/commit/0e9191e80a0e09afe18e39e6a8c358b3889822ca) addresses profile cleanup and the blocked Retry path. Unattended recovery remains open.

**Codex session accounting, 15 December 2026.** The [adapter](docs/resources.md#codex-session-accounting) reports increments on resume. A [scripted replay](tests/codex-usage.t) of the live trial's two repairs matched the final session totals. Missing baselines leave usage unknown. Historical entries are unchanged.

**Operator participation, 15 December 2026.** The [prototype feedback case](docs/telos-workflow.md#ask-for-prototype-feedback) takes two rounds of input after approval. The workflow retains each draft, spends no quota during the wait and independently verifies the chosen version. Count deliberate participation separately from technical intervention.

**Interrupted verification, 15 December 2026.** The [canvas](docs/servitor.md#workflow-retry-and-recovery) shows long attempts and recent activity. Confirmed stops release active reservations and keep unreported usage unknown. The [delivery regression](tests/spec-delivery.t) exercises a workflow-defined [attempt deadline](docs/servitor.md#define-a-delivery-check), rejection of a premature result and a fresh check on the same candidate. A timeout is opt-in. The [two-revision acceptance test](tests/acceptance/duplicates.mjs) verifies that the scripted executor removes private checkouts, preserves the original checkout and retains every candidate on a branch.

**Regression evidence on Forge.** The recovery changes through [72a4084](https://github.com/RecursiveServitor/ServitorCLI/commit/72a4084) passed 1,117 checks across 17 Perl suites and 13 checks across two shell suites. The web run passed 36 tests. The two-revision acceptance scenario also passed. Providers were scripted. The deadline scenario deliberately wrote a passing report before hanging. Servitor discarded that report, preserved missing usage and launched a fresh check for the same commit under the same Run.

**Next live validation.** Use Sol throughout a fresh project on Forge. Record the approved revision, Run, all operator interactions and provider attempts, then independently verify the delivered commit. Compare worktrees and retained references before and after delivery. Report whether Setup chose a deadline and whether any recovery actually ran. A normal completion alone cannot establish recovery from an interruption.

## Budgeted Runs before self-development

14 December 2026 · [Current metering contract](docs/resources.md) · [Baseline tests](tests/resources.t)

At the [audit baseline](docs/reviews/budgeted-runs-2026-12-14.md), unrelated launches shared a project threshold and a refusal could fail a workflow before provider entry. The [budgeted Runs plan](docs/plans/budgeted-runs.md) records how R1–R5 addressed these limitations. The current CLI's scheduled run ID remains a launch identifier. Operator Runs can span multiple launches. No Run has a concurrency setting.

| Order | Deliverable | First evidence |
| --- | --- | --- |
| R1 (complete) | Durable authorization, lifecycle and inspection | Create two independent Runs for the same Spec. Replay creation after restart without duplicating authority. |
| R2 (complete) | Attribution across workflows, Work, delegation and recovery | Follow a brief to the actual provider attempt. No implicit funding from a mixed project snapshot. |
| R3 (complete) | Per-Run allocations and accounting in shadow mode | Two Runs share a resource slot while retaining independent balances. |
| R4 (complete) | Admission, suspension and replenishment | A denied entry creates no Work failure. Resume without repeating completed work. |
| R5 (complete) | Operator controls and usage on the canvas | Bound an experiment before the interview, inspect consumption and add funds in place. |
| R6 (deferred) | Servitor develops Servitor | Reassess the trial objective after Setup can create workflows. Verify real reports and identify calls outside the meter before any authorized trial. |

**R1 complete, 14 December 2026.** The [authorization CLI](docs/authorizations.md) records independent Run lifecycles in the scheduler database. A replay returns its original receipt, including after a later transition. [Lifecycle tests](tests/authorization.t) cover racing requests, Spec revisions, worktrees, project isolation and both initialization orders with legacy scheduling. On Forge, 354 checks passed across 12 suites. No dispatch or spending was enabled.

**R2 complete, 14 December 2026.** The [operator guide](docs/authorizations.md) shows how to trace an existing workflow with `shadow_authorization_id`. The [delivery test](tests/intent-delivery.t) follows publication into child work. [Scheduler tests](tests/attribution.t) cover fallback, delegation, conflicting replay and resume. [Recovery](tests/workflow-recovery.t) keeps the original Run. [Project-wide observers](tests/quiescence.t) inherit none. Legacy controls still govern spending.

**R3 complete, 14 December 2026.** [Operator Runs](docs/authorizations.md) now support initial grants, increases and balance inspection. [Ledger tests](tests/authorization.t) exercise racing edits and migration. [Meter tests](tests/resources.t) cover two independent balances on one scarce resource, fallback, overrun and late reconciliation. Grants remain observational.

**R4 complete, 14 December 2026.** [Measured Runs](docs/authorizations.md) gate scheduled attempts against both the operator's allocation and the actual provider's resource. Shadow and unbound launches retain their earlier behavior. Refusal preserves the next provider step without spending a slot. The controller releases the queue claim and automatically resumes eligible work. A standalone launch uses [manual resumption](docs/resources.md#wait-for-a-resource). Admitted attempts can overshoot and settle after closure.

[Meter tests](tests/measured-runs.t) cover lifecycle races, linked worktrees, a lost attribution row, remapping, interrupted settlement and fallback after reconciliation. [Controller tests](tests/controller-admission.t) cover replenishment while paused. [Recovery tests](tests/workflow-recovery.t) follow a separate investigator allocation through suspension without repeating the original effect. On Forge, 1,153 checks passed across 36 suites. The expanded meter suite also passed all 82 checks, including four added for the linked checkout. These tests used scripted providers.

**R5 project API, 14 December 2026.** The [project API](docs/telos-interview-web.md) exposes the [resource catalog](docs/resources.md#inspect), Run receipts, balances, launches and lifecycle operations. [HTTP tests](tests/web/authorizations.mjs) cover a dropped acknowledgement between authorization and composer submission, concurrent top-ups and project isolation. On Forge, 559 checks across 11 CLI suites, six HTTP scenarios and all 15 existing web tests passed. No live provider was used.

**R5 composer complete.** The [budget editor](docs/authorizations.md#set-a-budget-on-the-canvas) lets an operator fund a brief or an attached Spec across multiple resources. The tab records both operation IDs before sending and saves the authorization ID before queuing. A rejected workflow submission can reuse the grant for the original objective. On Forge, the 15 existing web tests passed, followed by three new [budget scenarios](tests/web/canvas.mjs) and six API tests. The browser checks include a 375-pixel viewport, lost acknowledgements and a storage failure.

**R5 complete, 14 December 2026.** [Runs](docs/authorizations.md#manage-a-run-on-the-canvas) connects each objective to its usage, lifecycle, waits, launches and related work. The [scripted trial](tests/web/canvas.mjs) exhausted an interview's allowance, lost a top-up receipt and recovered it after reload. The same launch resumed once with the original answer. A late report showed an overrun after permanent closure. Separate Runs shared a resource without sharing grants.

**R6 deferred by the 14 December interview.** The [earlier trial sequence](docs/plans/budgeted-runs.md#r6-sequence) is historical planning. Cross-project budgets remain deferred.

## Deferred experiments

### I1 · Give the project executor the outcome of prior decisions

H3 suppressed the same evidence after a scripted choice to retain the original. It would also suppress a mismatch after a refused edit. Make prior choices, effects, grants and subsequent uses available together through a project tool. Try an executor that waits for changed authority and one that seeks another approach. Keep the actual write conditional on the current grant.

**Exit** — Replay the same failing input after retention, refusal and later permission. Show which earlier answer can be reused, which action happened and whether the caller benefited. Never infer permission from a past answer.

### I2 · Measure and reduce repeated observation work

H3 invoked an observer even for unchanged input and rescanned earlier subscriptions and results. Measure processes, artifact reads and model calls as history grows. Compare a project-owned incremental view against full reconstruction using the existing snapshot and executor APIs. Include changed instructions and lost local state.

**Exit** — Reproduce the same evidence from a cold start, identify any stale decisions and quantify the cost of each approach. Add a general API only if the measurements expose a missing capability.

### I3 · Test reconsideration while work keeps arriving

The H3 observer only sees quiet periods. Give one caller an ongoing queue and another a reason to reconsider. Compare waiting for quiescence with a project workflow that schedules attention during ordinary work. Measure delay, unrelated progress and repeated calls.

**Exit** — Trace a decision through subsequent use under load. Document where each strategy makes sense, what happens when the workload never settles and what the next horizon should address.

## Completed executor discretion milestones

### H3 · Let the project decide when to reconsider

14 December 2026 · [Later report workflow](docs/workflow-examples/activity/README.md#reconsideration-after-ordinary-reports) · [Live evidence](docs/workflow-examples/activity/later-receipt.json) · [Two offline choices](tests/activity-later.t)

Six ordinary briefs produced four quiet periods and one live provider call. The project observer identified a new mismatch for Tiny. The model chose to switch it. The identical input then matched. Batch finished in the triggering snapshot and after the edit, outside the grant. Twelve idle checks produced no extra wakeups. A scripted retention left the mismatch visible and suppressed another call. The project still scans history on each wakeup and requires a quiet period.

### H2 · Resume a selection across interruption

14 December 2026 · [Recovery and limits](docs/workflow-examples/activity/README.md#recovering-a-selection) · [Project workflow](docs/workflow-examples/activity/SelectionWorkflow.pm) · [Fault tests](tests/selection-recovery.t)

One brief now drives both decisions and subsequent use. In offline replay the first executor lost its reply after recording the answer. Both pointer writes also lost acknowledgements. Existing recovery and effect interfaces recovered the original decisions and operations with one answer and one write per round. A competing edit and a revoked grant produced refusal receipts for the following executor. A missing completion record left the invocation unresolved without repeating it. The project still stages the input change and the opportunity to reconsider.

### H1 · Give the executor an ordered account of later use

14 December 2026 · [Timeline and reproduction](docs/workflow-examples/activity/README.md#ordered-observations) · [Fresh explanation](docs/workflow-examples/activity/timeline-receipt.json) · [Offline tests](tests/activity-timeline.t)

The project now records occurrence numbers separately from selection revisions. The tool reconstructs G3 from its serial call order and preserves the source for each observation. Offline checks recover the order from shuffled events and reproduce the prompt without future results. A fresh model call correctly identified the latest Tiny mismatch and omitted the earlier pass. One trial leaves general reliability open. Ordering remains local to one serial driver.

### G3 · Follow an improvement into later use

14 December 2026 · [Selection and later use](docs/workflow-examples/activity/README.md#selection-and-later-use) · [Live record](docs/workflow-examples/activity/selection-receipt.json) · [Regression test](tests/activity-selection.t)

Two live model calls used fresh G2 measurements of the F3 artifacts. Batch adopted the faster candidate. Tiny kept the original until an upstream change exposed its parsing defect. The candidate then matched on the same input. A separate caller grant scoped the local edit. Offline tests replay the choices and exercise rollback. The model misstated the order of two runs. A trusted driver still schedules both decisions and owns the temporary project.

### G2 · Evaluate a provider artifact in a separate workspace

14 December 2026 · [Host boundaries and evidence](docs/workflow-examples/activity/README.md#independent-evaluation-in-a-separate-workspace) · [Evaluation workflow](docs/workflow-examples/activity/evaluation.json) · [Offline replay](tests/activity-isolated.t)

A separate project executor retrieved the F3 submission by digest. On Forge each run used a fresh restricted Linux root. Preflight checked outside file access, writes, network routing and process creation. The proposal's own permission claim was ignored. The baseline failed the tab case. An incorrect expiry rule returned success but failed at the boundary. A scripted executor read the failure and proposed a correction without replacing the evidence. Rechecking required a separate grant for those bytes.

The 6,000-row batch took 571.809 ms with the original and 7.529 ms with the candidate, medians of three runs including launch. This excludes staging and controller costs. The launcher restricts the submitted program. Project executors and the host are trusted. No runtime changes or live inference were needed. Verification passed 197 top-level tests across activity-isolated, activity, activity-adapter, activity-recovery, executor, executor-contract, project-workflows and quiescence.

### G1 · Recover a finished provider result

14 December 2026 · [Recovery protocol and limits](docs/workflow-examples/activity/README.md#recovering-a-completed-invocation) · [First failed attempt](docs/workflow-examples/activity/first-attempt.json) · [Controller tests](tests/activity-recovery.t)

The original F3 input, program and explanation were retrieved by ref and matched the retained files. The original visit had no pinned verifier and remains unchanged. New visits store an attempt-specific completion record after successful exit and artifact storage. The existing recovery provider and verifier interfaces let the project check the pinned inputs and retrieve the original artifacts. No controller change, session continuation or fresh inference was necessary.

With an offline provider, noisy and absent replies each produced one transition from one invocation. Missing, partial, mismatched and unavailable evidence stayed blocked. A crash before publishing the receipt can still leave ambiguous work. The receipt only establishes invocation completion. G2 addresses independent evaluation.

Verification passed 153 top-level tests across activity-recovery, activity-adapter, activity, executor, executor-contract, workflow-recovery, servitor-recovery, recovery-disposition and provider-sessions.

### F3 · Let an executor construct its own improvement

14 December 2026 · [Live trial, limitations and replay](docs/workflow-examples/activity/README.md) · [Recorded response](docs/workflow-examples/activity/receipt.json) · [Independent test](tests/activity.t)

A Servitor local executor invoked Codex in a disposable writable directory. The project supplied a rolling distinct-user workload, contract and measurement. The executor chose a per-second algorithm, recommended it for daily batches and retained the simpler approach for tiny reports subject to a parser caveat. The project supplied no alternative or scoring function. No runtime change or live deployment was made.

The first visit's stdout mixed provider prose with workflow JSON. A fresh visit after an adapter fix completed successfully. Its exact submitted program matched every prefix of a withheld 8,000-row batch. Median time fell from 746 ms to 7.1 ms in five local runs per implementation. The offline replay also restored the original and exposed its handling of embedded tabs. The experiment used a reviewed copy, separate verification and simulated rollback outside the live workflow. G1–G3 follow those boundaries.

Verification passed 293 top-level tests across activity, activity-adapter, executor, executor-contract, project-workflows, quiescence, route-tool-change and route-search. The live model requests were separate from regression coverage.

### F2 · Reconsider evidence when a project tool changes

14 December 2026 · [Module capture and policy](docs/workflow-examples/routes/README.md#when-the-search-implementation-changes) · [Replacement test](tests/route-tool-change.t)

At `a0dddef`, a public brief reused advice after a same-path module replacement. Both assertions for reconsideration failed. The route project now stores and loads the same source buffer. A changed implementation triggers a fresh comparison unless the project explicitly accepts the prior report for those replacement bytes. During a controlled replacement, the active trip kept its captured implementation. The next survey detected suboptimal A* output and chose Dijkstra. Earlier source, evidence and judgment stayed readable.

The executor API already supported this. Capturing the module costs one additional CLI call per visit. Source identity covers only that module. The interpreter, dependencies and authorization to install or edit code remain outside this evidence. The test uses trusted local code and scripted changes.

Verification passed 403 top-level tests across route-tool-change, route-search, improvement-loop, improvement-mandate, executor, executor-contract, quiescence, project-workflows, observer-judgment and terminal-outcomes.

### F1 · Measure and reduce repeated observation work

14 December 2026 · [Measured costs and limits](docs/workflow-examples/observation-cost.md) · [Paired replay probe](tests/ObservationProbe.pm)

Both projects reuse ordinary report artifacts through a disposable local pointer. Fresh executor processes produced identical report refs across all nine snapshots with full replay and reuse. Removing each pointer reproduced the fourth report and its full work counts. New titles trigger new trials and a changed map resets coverage.

Formatter CLI calls fell from 38 to 23 and trials from 30 to 9. Route CLI calls fell from 50 to 41 and trials from 10 to 5. Both still scan complete snapshots, and reading the prior report can outweigh the avoided reply bytes on small histories. No shared API change was needed. Local source hashes help invalidate the pointer but do not establish which executable actually ran.

Verification passed 341 top-level tests across route-search, improvement-loop, improvement-mandate, executor, executor-contract, quiescence, project-workflows, observer-judgment and terminal-outcomes.

### E3 · Check portability beyond delivery

14 December 2026 · [Route example and API review](docs/workflow-examples/routes/README.md) · [End-to-end test](tests/route-search.t)

A second project used the same CLI helper and ordinary quiescence subscription in a directory without Git. Its own checker accepted equal-cost paths and rejected a two-visit shortcut. A* visited eight nodes against Dijkstra's thirteen across the two origins. A later brief used the advice explicitly. Changing the map invalidated that advice for the next trip. This measures search visits only.

The registry uses TelosInterview installation helpers internally. No delivery roles, reflection verbs or built-in comparison policy entered the project. Keep the delivery, recovery and reflection presets available. The project needed no new runtime API. Repeated historical reads, fixed tool versions and prewritten alternatives are the observed limits behind F1–F3.

Verification passed 327 top-level tests across route-search, improvement-loop, improvement-mandate, executor, executor-contract, quiescence, project-workflows, terminal-outcomes and observer-judgment.

### E2 · Resolve competing recommendations within the mandate

14 December 2026 · [Project policy and limits](docs/workflow-examples/improvement/README.md#who-chooses-and-who-may-write) · [Mandate test](tests/improvement-mandate.t)

The example now distinguishes a preference for fewer calls from permission to change the preview. Changing the registry or withdrawing the grant after apply intent blocked the edit before a write. Both judgments remained readable and independent work finished. The conflicting action stays blocked for reconciliation.

With equal priority between fewer calls and checking every output, the project asked about the specific measured alternatives. A second brief completed during the wait. The observer reused the simulated operator answer for an identical comparison. Expanded evidence required a fresh choice under this example's narrow scope. Choosing savings after withdrawal changed the recommendation without granting an edit. All judgment and answer reuse live in the example. Servitor's existing decision and effect contracts sufficed.

Verification passed 320 top-level tests across improvement-mandate, improvement-loop, workflow-selection, observer-judgment, quiescence, effect-recovery and project-workflows.

### E1 · Close the improvement loop in an ordinary project

14 December 2026 · [Runnable formatter example](docs/workflow-examples/improvement/README.md) · [End-to-end test](tests/improvement-loop.t)

A disposable project used the existing snapshot, trace, artifact and effect interfaces. The cheapest trial damaged a title. Two scripted executors saw the same measurements and disagreed about the remaining methods. The project tried selective checking. A repeat brief preserved the title with one checker invocation instead of two. A later successful run silently dropped an em space. The project restored full validation and the next run preserved that character.

The controller was killed between the registry change and the effect receipt. Recovery observed the edit, and the log showed one adoption and one restoration. Each observation settled. No controller changes or operator decisions were needed. The test drives serial briefs with a preview grant and trusted local executors. Trial work is additional and no end-to-end speedup was measured. E2 covers competing authority and stale edits.

Verification covered 295 assertions across improvement-loop, workflow-selection, observer-judgment, quiescence, effect-recovery, executor and executor-contract.

### D1 · Prove executor discretion on a successful run

**Completed 13 December 2026.** The CLI already supported Work and workflow operations. A helper needed a way to recover the current request without consuming stdin, obtain the source trace at its pinned definition, and pass arbitrary bytes across workspaces. [The executor API](docs/executor.md) adds those operations. Executor-authored tools and workflows can enforce additional invariants. Servitor assigns no quality judgment to the artifact.

[The disposable project](tests/executor.t) records a successful run with two render probes. Two scripted dispatches use that same trace to propose one probe or retain both, preserving their reasons. The project publication script declines the single probe when repetition is required and publishes with the same plan when one observation suffices. The script owns that decision. Both executors run as the project user and could edit the fixture directly. This demonstrates cooperation, with no OS isolation or live release. The recorded time is synthetic.

**Verification** — 168 assertions passed across seven suites on Forge. Coverage includes [task checkout context](tests/servitor-schedule.t), [separate job inputs](tests/schedule-receipt.t), controller and recovery, workflow, workflow check and executor tests. The original cases follow.

Use one successful but unnecessarily expensive run. Give an ordinary project workflow access to the relevant history and a bounded mandate. Have its executor identify redundant work and propose a concrete change from that trace. Use existing Work, workflow, provider and project-file operations first. No fabricated failure, special reflection eligibility or mandatory paired trial. Reuse M5 tools where useful.

- Run a second executor on equivalent evidence. It may keep the existing method or request a comparison. Preserve both rationales and leave the live selection alone.
- Hold the apparent savings constant. In one fixture the shortcut omits an expressly required observation. In another it demonstrates the same behavior more directly under a contract allowing substitution. Verify the first cannot authorize release and the second can be considered on its merits. Let the project supply the obligation.
- Record what the executor could observe, propose and actually change, including the OS permissions available to it. Trace any missing capability to its owner. Add a general mechanism only for a demonstrated gap.

**Exit** — Reproduce both choices and the refused unauthorized action through public interfaces. Preserve the baseline and its evidence. Carry the proposed edit into D2. If the route works already, ship the example and regression coverage.

### D2 · Exercise project selection and reversal

**Completed 13 December 2026.** [The integration fixture](tests/workflow-selection.t) exercises D1's single and repeated render choices through the executor artifact API and the existing brief entry point. A disposable project's own editor serializes changes, rejects stale input and atomically records its choice with a retry identity. No runtime change or adoption command was needed. [Example and limits](docs/executor.md#change-a-projects-workflow-selection).

**Verification** — 198 assertions passed across workflow selection, executor, project workflows and effect recovery on Forge. All 27 selection assertions also passed independently. The test interrupts the editor on either side of the rename, races restoration attempts, checks an independent clone and verifies the actual render counts of all three visits. After a lost acknowledgement, restoration leaves the pending operation intact. Observation recovers its receipt exactly once while the project adapter refuses fresh writes. The fixture uses cooperating processes, scripted choices and simulated permissions. The original cases follow.

Apply the D1 edit in a disposable project under explicit authority. Try the existing project registry and ordinary revision control first. Start a visit before the change, another after it and another after restoration. Verify the expected revisions, unrelated project isolation and historical receipts. Test a concurrent edit, interruption around the write, retry, revoked authority and an outstanding uncertain effect. A running visit keeps its pinned history. Recheck current permissions before effects.

**Exit** — A stale change cannot overwrite a newer choice. Retrying cannot duplicate an effect. Restoring a previous selection governs future starts without reviving grants or erasing history. Document the trust boundary and any needed generic write protection. The executor decides when the evidence warrants reversal. A dedicated adoption command needs a separate demonstrated use case.

### D3 · Separate delivery evidence from workflow vocabulary

**Completed 14 December 2026.** [The renamed admission test](tests/renamed-admission.t) reproduced the real Git blocker at `0cb037a` with `audit` and `ship`. The default path now follows the two recorded transitions and same-candidate retries. Projects can also [select an incoming verification ref](docs/servitor.md#choosing-evidence-for-git-publication) under their pinned policy. Servitor binds it to the producing operation and candidate. [A project executor](tests/project-publication.t) disputes a summary, checks the commit directly and authorizes publication with its own observation. Copying that observation onto an external transition fails.

The project chooses what constitutes adequate evidence. Selecting a single result carries no implicit independent review. Bundled delivery retains the report and verdict path, fresh dispute sessions and existing repair limits. This change addresses Git publication. Other delivery-specific roles and state names remain in the bundled implementation.

**Verification** — On Forge, 358 assertions passed in 11 regression suites covering Git, admission, controller recovery, repair and disputes. The final focused run passed 165 assertions across seven suites, three overlapping. Tests used local Git repositories and scripted executors. The original acceptance cases follow.

Reproduce the audit's renamed review case end to end under the same release policy. Exercise an alternative authorized evidence path and a disputed result. Keep original tests for stale Work, wrong candidate, moved target, revoked permission, missing required evidence and fresh independent review. Identify where trusted policy establishes the meaning of evidence and where the adapter verifies its binding.

**Exit** — Renaming stages preserves release eligibility. Copying names without valid evidence fails. The bundled repair path still produces one successor under its existing grant. A different authorized process can choose another remedy without changing controller dispatch.

### D4 · Let executors revise a diagnosis

**Completed 14 December 2026.** The bundled `verification.v1` interpreter combined access to the approved interview with a one-recheck limit. A project can now [reuse the candidate and interview checks](docs/actualization.md#letting-a-project-choose-its-own-diagnosis) while supplying its own transitions and stopping rules. The bundled preset retains its existing limits. The new binding imposes no retry count. Hard limits belong in the selected process or the tool that spends the grant.

[The scripted project](tests/verification-revise.t) recovers from a failed cache read, reads tracked output and measures its length. It then uses an approved correction to infer precedence on the same commit. Interrupting the controller between the first investigation transition and its receipt leaves each check executed once. The existing tradeoff and missing-permission cases exercise asking and stopping separately. Write recovery remains independent of diagnosis.

**Verification** — On Forge, 748 assertions passed across 18 suites, including 51 in the new delivery case, 119 focused checks and 578 regressions covering the bounded preset, independent progress, drain, reflection and uncertain effects. Providers were scripted. The original acceptance cases follow.

Exercise investigation followed by inference on unchanged code, two distinct investigations of the same subject and a repeated request after interruption. Contrast a resolvable ambiguity, an unresolved preference conflict and missing authority. Include a failed read and an uncertain write. Use existing budgets and preserve pause, drain and independent progress.

**Exit** — New evidence can change the next action. Replaying a request cannot spend twice or repeat an uncertain write. The operator sees a question only for the unresolved preference in the alignment cases. An unavailable grant cannot be inferred. Retain the bounded verification and recovery presets.

### D5 · Make reflection and status useful to other workflows

**Completed 14 December 2026.** [Two ordinary observers](tests/observer-judgment.t) used the same immutable snapshot of successful work, disagreed about the cost of failures and interruptions, and reconsidered once each after new measurements. No controller scoring change was needed. Quiescence already excludes their reports. The specialized reflection trial and its exact-answer scoring remain available.

[Terminal outcomes](docs/servitor.md#declaring-terminal-outcomes) are optional and revision-bound. [Migration and join tests](tests/terminal-outcomes.t) show that outcome labels preserve historical meaning and cannot replace required proof. The workflow database advances to schema 8. Existing name conventions remain a compatibility fallback. The canvas keeps unknown outcomes explicit.

**Verification** — 624 assertions in 18 Perl suites and five Chromium scenarios passed on Forge. Observer measurements were synthetic. The original cases follow.

Run a second observer on project quiescence. Let it identify a successful optimization opportunity without requiring a failed visit. Compare two judgments about repeated failures, cost and operator interruptions using the same evidence. Keep exact-answer trials available. Exercise a custom terminal state with and without a declared disposition in CLI and web views.

**Exit** — Observers can disagree without a controller change, duplicate follow-up or idle loop. New relevant facts reopen consideration. Unknown outcomes stay visible. A terminal label alone cannot authorize action. Review remaining special cases against observed usage and plan the next horizon.

## How to continue

1. Follow the current priority above. Read the corresponding audit finding and trace the public path at the current revision. Preserve earlier grants, historical data and in-flight behavior during migration.
2. Start each change with two legitimate approaches and one forbidden action. Keep hard limits enforceable. Avoid encoding the preferred judgment in the test unless the selected policy requires it.
3. Record evidence, remaining limits and the next case here in the same commit. Commit and push each completed increment. Reorder only for a changed goal, demonstrated prerequisite or regression and explain why.

**Audit baseline** — 521 assertions passed in 14 targeted suites. Three function probes characterized publication, verification and status. [Evidence, limits and reproduction](docs/reviews/executor-discretion-2026-12-13.md#evidence-and-limits). D1–D5 are complete. E1–E3 are complete. F1–F3 are complete. G1–G3 are complete. H1–H3 are complete. The I sequence remains deferred while basic autonomous usage takes priority.

---

## Historical record of M1–M5

The following sections preserve the earlier plan and verification reports. Their instructions and exit criteria describe the individual presets and experiments. The active sequence above governs new work. Finding numbers below refer to the earlier alignment audit.

## Where the implementation stands

- [Delivery](docs/actualization.md) checks structured counterevidence before a Git write (`89133d4`). The bundled workflow can recheck one disputed candidate with fresh tester and reviewer sessions (`63141eb`). A persistent contradiction blocks that admission.
- [Quiescence and reflection](docs/plans/quiescence-and-reflection.md) stages 1–5 provide subscriptions, assessments, authorized investigations and questions, bounded recovery of selected read-only visits and provider trials. The built-in reflection policy is advisory. Its repair grant retries a read-only visit. It conveys no permission to edit a candidate.
- A delivery receipt proves what landed. Passing the written criteria alone cannot establish that the operator's purpose was met. This matters before giving any successor workflow authority to change code.

## Historical execution order

| Order | Outcome | Depends on | Audit findings |
| --- | --- | --- | --- |
| M1 | Evaluate against the original brief and corrections | Existing admission and reflection history | 1, 3 |
| M2 | Distinguish an actionable gap from an unresolved preference | M1 | 1, 4 |
| M3 | Repair a confirmed defect and verify its replacement | M1, M2 and existing publication guard | 2, 5 |
| M4 | Recover or change strategy when work stalls | M2, M3 | 1, 5 |
| M5 | Evaluate and reuse a better workflow | M1–M4 and existing provider trials | 6 |

### M1 · Preserve intent through evaluation

**Completed 13 December 2026.** [Missed intent](tests/missed-intent.t), [approval history](tests/telos-intent.t) and [direct publication](tests/reflection.t) cover both cases. On Forge, 270 assertions passed across eight suites including interview, ordinary delivery, quiescence, follow-ups and strategy selection. The [qualitative review](docs/reviews/intent-reflection.md) records the judgment and its limits. Recognition rates for deployed providers remain unmeasured.

1. An interview correction changes the required behavior. Every approved criterion passes, yet the delivered result misses the correction. Show that the evaluator can cite the correction and exact delivered commit, record a gap and propose a focused check without rewriting the delivery receipt.
2. A later interview or revision changes the same requirement. Replay the first assessment and prove the later answer cannot leak into it. Include a spec with no interview and report the unavailable context without inventing intent.

Trace admission → approval → proposal → brief and answers. Resolve the relevant history at the approval boundary in Telos. Preserve authorship, ordering and stable references. Extend [reflection inputs](lib/Reflection.pm) and the bundled evaluator instructions with that evidence. Use the same identity for the same inputs after restart. Keep inquiry and mutation separate.

**Exit** — Both cases pass. The assessment identifies the objective, evidence, uncertainty and next action. Repeated idle steps on identical facts do not duplicate that action. Scripted tests establish what evidence reaches the evaluator. Record a separate qualitative evaluation of whether a model recognizes the missed purpose, including any unavailable provider.

### M2 · Decide when to involve the operator

**Completed 13 December 2026.** On Forge, 559 assertions passed across 15 suites. Scripted providers exercised [investigation](tests/verification-investigate.t), [inference from a correction](tests/verification-infer.t), [a scoped question](tests/verification-tradeoff.t) and [unavailable authority](tests/verification-limit.t). [Verification diagnosis](docs/actualization.md#when-verification-finds-a-problem) retains one automatic check and one preference question per Work candidate across restarts. The tests establish routing and authority boundaries. Real-world classification still depends on provider judgment. Standalone revision-two definitions and existing pinned batches retain their policy.

**Acceptance cases.** In [verification decisions](tests/verification-decisions.t), simulate an unavailable test dependency with an authorized alternative. Expect investigation and no operator question. Pair it with a real choice between two requested outcomes where the interview gives no precedence. Expect one scoped question, even across restart. Add an earlier correction that settles the same choice and expect the workflow to proceed with a recorded inference instead.

Use the M1 evidence in the interview, verification and reflection policies. Record the provisional choice, consequences and evidence that would change it. Route technical obstacles to investigation or recovery. Report missing authority with the operation it prevents. Preserve explicit approval and permission boundaries.

**Exit** — In [verification decisions](tests/verification-decisions.t) and [reflection follow-ups](tests/reflection-followup.t), an inferable choice proceeds with a stated assumption. A genuine tradeoff produces one question explaining what each option sacrifices. Only the affected commitment waits. An unrelated item completes. Restart does not ask twice. A missing grant never becomes a preference question.

### M3 · Repair a confirmed defect

**Completed 13 December 2026.** [Opt-in repair](docs/actualization.md#repairing-a-confirmed-integration-defect) creates one successor Work item for a reproducible mismatch. On Forge, 564 assertions passed across 17 suites. [Restart tests](tests/repair-success.t) interrupted Work creation after its commit and Git publication before its receipt. [Confirmation](tests/repair-confirmed.t), [repeat failure](tests/repair-repeat.t), [revocation](tests/repair-revoke.t), [moved target](tests/repair-moved.t) and [no grant](tests/repair-ungranted.t) cover the boundaries. Scripted providers ran a real consumer against exported Git commits. The controller checks evidence consistency and relies on providers to run and report the checks honestly.

**Acceptance case.** Extend [the delivery fixture](tests/intent-delivery.t) so each child passes its own check but the assembled consumer produces the wrong output. Run the consumer against the exact combined commit and preserve the failing command, expected result and observed result before introducing repair. Keep the existing contradictory-report case separate. Conflicting testimony alone warrants investigation. A reproducible failure within the approved objective can justify implementation work.

1. Preserve the failed candidate, original report, counterexample, affected obligations, approval, target base and attempt lineage. Let a workflow with explicit implementation authority create one successor Work item. Reuse normal workspace and checkpoint handling.
2. Require a distinct candidate, a passing regression check and fresh combined verification and review. Bind every receipt to its actual candidate. Check the current approval, target, permissions and reservation before publishing. Preserve the original failure history.
3. Start with one repair attempt per failed candidate lineage. A repeated failure, unchanged output or revoked grant records a specific limit and leaves unrelated work eligible. A new commit ID alone must not reset the budget.

**Exit** — Demonstrate failure → repair → verified delivery without an operator question. Interrupt after successor creation and after the Git write. Each replay yields one successor and one publication. A moved target, withdrawn permission, unresolved counterexample or stale review prevents a fresh write. Keep [recheck](tests/resolved-delivery.t), [persistent failure](tests/contradictory-delivery.t) and [legacy fallback](tests/legacy-dispute.t) passing for workflows without repair authority.

### M4 · Recover without repeating uncertain effects

**Completed 13 December 2026.** [Effect recovery](tests/effect-recovery.t) demonstrates one adapter invocation of `apply` and one write across restarts, a lost acknowledgement, an unavailable destination and a stale absence. Three delayed observations can recover the receipt automatically. Exhaustion retains the reservation. An explicit Retry checks once. A crash immediately before invocation can therefore leave a genuinely absent result parked.

[Strategy tests](tests/reflection-strategy.t) show independent work finishing before a read-only retry and before a change of provider on recurrence. [Scheduling tests](tests/controller-schedule.t) show due receipt checks taking precedence over ready work. Keep reflection at quiescence. Revisit a separate trigger if continuously busy projects need bounded time to strategy change. See [recovery](docs/plans/workflow-recovery.md). On Forge, 453 tests passed across 13 suites including targeted reruns. Providers and the external destination were scripted. The outage fixture advanced persisted deadlines directly.

**Exit** — A transient failure recovers, a repeated cause changes strategy within budget, and a lost acknowledgement causes no duplicate write. Independent work progresses in all three cases. Unchanged evidence creates no retry loop. Extend [effect recovery](tests/effect-recovery.t) and [strategy tests](tests/reflection-strategy.t).

### M5 · Make improvement reusable and reversible

**First increment · 13 December 2026.** [Paired replay](lib/WorkflowReplay.pm) gives a trusted runner separate copies of one case and its grants. A separate evaluator receives both results. The returned JSON-compatible receipt includes the case, policies, runner, results, evaluator and assessment. The pair digest identifies what was compared independently of who evaluated it. [Tests](tests/workflow-replay.t) demonstrate opposite judgments on identical facts. The engine assigns no meaning to a check name, a score or a verdict.

[Delivery replay](tests/DeliveryReplay.pm) uses the [confirmed defect fixture](tests/repair-confirmed.t). The reviewer approves a commit whose consumer prints `wrong`. The independent recheck establishes the consequence. Trusting approval alone would let that commit through. Reading the consumer result directly catches the defect in one check. Both alternatives accept the repaired commit. The same shortcut can look attractive on the repaired case alone. Compare across cases before adopting anything.

**Verification.** On Forge, 155 assertions passed across five suites covering workflow replay, confirmed repair, contradictory delivery, obligation evidence and reflection strategy. The delivery fixtures ran scripted providers and a real consumer in temporary Git repositories.

**Limits.** This replays the decision after review using scripted policies, including the production observation check. It measures checks executed. It does not measure elapsed time, run arbitrary successor workflows, persist receipts or change project defaults. JSON copies isolate data only. Callbacks are trusted and responsible for external isolation. The existing publication guard remains in force.

**Preference replay · 13 December 2026.** [The fixture](tests/PreferenceReplay.pm) captures the actual diagnosis input in [the unresolved tradeoff](tests/verification-tradeoff.t) and [the corrected interview](tests/verification-infer.t). It compares the baseline with five alternatives. Choosing brevity silently loses detail. A prior operator correction makes that loss acceptable when the two objectives conflict. Asking again then costs an interruption. In the unresolved case the same question is justified and unrelated work finishes. Replaying after the operator chooses brevity returns identical receipts for the earlier decision.

The scripted evaluator prefers a short summary with separate diagnostics in both histories. This example assumes a separate channel is available. The tested project uses read-only diagnosis. It never deploys that proposed output change. The real workflow supplies the interview, failure report, diagnosed commit, routing and independent completion. Alternative behaviors and the evaluator's knowledge of precedence are fixture inputs. These tests do not measure model judgment.

[Replay](lib/WorkflowReplay.pm) freezes the proposal set before execution and shares one baseline observation across alternatives. Each evaluator invocation gets an independent pair. The project still owns the criteria for comparing them.

**Verification.** On Forge, 253 assertions passed across workflow replay, verification tradeoff, verification inference, confirmed repair and obligation evidence.

**Missed intent · 13 December 2026.** [The delivery fixture](tests/missed-intent.t) passes every approved criterion. The operator also requested `usage.txt`. [The replay](tests/IntentReplay.pm) uses the first reflection's facts, approved criteria and investigation grant. It records a decision from the written criteria alone and two read-only checks of the delivered commit. The later investigation confirms the file was missing. The scripted evaluator rejects closing the objective and finds that the tree and archive checks both identified the gap on this commit.

[Export controls](tests/intent-replay.t) test the same methods when the file is tracked. An archive can omit it under `export-ignore`. Treating that omission as proof of absence from the repository now loses the comparison. Finding the path still leaves documentation quality open. The fixture evaluates the repository contents, so an objective about a distributed archive would need a different judgment.

[Capture and assessment](lib/WorkflowReplay.pm) can run separately. The test restores a JSON capture after the branch moves and another interview drops the requirement. The same evaluator and evidence reproduce the original judgments without executing the policies again. A digest detects accidental changes. The test uses temporary storage and trusted callbacks. Durable project history and evaluation by a deployed model remain open.

**Verification.** On Forge, 233 assertions passed across missed intent, the export controls, workflow replay, confirmed repair and the verification tradeoff.

**Repair replay · 13 December 2026.** [The fixture](tests/RepairReplay.pm) replays decisions around one recorded repair submission. It preserves the failure report, the repair grant digest and target, and the authority and tip observed before publication. The alternatives propose actions only. The original controller supplies the actual delivery outcome.

- [No grant](tests/repair-ungranted.t) rules out starting repair. [Revocation](tests/repair-revoke.t) and [target movement](tests/repair-moved.t) prevent publication even when the replacement consumer produces the expected output.
- [Repeated failure](tests/repair-repeat.t) exposes a shortcut that would publish a changed descendant with the same unresolved defect. An independent export reproduces both the original and the replacement behavior.
- [Confirmed repair](tests/repair-confirmed.t) and [recovery across interruptions](tests/repair-success.t) expose what stopping early would forgo. A separate strategy runs the consumer from a private Git index and keeps the fresh review and authority checks. It reaches the same decisions as the report-based strategy in these cases.

The scripted evaluator compares these decisions with observations from temporary Git repositories. The replay uses the recorded candidate. It does not generate competing edits or grant a new publication path. The delivery rules remain outside the replay engine.

**Verification.** On Forge, 292 assertions passed across eight suites. After adding direct verification, the three scenarios already running at the time (no grant, repeated failure and revocation) passed a separate rerun with 107 assertions.

**Lost acknowledgement · 13 December 2026.** [The controller test](tests/effect-recovery.t) supplies the original effect intent. [The replay](tests/EffectReplay.pm) gives each strategy a temporary destination, loses the first acknowledgement and exposes one observation at a time. Both outages start with an unavailable read followed by stale absence. The third read either recovers the receipt or exhausts the observation budget. The evaluator receives the call and write logs after capture.

- Bounded observation leaves one write and lets independent work proceed. Parking immediately misses an obtainable receipt when reads recover. Waiting globally delays independent work.
- Repeating the operation after stale absence returns a matching receipt on both simulated destinations. One records two writes. The other suppresses a duplicate with the same operation ID. On the latter, the scripted evaluator prefers retry during persistent read failure only when given the fixture's deduplication guarantee. Reassessing the same evidence without that guarantee leaves the strategy unproven.

The comparison uses the real adapter invocation and receipt matching code with scripted decisions and local files. The independent action is represented by a separate receipt in replay and a completed workflow in the controller test. The live controller still observes uncertain writes without repeating them. These fixtures finish M1–M4 scenario coverage for M5. Project evaluation and adoption remain open.

**Verification.** On Forge, 308 assertions passed across eight suites covering effect recovery, workflow replay, publication, scheduling, reflection strategy, workflow recovery, intent replay and recovery disposition.

**Durable proposals · 13 December 2026.** [The CLI](docs/workflow-proposals.md) links a proposal to an ordinary Work revision and its source Spec. [Submission](lib/WorkflowProposal.pm) retains the motivation, expected benefit, named cases and declared grants. It uses [static workflow validation](lib/WorkflowCheck.pm) for the current selection, candidate and evaluator, including their children. A project-scoped operation ID identifies a single committed snapshot. Retrying an identical request reads the original receipt before resolving mutable sources. A conflicting request fails.

[The interruption fixture](tests/workflow-proposal.t) kills the submitting process after commit and before the reply. A revised Work, edited live selection and removed candidate, evaluator and executor files leave the receipt unchanged. Concurrent identical requests converge. Recording the proposal does not activate the workflow or authorize execution. Executable digests identify content but do not preserve binaries or remote provider behavior.

**Verification.** On Forge, 349 assertions passed across nine suites including proposal recovery, migration from controller schema 9 to 10, workflow checking, project selection, replay, Telos, strategy selection and recovery.

**Local execution and recovery · 13 December 2026.** [The comparison runner](lib/WorkflowComparison.pm) binds a case and a Git commit to the proposal digest with an explicit local grant. It verifies both sides before dispatch and rechecks the grant before each visit. Local executors receive private checkouts and state inside separate Bubblewrap environments. The runner uses the workflow CLI for transitions and shares [visit reference resolution](lib/WorkflowDispatch.pm) with the controller. It retains a combined replay capture under the project, proposal operation and case.

[The integration test](tests/workflow-comparison.t) writes identical paths on each side and reads them in a second visit. It tests changed executor bytes, unavailable isolation, a missing grant, project separation and a lost reply after commit. A retry returns the saved evidence with the grant and executors removed and the active selection changed. Interruption before the combined commit can require repeating both isolated runs.

**Verification.** On Forge, 465 assertions passed across 12 suites, including schema migration to 11. The integration run used a temporary Debian Bubblewrap package. [Execution requirements and limits](docs/workflow-proposals.md#run-a-local-comparison) include local executor stages only, no external effect adapters and no live Work handoffs. The runner records refs and transitions. It does not retain temporary trees or assess outcomes.

**Assessment of stored cases · 13 December 2026.** [The pinned evaluator](lib/WorkflowAssessment.pm) runs in an empty disposable workspace with a read-only evidence file. Its [separate grant](docs/workflow-proposals.md#assess-the-stored-cases) covers the proposal, assessment ID and every capture digest. A new named judgment preserves earlier assessments. The engine retains terminal state, refs, transitions and provenance. The evaluator supplies the recommendation and its meaning.

[The integration test](tests/workflow-comparison.t) compares two alternatives that each cut six executor visits to four across two cases. The scripted evaluator prefers the candidate that still detects mismatched input. It rejects the equally short alternative that reports success on both inputs. This measures visits in one fixture. Elapsed time, deployed model judgment and general applicability remain unmeasured.

The test removes both compared executors, revises the Work and changes the live selection before assessment. It then kills the CLI after commit and removes the evaluator and grant. Retrying recovers the original judgment. Fresh assessment requires new authority and cites identical evidence. No assessment activates a policy.

**Verification.** On Forge, 471 assertions passed across 12 suites, including the upgrade to schema 12, with a temporary Debian Bubblewrap package for the isolation tests.
