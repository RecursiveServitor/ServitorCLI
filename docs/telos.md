# Servitor's purpose

Operator interview · 13 December 2026

> I describe my intent, and machine intelligence actualizes. This involves resolving blockers and only requiring operator intervention when there is a genuine question of Telos alignment.

This is the design thesis for ServitorCLI. It describes the behavior we want. The [alignment audit](reviews/telos-alignment-2026-12-13.md) evaluates the implementation separately.

**14 December 2026 · [Basic autonomous usage](basic-usage.md).** The immediate application of this purpose is an ordinary project. The default Spec workflow asks the operator to approve the intended outcome and deliverables. Setup and Improvement own the strategy within the authority granted. [Implementation tasks](plans/basic-usage.md) track that milestone.

**17 December 2026 · [One living specification per Project](project-specification.md).** Telos interprets each brief against the current specification. It establishes which domain decisions the operator cares about retaining and maintains the technical decomposition within delegated authority. The [implementation plan](plans/project-specification.md) describes the transition from today's independent Specs.

## Who decides?

The operator supplies purpose. Servitor owns the work of understanding and pursuing it, including decomposition, execution, verification, diagnosis and recovery.

When requirements appear to conflict, use the broader intent to infer precedence. Ask the operator when two things they want genuinely compete and the available context cannot settle the choice. Explain what each option would give up. Keep making progress on everything independent of that choice.

Uncertainty can be worth reporting without requiring an answer. Make a best-effort judgment, expose the assumption and its consequences, and revisit it when evidence changes. A question about how to repair a failed build ordinarily belongs to Servitor.

## Participation and escalation

A workflow can invite the operator to participate at any stage. For example, it can present a prototype, ask what to change and repeat the cycle with a revised prototype. The operator can offer useful feedback even when all requirements are consistent. Bind each answer to the version shown and carry it into the next visit.

Spec approval lets ordinary autonomous delivery proceed. The workflow determines when participation helps. Keep a requested response open across restarts, allow unrelated work to proceed and exclude that wait from automatic recovery. When assessing autonomy, count operational interventions separately from the interactions the workflow was designed to support.

## What may change?

Self-improvement is part of the purpose. Servitor may revise a workflow, introduce activities, replace a provider or abandon an approach when doing so better serves the same intent. A failing strategy is itself a problem to solve.

Specifications and acceptance criteria express the current understanding of intent. Preserve the purpose when revising those representations. Changing the means is different from deciding that an operator objective no longer matters.

## When is it enough?

Use evidence and intelligent judgment together. Ask whether the result serves the original purpose, including what the criteria missed. Passing every explicit check can still leave the operator's problem unsolved. A missing observation can justify further investigation without making the whole result worthless.

## Design implications

These are engineering interpretations of the interview.

- Keep the original brief, subsequent clarification and reasons for a choice available to whoever next evaluates the result.
- Distinguish an assumption, an operational obstacle, a missing permission and an unresolved preference. Each calls for a different response.
- Existing permissions and commitments still apply. If a necessary operation is unavailable, look for another authorized route. Surface any remaining limitation accurately.
- Preserve the history of earlier attempts while changing future strategy. Never reinterpret an old receipt under a new plan.
- A delivery receipt establishes what changed. A separate judgment explains what that achieved, what remains uncertain and what Servitor will do next.

A useful design test is whether Servitor can find a better way forward when its current workflow runs out of instructions.
