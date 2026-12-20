# GateSlip replay with a live verifier interrupted before its report

20 December 2026 · Forge · [Selected receipts](live-gateslip-replay-2026-12-20.json) · [Offline checks](live-gateslip-replay-2026-12-20.mjs) · [Controller revision](https://github.com/RecursiveServitor/ServitorCLI/commit/d5a009c6f66d80772b74942b28f4319113bc3987)

**Recovery succeeded without operator intervention.** Servitor interrupted the first correction verifier at 75 seconds. Two seconds later a fresh GPT-6.2 Sol session started on the same candidate. It verified the correction in 70 seconds. The interrupted attempt still has unknown usage.

## What changed since the first trial

The [earlier GateSlip trial](live-gateslip-2026-12-18.md) delayed the adapter after it already had both result and usage. This time the live session had started and produced 110 bytes of output when the trial adapter suspended its own process group with SIGSTOP. Neither the result file nor the usage file had arrived. The deadline supervisor and controller remained outside the suspended group.

Both trials used medium effort, a 75-second Project ceiling and a subscription resource capped at 16 attempts. This replay used a fresh project and isolated state on Forge. It exercised the real scheduler and provider. The stall was deliberately induced locally. The trial cannot establish when remote computation ended or how much the interrupted invocation consumed.

## One approval, two Runs

The trial operator asked Telos to separate the capacity System from the volunteer-slip Feature and approved the revised draft. The initial workflow produced a 33-byte slip with seven places free. The harness independently calculated 20 minus 13, downloaded the artifact and checked every byte before changing the desk copy to show eight places.

The correction brief asked for the original slip while preserving the damaged copy. Telos opened Work on the same approved Spec. It pinned volunteer-slip revision 1 directly and capacity revision 1 as a dependency. Setup chose a new supplement workflow that reused the original candidate and added a desk-preservation check. Its read-only reviewer inherited the Project ceiling and could repeat an incomplete review twice.

| Event | Seconds from first review start | Observation |
| --- | ---: | --- |
| First Sol session starts | 0 | New attempt on the corrective Work |
| Trial suspends the local group | 3 | No result or usage available |
| Controller records expiry | 75 | Exit 124, incomplete check, missing usage |
| Observer checks local processes | 76 | No members of the suspended session remain |
| Fresh Sol session starts | 77 | Same approval, candidate, Work digest and policy |
| Fresh session finishes | 147 | All five obligations pass, exit 0 |

No operator stop, retry, reassignment, budget edit or further approval occurred during recovery. The controller used the workflow's repeat transition. The fresh verifier checked capacity, content, download, desk preservation and scope. Its report named the revision-qualified Work reference and the digest of the complete request. The offline check recomputes that digest and compares the report hash against the delivery receipt.

The final download matched the baseline and independently constructed fixture byte for byte. The damaged desk copy still showed eight. Delivery was verified and Work remained open for a separate acceptance decision.

## Accounting and limits

| Run | Attempts | Usage reports | Unknown | Pending | Reported output tokens |
| --- | ---: | ---: | ---: | ---: | ---: |
| Initial delivery | 8 | 8 | 0 | 0 | 7,033 |
| Correction | 6 | 5 | 1 | 0 | 6,828 |

The 14 attempts include the interrupted verifier. Its reservation closed with empty metrics and one unknown report in each tracked unit. The subscription grant allowed the fresh attempt. Reported totals exclude the missing usage. This trial does not establish how a metered grant would behave or exercise exhaustion of both follow-ups. The successful review finished only five seconds inside the deadline.

Run the saved checks from the repository root with `node docs/reviews/live-gateslip-replay-2026-12-20.mjs`. They use local receipts only and make no provider calls.
