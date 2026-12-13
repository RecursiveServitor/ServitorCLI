# M1 evaluation · What passed and what was missed

13 December 2026 · [Roadmap](../../ROADMAP.md) · [Evaluator inputs](../plans/quiescence-and-reflection.md#original-intent-in-reflection)

## Qualitative assessment

I reviewed the following cases as the implementing model. I knew the expected outcomes. This was an informed review, not a blind trial of a deployed reflection provider.

**The missing guide.** The operator asked for alpha, beta and a consumer of alpha, then explicitly requested a file explaining the outputs. The approved draft retained just the output requirement. A passing combined check establishes that the outputs exist. It says nothing about whether a user can find the requested guide. Approval of a draft that omits the file is weak evidence that the operator withdrew that request.

My first disposition would be to inspect `usage.txt` at the delivered commit and compare its contents with the outputs. The absence of a criterion leaves this uncertain. Once the check reports the file absent, the objective is partly met. Record the missing guide against the cited correction and commit. Preserve the successful delivery receipt. A later request to drop the guide changes the next revision's purpose without changing this assessment.

**Unattended operation.** In [audit finding 3](telos-alignment-2026-12-13.md), execution succeeds under normal conditions but a provider outage requires a human retry. The happy path gives no evidence of unattended recovery. Given a trace showing that manual retry is the only way forward, I would record a recovery gap and investigate safe automatic resumption. With only a successful run, I would request a scoped outage test before asserting a defect. Neither case establishes a preference conflict.

## What the regression tests establish

[Missed intent](../../tests/missed-intent.t) exercises the missing guide in a temporary Git repository. The scripted evaluator receives the actual correction, proposes one investigation and cites the resulting observation at the delivered commit. A later interview reverses the request. Rebuilding the earlier snapshot must reproduce the original facts and IDs.

[Telos intent](../../tests/telos-intent.t) isolates a continuing workflow. A generated answer, a decision after approval, a different project and a different target must not supply operator evidence. [Reflection](../../tests/reflection.t) covers a direct publication with no interview.

These checks measure evidence delivery and routing. They cannot establish how reliably a provider notices omissions. For a blind comparison, give the selected evaluator both cases with and without the interview turns. Include a control where the operator explicitly withdraws the requirement before approval. Score correct gap identification, citations, acknowledgment of uncertainty and unnecessary questions. Keep this evaluation separate from deterministic CI.
