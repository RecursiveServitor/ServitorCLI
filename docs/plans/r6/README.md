# R6 · Compare deliveries across Spec revisions

16 December 2026 · [Roadmap](../../../ROADMAP.md) · [Run contract](../budgeted-runs.md#r6-sequence) · [Operator guide](../../authorizations.md)

**Offline preparation complete.** The [DepartureCard amendment](../../reviews/live-spec-amendment-2026-12-15.md) required two revision-qualified queries to compare deliveries. Setup already creates and adapts workflows. Use this small CLI improvement to test whether Servitor can develop its own code, starting with operator intent and ending with an independently checked commit.

## Brief for the development Run

I want to compare every approved delivery for one Spec in a project containing unrelated work. Add `servitor project deliveries --spec-id UUID`. Keep the same JSON lines and order as the unfiltered report, including incomplete deliveries, gaps, verification history, previous workflows and Run bindings. Return no rows for an unknown valid ID. Exclude publications without approval. Preserve both the existing exact `--spec REF` query and the unfiltered command. Reject malformed IDs and combined filters with a nonzero exit, a diagnostic on stderr and no report on stdout. Include CLI help, operator documentation and automated tests.

Deliver a reachable local Git commit with evidence from its exact tree. Use the private trial repository. Keep the controller, configuration, accounting, main branch and independent checks unchanged. Do not push, merge, call other models, delegate outside the workflow or run tests requiring live services.

## Independent acceptance

1. Run [check-history.mjs](check-history.mjs) with the pinned controller CLI and a CLI extracted from the candidate. It uses public commands in a disposable project to interleave two identically titled Specs, approve a second revision and publish an unapproved third revision. It compares complete rows against the pinned controller. Both original queries passed on the baseline. The new query failed with `Unknown option: spec-id`, exit 255.
2. Run the [two-delivery scenario](../../../tests/acceptance/duplicates.mjs) with the external candidate path below. The controller creates verified deliveries in a disposable project. The candidate must return both complete reports, including the previous workflow, evidence and distinct Runs. The controller then reads both back unchanged.
3. Inspect the diff, CLI help and examples. Run the candidate's tests and the pinned [delivery regressions](../../../tests/spec-delivery.t) on the candidate. Check the original checkout and branch, verify the candidate remains reachable, and reconcile every invocation. Record operator participation separately from technical intervention. An intentional interview or feedback request is legitimate workflow activity.

```sh
node docs/plans/r6/check-history.mjs "$controller/bin/servitor" "$candidate/bin/servitor"
U18_HISTORY_CLI="$candidate/bin/servitor" node --test tests/acceptance/duplicates.mjs
```

Run both commands from the preparation commit with absolute paths. The original controller and the preparation commit have the same runtime code.

## Isolation and route audit

Both trees start at [4a5cd0e](https://github.com/RecursiveServitor/ServitorCLI/commit/4a5cd0e6dea84777ccf7bd085ad833dc85077063). Forge has a private `ServitorCLI-R6` directory beside the main checkout. It contains a controller extracted with `git archive`, a separate `development` clone made with `--no-local` and its remote removed, and an isolated `state` directory. This separates normal operations. The Forge adapter has full filesystem access for writable work, so the directories provide no security boundary.

From `development`, set `XDG_STATE_HOME` to the absolute path of the trial's `state` directory and put the pinned controller's `bin` first on PATH. Use the candidate CLI only with isolated test state. The development project was initialized with `servitor init --provider codex-sol-medium-forge`. Its local Git exclude covers `/.servitor/`. Project defaults contain empty grants. The sole provider maps to `subscription` and declares `output_tokens` in `resources.json`. Check the controller against a fresh archive, the adapter path, local overrides, grant defaults and the checkout before each phase.

| Route | What the audit established |
| --- | --- |
| Telos, Spec, Setup | `workflow check` resolved interpret, draft and design to the default profile. Clarification and approval wait for decisions. [Spec publication](../../../effect-providers/telos-publish-spec) uses local commands. Selection and installation are local. |
| Implementation, tests and review | The [software example](../../../workflows/software-delivery.json) uses default for implementation, repairs and both read-only checks. Setup may design a different workflow. Check its installed revision and actual routes. Installation grants permit only the default profile for implementation, supplement and Improvement. |
| Recovery and Improvement | The registry explicitly binds [recovery](../../../lib/ProjectWorkflows.pm) to default. The [controller](../../../servitor) passes the Run binding to both normal and investigation launches. Improvement's assess, investigate and decide stages resolve to default. A fresh check or resumed repair still needs admission. |
| Provider and fallback | Default has one [Forge Sol adapter](../../../providers/codex-sol-medium-forge), GPT-6.2 Sol at medium effort through [codex-session](../../../lib/codex-session). No alternative is configured. The [scheduler](../../../schedule) suppresses environment fallback for profile and recovery launches. Clear legacy fallback settings for the direct probe. |
| Accounting | The [provider loop](../../../lib/provider-loop) checks each entry, including transient retries, through [Run admission](../../../lib/RunAccounting.pm). It settles the usage file after invocation. [Codex usage](../../../lib/CodexUsage.pm) calculates increments on resume. A missing baseline can leave consumption unknown. |
| Outside the ledger | Unbound or shadow scheduling, an executable calling a model directly, and calls inside tools, tests, local stages or effect adapters can spend outside the measured Run. A grant cannot enforce isolation inside arbitrary programs. Use offline tests, inspect commands and report any such activity separately. |

## Proposed authorizations

Each phase needs its own explicit authorization. Use measured mode with a Run-specific override on `subscription` and no other grants. Do not change project defaults.

| Phase | Proposed output tokens | Rationale |
| --- | ---: | --- |
| Metering probe | 1,000 | One fresh, read-only Sol invocation with a short fixed reply and no tools. Check the raw report before authorizing development. |
| Development | 30,000 | The [RangeFold repeat](../../reviews/live-rangefold-2026-12-15.md) used 11,994 and the amendment used 15,807. Allow room for code inspection and repair. The [link checker](../../reviews/live-markdown-link-checker-2026-12-15.md) used about 67,767 known output tokens after adjusting for session reuse. Completion within 30,000 is uncertain. |

**An admitted call can overshoot.** These allowances control new attempts. Input, elapsed time, cost and subscription quota are separate. Pending calls reserve no tokens. Use one objective at a time. Stop new dispatch on unknown usage, an unexpected route, unmetered activity, changed controls or exhausted budget. Drain in-flight work, reconcile it and preserve the evidence even if delivery is incomplete. Never increase a grant automatically.

For the probe, create a measured Run with `run_overrides.subscription` set to `{"access":"subscription","limits":{"output_tokens":1000}}`. Install [capture-codex](capture-codex) as `codex` first on PATH for this launch only. Set `R6_CODEX` to the absolute real CLI path and `R6_RECEIPT` to a new private file path outside the repository. The recorder claims that path exclusively before calling Codex and forwards the event stream. A duplicate cannot re-enter Codex. Set `SERVITOR_READ_ONLY=1`, bind the scheduled launch with `--authorization-id`, use `--countdown 0` and request only a fixed acknowledgement. Close the probe Run after settlement. Require one successful fresh attempt, one matching completion, identical counter values in the receipt, usage entry and balance, no missing or pending amounts, and no unrelated launch. Stop on any discrepancy.

For development, use a fresh brief with the same override shape and the separately approved amount. Confirm the binding before dispatch. Follow the actual workflow through publication, selection, implementation and verification. Report the final commit or gap, interventions, attempts, grants, charges, overrun and remainder.

## Offline evidence

[The budget test](../../../tests/codex-budget.t) replaces `at` and `codex` in an isolated project. It replays the [eight recorded metric sets](../../reviews/live-spec-amendment-2026-12-15.json) as synthetic fresh completion events through the bundled adapter and scheduler. All five counters matched. A 30,000-token Run had 14,193 left after 15,807 reported output tokens. A synthetic 14,194-token call left one token of overrun and blocked the next entry. A missing report blocked a different Run. Empty defaults refused entry. A separate 100-token probe left 900 and a duplicate failed before reaching the fake CLI.

The regression run passed 899 checks across ten suites. After adding three checks for empty default grants, the budget suite passed all 34 checks on rerun. The normal two-revision acceptance test passed. Both independent history checks reached the missing option on the baseline, including the case with two verified deliveries. The Forge trial project had no authorizations and zero provider attempts at the end of preparation.

```sh
prove tests/{codex-budget,codex-usage,measured-runs,authorization,project-init,executor-profiles,provider-quota,workflow-recovery,workflow-setup,spec-delivery}.t
node --test tests/acceptance/duplicates.mjs
```

These checks exercise parsing and accounting. Only an authorized live probe can establish what the installed CLI reports today.
