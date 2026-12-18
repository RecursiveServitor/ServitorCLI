# GateSlip · automatic verification recovery on corrective Work

18 December 2026 · Forge · [Selected records](live-gateslip-2026-12-18.json) · [Offline checks](live-gateslip-2026-12-18.mjs)

Servitor stopped the first read-only verifier at the Project's 75-second ceiling. Three seconds later, the installed workflow started a fresh Sol session on the same candidate, Work request, and approval. The fresh verifier passed without a manual stop or retry.

## Correction under the original approval

The trial used GPT-6.2 Sol at medium effort and the controller at [1db8a60](https://github.com/RecursiveServitor/ServitorCLI/commit/1db8a601043c0650e01d6c107bca5cb9126be500). The trial operator asked Telos to track the capacity calculation and the slip layout separately before approving revision 1. Telos published a volunteer slip Feature that depends on a capacity System. Setup installed an artifact delivery workflow with two verification follow-ups. Its verifier inherited the Project ceiling.

The trial operator changed the desk copy from *Free: 7* to *Free: 8*, then submitted a brief focused on the volunteer slip. Telos opened corrective Work under the original approval, pinning the slip directly and capacity as a dependency. Setup chose the installed workflow and reused the content-addressed original as the correction candidate. Both verifiers had to check that candidate independently.

## Deadline and accounting

The trial adapter ran the real provider, saved the returned result and usage, then deliberately held its process open on the first read-only correction check. While the process was still running, the delivery had no recorded check. At 75 seconds Servitor stopped the attempt, recorded exit 124 as an incomplete check, and discarded the passing result for delivery purposes. The selected workflow's repeat transition started a fresh session with the same verification policy and pinned inputs. Its passing result became the correction's verification evidence.

| Correction verifier | Elapsed | Recorded result | Reported output tokens |
| --- | ---: | --- | ---: |
| First | 75 s | Incomplete, exit 124 | 2,576 |
| Fresh | 53 s | Verified, exit 0 | 2,349 |

The correction Run settled five attempts and recorded 6,880 output tokens. The original delivery Run settled eight attempts and recorded 7,074 output tokens. Both ledgers had zero pending attempts and zero unknown usage reports.

## Independent comparison and limits

I retrieved the verified artifact through the CLI and compared all 33 bytes with the original download and an independently calculated fixture. Each ended in an LF and reported seven places free, from 20 minus 13. The desk copy still had the deliberately incorrect value. The correction's verification is recorded separately from Work acceptance, which remains open.

This is one deliberate adapter delay after Sol had already returned a result. It exercises automatic recovery and recorded usage when the adapter has both result and usage files available. It leaves follow-up exhaustion and genuine provider stalls for separate trials.

Run the offline comparison from the repository root.

    node docs/reviews/live-gateslip-2026-12-18.mjs

It checks the saved artifact bytes and digest, authorization and contract pins, attempt and usage records, and the delivery state observed before expiry and during the repeat.
