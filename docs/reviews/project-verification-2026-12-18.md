# A Project deadline for corrective Work

18 December 2026 · [Design](../project-specification.md) · [Configuration](../servitor.md#set-a-verification-budget) · [TillPair](live-tillpair-2026-12-18.md)

In TillPair a silent check needed a manual stop. The workflow allowed a repeat but had no deadline. This trial separates two decisions. The Project sets a ceiling on eligible attempts. The workflow controls what happens after an incomplete check.

## Experiment

The [statement fixture](../../tests/telos-work.t) uses a scripted provider and a local substitute for `at`. Servitor performs the installation, selection, admission, process interruption, evidence checks and accounting. The two-second ceiling is a test value.

1. The operator approved one Spec. Its export and report Features depend on a ledger System that depends on import. Setup installed document delivery under a Project ceiling.
2. A missing row opened corrective Work under the same approval. Setup revised the verifier prompt and selected the updated workflow. Neither artifact declared a timeout.
3. After selection the fixture removed the Project ceiling. The first reviewer reported 17 synthetic tokens and slept for ten seconds. Servitor interrupted it at the pinned two-second limit and recorded exit 124 and an incomplete check.
4. The workflow's repeat transition started a fresh session. It received the same artifact reference, publication, approval, Work request, two direct Feature revisions and two System dependencies. It verified the statement. Only that verification supported the separate acceptance decision.
5. The next Work item selected the same workflow without a deadline. Its reviewer slept for three seconds and completed in one visit.

The corrective Run recorded the stopped attempt and its 17 tokens once. Usage for the succeeding verifier remained unknown. The [software delivery fixture](../../tests/spec-delivery.t) covers the opposite case, where the stopped provider writes a passing result and reports no usage. Servitor discards the premature result and keeps the missing usage visible.

## Boundaries

The [installation tests](../../tests/workflow-install.t) check shorter and longer stage limits, invalid settings, child workflows, stale revisions and preservation of the source artifact. [Binding tests](../../tests/delivery-evidence.t) exclude visits with a task workspace or a separate recovery verifier. Timing starts with the provider attempt. No timer applies to operator feedback.

This exercise does not establish why the TillPair reviewer went silent or how much time a real review needs. An adapter that launches detached or remote work can outlive its process group. A follow-up still needs a workflow route and Run authority.

Reproduce from the repository root with `prove tests/telos-work.t tests/workflow-install.t tests/delivery-evidence.t tests/spec-delivery.t tests/check-deadline.t`.
