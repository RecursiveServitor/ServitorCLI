# Basic autonomous Servitor usage

14 December 2026 · [Operator intent](telos.md) · [Implementation tasks](plans/basic-usage.md) · [Roadmap](../ROADMAP.md)

**Milestone specification.** This records the operator interview following R5. It describes the intended experience. For the commands available today see the [README](../README.md). Self-development (R6) is a later application of this capability.

## Outcome

An operator can start in a fresh directory or an existing project, describe what they want, approve the specification and leave Servitor to produce the agreed deliverables. An obstacle an authorized executor can resolve should not bring the operator back to the keyboard.

In the project directory the operator uses three commands.

```sh
servitor init
servitor start
servitor web
```

- `init` copies editable defaults into the project and establishes the configuration to use them. Offer a convenient way to configure a supported provider. An operator can also supply their own executable.
- `start` runs the project controller. The controller can work without a browser.
- `web` serves the operator interface on localhost. The operator can reconnect to the same decisions, work and evidence.

The commands have separate lifetimes. With a foreground controller, launch the web interface from another terminal. Initializing a project must preserve existing work and customizations.

## Four replaceable workflows

These are the defaults for an initialized project. Their names, sequence and decisions belong to project artifacts. The runtime supplies reusable operations for execution, decisions, events, workflow changes and recording results.

| Workflow | Responsibility | Handoff |
| --- | --- | --- |
| Telos | Interpret the brief in context. Interview only when consequential intent remains unresolved. | A durable account of the objective, constraints, deliverables, decisions, assumptions and their basis. |
| Spec | Have an executor turn that account into a concrete, reviewable specification. | The operator approves an exact revision. Rejection can lead to redrafting or a return to Telos with the feedback. |
| Setup | For **every** approved Spec, have an executor inspect the project, available capabilities and existing workflows. | Select and start suitable work for this revision. Install, adapt, combine or create workflows where warranted. Reuse can require no installation. |
| Improvement | Evaluate how the execution strategy performs and change it when warranted. | Record the observation, decision and outcome of the change. Setup may customize or replace this workflow. |

**The default delivery path can proceed unattended after approval.** Workflows can ask questions at any stage, including repeated rounds of prototype feedback. A planned request for feedback is part of the work. Keep it open for the operator and continue independent work. A genuine conflict in intent can re-open an interview. Servitor owns diagnosis and recovery from technical obstacles within its authority. No strategy change silently weakens the approved objective or grants additional permissions.

### Interview and specification

Apply the established Telos interview method across the Telos and Spec workflows. Splitting responsibility must preserve the information needed to understand why the operator made a choice.

1. Establish scope and the operator's domain of concern. Read prior decisions and project evidence. Start a revision from what changed.
2. Before asking, consider a finite round of possible questions. Resolve what follows from intent, investigate discoverable facts and exercise delegated judgment. Keep only material choices the operator needs to make now. A complete brief can proceed without a question.
3. Explain the consequences of real alternatives. Reconcile answers and corrections before asking more. Keep reversible assumptions visible. Persist the evolving understanding and any pending questions so a restart can continue the conversation.
4. Distinguish commitments, derived requirements, delegated choices, hypotheses, observations and unresolved decisions. Carry them into drafting with the original brief, relevant history and any superseded decisions identified.
5. Establish deliverables and how fulfillment can be judged for this undertaking. The Spec makes them concrete. A branch, executable, deployment or finished manuscript is a possible deliverable. No particular form is universal.

A correction to a draft need not restart the interview. A change to the objective must reach affected plans and evidence. Approval binds the version the operator actually reviewed.

### Setup, execution and Improvement

A project can contain software, infrastructure and writing work at the same time. Implementation workflows shipped with Servitor are optional choices. Setup can use an existing workflow unchanged for one Spec and design a new one for the next. It can also perform initial configuration that would be inappropriate to repeat during recovery.

Execution owns ordinary diagnosis, repair, verification and delivery. Improvement owns reconsideration of an inadequate strategy, including when completion stalls. Both can introduce work within their authority. Setup and Improvement can use the same installation operations while retaining distinct purposes. Revising a selection preserves the basis and evidence of earlier work.

The operator should be able to follow the approved Spec to actual deliverables, see the evidence against each commitment, and identify what remains incomplete or uncertain. A quiet controller, a terminal workflow or passing checks alone cannot establish fulfillment.

## Execution and resources

| Concept | Responsibility |
| --- | --- |
| Provider | Access an inference service through an executable. Expose actual usage and available quota information, including exhaustion and a reset time when known. |
| Executor | Describe a configured execution capability. Each ordered alternative identifies a provider and its model, effort and other applicable settings. Workflows request the capability. |
| Resource | Represent shared availability and capacity. Executor profiles using the same subscription share its quota. Model aliases do not create extra capacity. |
| Run | Track one objective and its authority across the interview, Setup, execution, recovery and attributable improvement. Inherit project defaults with per-Run overrides. |

Use the first eligible alternative in configured order. If a provider exhausts its quota, try the next eligible alternative. Selection policy must be replaceable independently of quota observation and scheduling. A fallback still obeys the Run, resource and project permissions.

When quota is exhausted across all configured alternatives for an executor, suspend affected work, expose an event and show it in the web interface. Let unrelated work continue. Reassess availability and resume eligible work without repeating completed effects. The event is a general integration point. Email and SMS consumers can come later.

By default, subscription routes may use whatever quota is available. The project can narrow this and the operator can override defaults per Run. Subscription availability, Run budget exhaustion, temporary capacity pressure and an unavailable provider are different facts with different remedies. A provider with no quota signal has unknown availability.

## Delegated implementation choices

These are starting choices for the [plan](plans/basic-usage.md), open to revision as evidence arrives.

- Keep `servitor run` working and preserve the behavior of existing projects until they opt into the new defaults. Adding a provider preset must never require a particular provider for the runtime.
- Snapshot effective authorization so a later project edit cannot silently expand a running objective. Keep spend on metered routes subject to explicit project or Run authority. A subscription fallback to a paid route needs its own authority. Measured calls can overshoot because they report after admission.
- Start with a durable quota exhaustion event per affected executor and exhaustion period. A known reset time guides a recheck. Unknown reset times require a bounded retry policy.
- Use existing quiescence and recovery mechanisms as candidates for Improvement triggers. A project-wide observation has no implicit claim on an arbitrary Run's budget.

The operator settled the purpose and boundaries. Provider preset choice, configuration syntax, event names, trigger details and the representation of workflow handoffs remain engineering decisions. Future selection heuristics, remote notifications, cross-project budgets and a live self-development trial are outside this milestone.

## Acceptance case

Use a small duplicate-file CLI as the first proof. This example tests the default experience without imposing software-specific behavior on other projects.

> Build a command-line tool that recursively finds duplicate files in a directory, groups them by identical content, and reports how much disk space could be recovered. It must never modify files.

For this fixture, agree on a runnable command, usage instructions and checks against a known directory tree. Define the accounting convention in the fixture Spec. Verify the groups and recoverable bytes independently and compare the input tree before and after the scan.

Start from the three commands. Exercise clarification only where needed, review the Spec, approve it and stop supplying routine decisions. Introduce a solvable obstacle. Require evidence that Servitor found a way forward, delivered the agreed result and preserved the original constraints. Repeat with a second approved Spec in the existing project. Check that Setup reevaluates the strategy without duplicating work or losing the first result.

Scripted runs can prove orchestration and replay. A claim about independent executor judgment requires observing an executor face a problem whose solution the fixture did not prescribe. Record the distinction. This plan authorizes no provider spending.
