# ServitorCLI roadmap

21 December 2026 · [Operator intent](docs/telos.md) · [Default workflows](docs/telos-workflow.md) · [Operator guide](docs/servitor.md)

## Workspace and Project setup

- [x] [Initialize a Workspace and interview with Telos](docs/servitor.md#talk-to-telos-before-creating-a-project) before choosing a Project. A [live Sol interview](docs/reviews/live-workspace-telos-2026-12-20.md) resumed in another checkout and saved a brief under the original Run. [Scripted tests](tests/workspace-telos.t) cover isolation, revision, replay and retry.
- [x] [Create a Project from a saved brief](docs/servitor.md#create-a-project-from-a-saved-brief). The [payout trial](docs/reviews/workspace-project-2026-12-20.md) retained the saved Markdown in a fresh Project Run. [Recovery tests](tests/project-create.t) cover interrupted creation, concurrent replay and the first approved publication to `<Project>.Specification.git`.
- [x] [Open a portable Project in another Workspace](docs/servitor.md#open-an-existing-project-in-a-workspace). [Two independent Workspaces](docs/reviews/project-open-2026-12-21.md) resolved the same specification with different providers, paths and branches. [Tests](tests/project-open.t) cover replay, concurrent updates, authority separation and conflicting revisions.
- [x] [Discuss an opened Project in Workspace Telos](docs/servitor.md#discuss-the-opened-revision-with-telos). The [live Sol trial](docs/reviews/live-workspace-discussion-2026-12-21.md) retained the original amount after the branch and profile changed. [Tests](tests/workspace-discussion.t) cover offline replies, retry, replay and separate spending authority.
- [x] [Submit a saved change to the publishing Project](docs/servitor.md#submit-a-saved-change-to-the-publishing-project). The [trial](docs/reviews/project-submit-2026-12-21.md) compared a saved Sol discussion with a newer publication. [Tests](tests/project-submit.t) cover explicit revision choice, independent Project grants, concurrent submissions, approval and interrupted Run recovery.
- [x] [Hand a saved Workspace change to live Project Telos](docs/reviews/live-harbour-2026-12-21.md). Sol added the requested amount label while preserving a newer reference-masking rule. Git and the local publication matched the approved review byte for byte. All three attempts reported usage under the two independent Runs.
- [x] [Revisit a saved brief](docs/servitor.md#revisit-a-saved-brief) against a newer revision. In the [live Harbour revisit](docs/reviews/live-harbour-revisit-2026-12-21.md), Sol asked the operator to resolve conflicting receipt labels. Saving the revised brief preserved the original conversation and left Project submission explicit.
- [x] [Compare a saved discussion](docs/servitor.md#compare-a-saved-discussion-with-the-specification) with the publisher or the last opened Workspace revision. The [Harbour and Øresund trials](docs/reviews/specification-comparison-2026-12-21.md) separated narrative, authority and contract edits. The comparisons left the ledgers unchanged and used no model calls.
- [x] [Compare published revisions by number](docs/servitor.md#compare-published-revisions) without a Workspace or saved discussion. The [Harbour and Øresund checks](docs/reviews/published-revisions-2026-12-21.md) reproduced the saved discussion patches and structured changes. All ten chronological Harbour pairs matched the corresponding Git snapshots.
- [x] [Test a clean installation through delivery and amendment](docs/reviews/lastcall-2026-12-21.md). LastCall exposed missing write and browser capabilities, two stalled Setup visits and an incomplete original delivery despite a successful later verification.
- [x] [Check delivery capabilities](docs/servitor.md#check-delivery-capabilities) before the first implementation. The [LastCall replay](docs/reviews/execution-capabilities-2026-12-21.md) blocked a read-only route, resumed under the same approval, ran the granted browser check on the retained commit and kept both verification visits read-only.
- [x] [Configure Setup recovery at initialization](docs/servitor.md#recover-a-stalled-read-only-stage). The [two-brief trial](docs/reviews/setup-recovery-2026-12-21.md) advanced a second interview during a stall, retried the first under its original approval and preserved both missing usage reports.
- [x] [Open or export a verified deliverable](docs/servitor.md#open-or-export-a-verified-deliverable). The [LastCall replay](docs/reviews/deliverable-access-2026-12-21.md) retrieved both revisions from an empty default branch, checked their Workspace mappings and left shared refs unchanged.
- [x] [Resolve a selection blocked before verification](docs/servitor.md#resolve-a-selection-blocked-before-verification). The [LastCall replay](docs/reviews/delivery-resolution-2026-12-21.md) checked two separate decisions against one accepted investigation. [Tests](tests/delivery-resolution.t) cover replay, conflicting decisions, missing evidence and withdrawn Work.
- [x] [Resume a recorded Workspace turn](docs/servitor.md#resume-a-recorded-turn-before-its-decision-opens). The [Market replay](docs/reviews/workspace-resume-2026-12-21.md) recovered the original draft offline after a newer publication. [Git root tests](tests/project-root.t) distinguish broken markers from enclosing checkouts. Starter roles separate delivery status from lasting requirements.

## One specification per Project

Telos maintains the [living Project specification](docs/project-specification.md). The operator's domain of interest determines which commitments require operator approval and which technical decisions Telos can make.

- [x] The [current starter](docs/telos-workflow.md#one-specification-per-project) reserves one draft and pins the same specification on later briefs. [Regression tests](tests/project-specification.t) cover replay, concurrent publication and adoption of existing Specs.
- [x] [Decision authority](docs/telos-workflow.md#decision-authority) distinguishes requirements, preferences, observations and delegation. [Scripted tests](tests/telos-authority.t) exercise correction of a conflicting storage choice under the same approval.
- [x] [Configurable decomposition](docs/telos-workflow.md#configurable-decomposition) supports versioned Systems and Features with explicit dependencies. [Two workflow configurations](tests/telos-contracts.t) produce different splits for the same brief.
- [x] [Covered requests](docs/telos-workflow.md#work-against-an-approved-commitment) open Work under the original approval. [Scripted feedback](tests/telos-work.t) exercises a correction and a new capability, including contract dependencies and verification.
- [x] [Explore](docs/telos-workflow.md#explore-a-provisional-draft) pins the draft and assumptions before approval. [Scripted tests](tests/telos-exploration.t) cover feedback, direct research, recovery and subsequent publication.
- [x] [Reconciliation](docs/telos-workflow.md#reconcile-a-changed-specification) follows dependencies to affected Work. [Tests](tests/project-reconciliation.t) cover retained results and late evidence.
- [x] [Contract coverage](docs/telos-workflow.md#link-findings-to-contracts) links initial verification and manual Work to exact revisions. [Delegated acceptance](docs/cli-reference.md#accept-verified-work) can cite the final checks for a request.
- [x] In the [live StallClose trial](docs/reviews/live-stallclose-2026-12-17.md), Telos identified a shared settlement System. Changing its rounding rule updated both dependent Features. Setup preserved a separate card byte for byte.
- [x] In [LabelPair](docs/reviews/live-labelpair-2026-12-17.md), Setup retained one unaffected finding as a planning baseline and verified the new file. [Exact prose reuse](docs/telos-workflow.md#reuse-the-project-narrative) prevents an extra separator from changing the review.
- [x] [Technical revisions](docs/telos-workflow.md#revise-a-delegated-technical-choice) can reuse an approval for one explicitly delegated choice in one System. [Scripted tests](tests/telos-technical.t) cover publication, delivery, replay and conflicting changes.
- [x] In [three live editions](docs/reviews/live-delegated-editions-2026-12-17.md), Sol reused the approval for a delegated date format and sought review for changed label text. Each edition passed its own delivery checks.
- [x] In [StageCards](docs/reviews/live-stagecards-2026-12-17.md), live Telos opened corrective Work for a missing cue under the existing approval. Adding wait times went to Spec review. [Work traces](docs/cli-reference.md#explain-blocked-work) show the quoted commitment and exact acceptance evidence.
- [x] A [scripted mixed brief](docs/reviews/mixed-brief-2026-12-18.md) let a repair proceed while a new capability awaited review. The Project workflow could also keep both requests together or delegate decomposition to a separate visit.
- [x] In [RowProof](docs/reviews/live-rowproof-2026-12-18.md), live Telos opened Work only when the operator also wanted the CSV corrected. Declining the PDF left the repair running under revision 1.
- [x] In a [scripted interview](docs/reviews/work-during-interview-2026-12-18.md), an independent repair reached verification while the format question stayed open. A corrected premise, a new answer and ending the interview all preserved the original Work.
- [x] In [PrintChoice](docs/reviews/live-printchoice-2026-12-18.md), live Telos waited for a format choice when it determined the repair. An independent repair survived a controller restart and the end of the interview.
- [x] [Brief focus](docs/telos-workflow.md#focus-a-brief) lets the operator select a Feature or System on the canvas or CLI. The workflow decides which commitments apply. History retains the original dependencies.
- [x] In [TillPair](docs/reviews/live-tillpair-2026-12-18.md), two live briefs focused on the cashier slip. Telos scoped a missing name to the slip and followed a new fee rule to both affected readers. A silent verification required an explicit stop and retry.
- [x] A [Project verification budget](docs/servitor.md#set-a-verification-budget) survived Setup installation and revision. In the [scripted trial](docs/reviews/project-verification-2026-12-18.md) a fresh verifier checked the same Work and candidate automatically. The untimed control completed in one visit.
- [x] In [GateSlip](docs/reviews/live-gateslip-2026-12-18.md), the Project ceiling interrupted a controlled live Sol check. Setup's selected workflow repeated the check in a fresh session under the original approval. Both attempts settled and the download matched all 33 expected bytes.
- [x] [Deadlines for read-only stages](docs/servitor.md#recover-a-stalled-read-only-stage) cover Setup and other profiled visits. In the [live Sol trial](docs/reviews/live-setup-deadline-2026-12-20.md), a stalled designer automatically restarted in a fresh session with the same Work and Run.
- [x] In the [scripted exhaustion trial](tests/telos-work.t), three timed-out checks settled with the original approval and candidate intact. Improvement selected a different workflow to verify that candidate under the corrective Run.
- [x] [Improvement can recover an open correction while unrelated Work is active](docs/plans/project-specification.md#recovery-during-corrective-work). Its own delivery group must settle. Superseding the request retires pending recovery and fences queued provider launches.

See the [implementation plan](docs/plans/project-specification.md) for the first acceptance case, decomposition into Systems and Features, and how changes affect Work.

## Portable specifications and multi-repository Projects

- [ ] Compare two portable specification snapshots from Git without the publisher’s local state. Match the publisher’s changes for the same endpoints, reject conflicting identities and keep approval unverified.

- [x] [Export and read a published revision](docs/cli-reference.md#export-and-read-one-specification-revision) in a dedicated `<Project>.Specification` repository or an embedded `specification/` directory.
- [x] [Resolve one Project identity](docs/cli-reference.md#find-or-link-a-specification) across dedicated, embedded and linked checkouts. [Tests](tests/specification-root.t) cover moves, conflicting roots and read-only clones.
- [x] [Check decision authority](docs/cli-reference.md#inspect-an-edited-specification) across external edits, merges and delegated technical amendments. Rebuild the content index from Git alone.
- [x] [Publish to a local Git branch](docs/cli-reference.md#publish-specifications-to-git) and [recover interrupted updates](tests/specification-publication.t) across Git and SQLite.
- [x] [Migrate existing specification history](docs/cli-reference.md#migrate-existing-specification-history) with verified Telos references, resumable activation and rollback.
- [x] [Verify Work across independently versioned repositories](docs/plans/project-specification.md#portable-specifications). The [live Sol trial](docs/reviews/live-payout-2026-12-20.md) detected a one-cent regression. A [second investigation](docs/reviews/live-payout-2026-12-20.md#replay-with-structured-findings) retained independent findings from a failed delivery.
- [x] [Recheck only affected repository obligations](docs/telos-workflow.md#recheck-only-affected-obligations) on repair or repeat. The [live Sol repair](docs/reviews/live-payout-selective-2026-12-20.md) retained the service pass in accepted evidence and refreshed all three client-dependent checks.
- [x] [Repair an authorized implementation file](docs/telos-workflow.md#repair-a-failed-repository-check) and independently reverify it in the same Work. The [live Sol trial](docs/reviews/live-payout-repair-2026-12-20.md) corrected a client without changing the service.
- [x] Reconcile [an accepted correction with a stale baseline](docs/reviews/live-payout-repair-2026-12-20.md#project-status-after-acceptance). Preserve both receipts and require coverage of the original obligations before giving the Project credit.
- [x] [Coordinate local repairs across repositories](docs/telos-workflow.md#coordinate-repairs-across-repositories). In the [live payout trial](docs/reviews/live-payout-coordinated-2026-12-20.md), Sol proposed both changes in one Work. A fresh verifier checked the exact pair and all three obligations.

## What works today

| Capability | Evidence |
| --- | --- |
| [Basic autonomous usage, U01–U18](docs/plans/basic-usage.md) | [Two scripted deliveries](docs/reviews/basic-usage-2026-12-15.md) exercised Setup, repair and Improvement. [Sol independently diagnosed a defect](docs/reviews/basic-usage-2026-12-15.md#independent-recovery-with-sol). |
| [Prototype feedback](docs/telos-workflow.md#ask-for-prototype-feedback) | The [live departure board trial](docs/reviews/live-prototype-feedback-2026-12-15.md) preserved an open review across a restart, rejected a stale selection and delivered the chosen revision byte for byte. |
| Amending a delivered Spec | [Setup adapted the installed workflow](docs/reviews/live-spec-amendment-2026-12-15.md) for a narrower screen and a replacement timetable. Both revisions retained separate artifacts, evidence and Run balances. |
| Live delivery with Sol | The [RangeFold repeat](docs/reviews/live-rangefold-2026-12-15.md#repeat-with-the-revised-starter) passed all six obligations after Spec approval. A clean archive passed 27 shipped tests and 127 independent cases. |
| Budgeted self-development | [Servitor developed a CLI filter](docs/reviews/live-r6-development-2026-12-16.md) within one measured Run. All six obligations passed with 4,199 of 30,000 output tokens left. |
| [Delivery history by Spec ID](docs/servitor.md#inspect-delivery-against-an-approved-spec) | Integrated the R6 candidate with conflicting-ID checks. The [history comparison](docs/plans/r6/check-history.mjs), two-revision acceptance test and 344 focused checks passed. |
| [Direct verification](docs/servitor.md#send-a-passing-check-directly-to-verification) | [Scripted delivery](docs/reviews/direct-verification-2026-12-16.md) saved one provider visit and preserved both read-only checks. The verifier caught a bad commit even after the command passed. |
| [Live suspension with Sol](docs/reviews/live-executor-wait-2026-12-16.md) | The second task started after 1.55 seconds with a handoff and 27.24 seconds inline. Both verified the same commit. The returning Sol session was charged only for incremental usage. |
| [Named checks for Setup](docs/servitor.md#grant-setup-a-check-on-a-retained-commit) | [Scripted delivery checks](tests/retained-check.t) ran on a private copy of the exact submitted commit. Losing the final reference invalidated the result. Setup could choose a granted check and could not change its command. |
| [Workflow jobs](docs/servitor.md#return-after-a-project-check) | [Scripted checks](tests/workflow-command.t) returned a failed test to the same Run, cancelled queued and running commands, and rejected stale evidence. |
| [Blocked work](docs/cli-reference.md#explain-blocked-work) | [Read-only traces](tests/work-trace.t) distinguish an upstream wait, a failed queue prerequisite and a requested operator decision. [Controller tests](tests/servitor-schedule.t) identify the exact retry after a preparation failure. |
| [Launch discovery](docs/cli-reference.md#find-scheduled-launches) | [Fresh callers](tests/run-list.t) found outstanding launches by project and parent, recovered separate command and provider exits and identified a lost runner. Removing the linked checkout preserved discovery. |
| [Queue settlement](docs/cli-reference.md#recover-a-lost-queue-settlement-reply) | [Recovery tests](docs/reviews/queue-settlement-2026-12-16.md) recovered completion, failure and release from fresh processes. Replaying a release preserved a later claim. |
| [Job receipts](docs/cli-reference.md#scheduled-dispatch-receipts) | [Lost-reply tests](tests/job-receipt.t) replay the submission, prevent duplicate execution and recover command exit 7 after a successful continuation. |
| Scheduled launch recovery | [Fault tests](tests/scheduled-durability.t) recover a missing queue entry after a controller cut, drain and resume with the same launch key, and consume a result committed while the runner is exiting. |
| [Releasing a provider slot](docs/reviews/executor-wait-comparison-2026-12-16.md) | In three scripted trials, another task started in a median 1.3 seconds during a nine-second check. The handoff cost an extra provider call. |
| [Waiting between visits](tests/workflow-job-wait.t) | A project-owned check ran once across fresh controller processes. A paused Run held the return visit. The scripted provider received the failed test result with and without a saved session handle. |
| Live Run metering | The [one-call Sol probe](docs/reviews/live-r6-metering-2026-12-16.md) matched all five counters and closed with 993 of 1,000 output tokens unused. |
| [Run budgets and controls, R1–R5](docs/plans/budgeted-runs.md) | [Measured Runs](tests/measured-runs.t) enforce grants across launches. [Session replay](tests/codex-usage.t) checks incremental usage on resume. |
| Verification without writable scratch space | [Software delivery](workflows/software-delivery.json) carries the test run with the candidate. The [scripted trial](tests/acceptance/duplicates-provider.cjs) tests and repairs a failed submission, then checks the exact source in memory. |
| [Interrupted verification](docs/servitor.md#workflow-retry-and-recovery) | In a [controlled live Sol trial](docs/reviews/live-verification-deadline-2026-12-15.md), Servitor discarded a passing result at the deadline, recorded usage and verified the same commit in a fresh session. The [scripted test](tests/spec-delivery.t) covers missing usage. |
| Private checkout cleanup | The [two-revision test](tests/acceptance/duplicates.mjs) removed temporary worktrees, preserved the original checkout and kept every reviewed commit reachable. |

## Deferred work

| Work | What to investigate |
| --- | --- |
| [Predictable CLI errors](docs/plans/agent-ergonomics.md#p2--predictable-machine-invocation) | Exercise help, empty queries, malformed input, missing records, conflicts, stale state and busy storage with stdin closed. Preserve JSON output and check the controller, web API and executor helpers. |
| Cross-project budgets | R6 uses a single project. Sharing a resource across projects will require separate admission and accounting checks. |
| I1 · Prior decisions | After a retained choice, a refused edit or a grant change, which evidence can the executor reuse? Replay the same input and check each write against current authority. |
| I2 · Observation cost | Can an incremental view reproduce a full history after a cold start or changed instructions? Measure processes, artifact reads and model calls before adding a shared API. |
| I3 · Continuous workloads | When work never settles, how does scheduled reconsideration compare with waiting for quiescence? Measure delay, repeated calls and progress on unrelated work. |

I1–I3 build on the [H3 observation experiment](docs/workflow-examples/activity/README.md#reconsideration-after-ordinary-reports). Dedicated [workflow proposal and comparison work](docs/workflow-proposals.md) remains paused at M5.

## Maintaining this roadmap

Keep the next acceptance case here. For changes to executor discretion, test two legitimate approaches and one forbidden action. Preserve grants, evidence and work in flight. Commit and push each completed increment with its findings, limitations and next step. Put detailed results in [reviews](docs/reviews/) and implementation steps in [plans](docs/plans/).

The [earlier roadmap](https://github.com/RecursiveServitor/ServitorCLI/blob/c60ed5ec38e7deb745d5f044dbbbdfc55cfc9eae/ROADMAP.md) preserves the M1–M5 history, completed D–H experiments and per-milestone verification records. The [executor discretion audit](docs/reviews/executor-discretion-2026-12-13.md) explains the architectural decisions behind them.
