# Recovery after a live Sol verification deadline

15 December 2026 · [Servitor revision cdf6b99](https://github.com/RecursiveServitor/ServitorCLI/commit/cdf6b99ac63fdc5fb57aef0b0ef8dcb78f9f33e3) · [Trial evidence](live-verification-deadline-2026-12-15.json) · [Original delivery](live-rangefold-2026-12-15.md#repeat-with-the-revised-starter)

**Servitor discarded a passing result from an interrupted attempt and verified the same commit in a fresh Sol session.** The retry began three seconds after expiry. I submitted the verification brief and approved Spec revision 1. There were no further decisions, manual stops, retries, usage corrections or grant changes.

## What was interrupted

On Forge I created RangeFoldRecovery with the previous RangeFold baseline and candidate. I installed a project workflow adapted from the earlier delivery and asked Setup to use it. The first stage tested the pinned commit in a clean extraction. The second stage independently reviewed those results and the exact Git objects. The workflow gave this read-only check 120 seconds per attempt and one follow-up.

All executor calls used GPT-6.2 Sol at medium effort through Codex CLI 0.173.0. Only the reviewer used a project-local wrapper. On its first visit the wrapper ran the stock provider to completion, copied its verification and usage for comparison, then replaced itself with a 300-second sleep. Further visits ran the stock provider directly. The controller, deadline handler and accounting code were unchanged.

This simulated an adapter hanging **after** real inference had returned. It exercised the risk of accepting a completed-looking result too early. The trial did not interrupt a model mid-generation, reproduce a spontaneous provider hang or test a missing usage report. An [explicit operator stop](../servitor.md#workflow-retry-and-recovery) still requires an explicit retry.

## Observations

| Time (UTC) | Evidence |
| --- | --- |
| 20:57:15 | The first review started. |
| 20:58:27 | The adapter was sleeping. The saved result passed all six obligations. Servitor reported incomplete delivery, no accepted checks and one pending attempt. |
| 20:59:15 | The process group was gone. Exit status was 124. Pending attempts fell to zero and the provider's usage was recorded. |
| 20:59:18 | A different attempt began with a fresh session and no continuation. The report retained the deadline gap for the same commit. Only the new attempt was pending. |
| 21:00:31 | The second review exited successfully. Its six observations passed. The delivery history retained both checks, with verification attached only to the second. |

## Evidence and limits

The [trial record](live-verification-deadline-2026-12-15.json) includes the approved text, effective check rule, attempt ledger, process and accounting snapshots, and the outcome of each observation. The two reviews had distinct session handles and different verification contents. Neither had a source attempt for resumption. The complete review text and execution report remain in the local trial project.

- **Identity.** Spec `telos:spec:b8dd5aba-334a-419a-93ea-12d859561f45:1` and measured Run `83211434-4f60-4ba6-a277-b6631c2bc88b` stayed at revision 1. Both reviews checked `900aa82e308d48419e17fb6e2e6178fe5636a875` under the same approval, publication and subscription grant.
- **Accounting.** Six sessions took 6 minutes 39 seconds from first provider entry to final exit. The interrupted attempt reported 113,659 input and 3,216 output tokens. Its saved usage matched the ledger. The Run totaled 562,656 input tokens including 408,963 cached and 14,138 output tokens including 969 reasoning. All six reports matched the balance. No usage remained pending or unknown.
- **Product checks.** The execution stage recorded 27 tests and 23 direct probes. Separately, I extracted the pinned commit with `git archive` and ran `node --test rangefold.test.cjs` and the [independent checker](rangefold-check.mjs) in an isolated network namespace. All 27 tests and 127 independent cases passed on Linux with Node.js 24.23.0.
- **Cleanup.** The only worktree remained on `main` at `cb5a7d38e792f3aae5413b8de6b5a5939f78d1c8`. The only other ref, `refs/heads/private/rangefold-a09b709b`, still pointed to the candidate. The temporary extraction was gone. I drained the trial controller after verification.

On Forge, 369 regression checks passed across [delivery evidence](../../tests/delivery-evidence.t), [measured Runs](../../tests/measured-runs.t), [Spec delivery](../../tests/spec-delivery.t) and [Codex usage](../../tests/codex-usage.t). These cover explicit stops, a timed check without a usage report and usage accounting on resume.
