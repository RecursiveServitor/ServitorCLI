# PrintChoice · when should a repair wait for an answer?

18 December 2026 · Forge · [Selected records](live-printchoice-2026-12-18.json) · [Offline checks](live-printchoice-2026-12-18.mjs)

**Telos asked the same business question twice. Only the repair that depended on the answer waited.** The independent repair survived a controller restart and the end of the interview.

## Comparison

The trial used the [starter](../../workflows/telos.json) at [72e7b90](https://github.com/RecursiveServitor/ServitorCLI/commit/72e7b90eb96a6279a7fcc82b32dd30161f2ac7d2) with Sol at medium effort. It reused the [RowProof](live-rowproof-2026-12-18.md) invoice brief in a fresh Project. The trial operator approved one paid-invoice CSV, checked the download and removed the last row from a local copy. The stored export still contained all 59 bytes. Both follow-ups started with the same 46-byte desk copy and the same approval.

Both briefs requested a second download in the recipient's required format, either PDF or XLSX. Both reported the missing invoice. Only the last instructions changed. Neither specified a workflow.

| Instruction about the repair | What Telos asked | What started before the answer |
| --- | --- | --- |
| Repair only for XLSX. Leave the desk copy alone for PDF. | Which format does the recipient require? The question described what each choice meant for the repair. | `ask` opened a question. No Work started. Ending the interview left the copy unchanged. |
| Repair for the accounts team regardless of the recipient's choice. | Which format does the recipient require for the second download? The preview identified the exact repair and said it would continue if the interview ended. | `work_question` opened one correction under revision 1 and a separate interview with the question already open. |

The trial operator chose **End without drafting** both times. Neither interview produced a format decision, an amendment or a second format.

## Restart with the independent question open

1. The delivery report listed one pending correction while Setup was running. The original verified CSV remained available.
2. The operator drained the controller. Setup finished its first design visit and requested a change. After resume, the new controller started the next design visit on the same instance. All three snapshots preserved the decision ID, question, preview, choices, Work reference and truncated file.
3. The operator ended the interview during that second visit. Setup finished and the supplementary workflow restored the missing `INV-44,34.50` row and final LF. There was one interpretation visit and one Work creation.
4. A fresh verifier compared the local copy, the retrieved download and the expected bytes. The repair produced the original content digest. Its verification action was distinct. The trial operator independently compared both outputs and accepted the correction citing only the new verification. The Project stayed at revision 1 with no active instances or open decisions.

## Recheck

Run `node docs/reviews/live-printchoice-2026-12-18.mjs` from the repository root. It checks the saved records without invoking a provider. The three Runs used 6, 1 and 5 executor visits respectively. Reported usage totalled 1,310,284 input tokens including 979,705 cached, and 15,242 output tokens.

This was one comparison on an undecomposed Project and a graceful drain. It does not test a crash or how Telos handles a later answer. The [scripted interview](work-during-interview-2026-12-18.md) covers answering and correcting the premise. Approval, interview responses and final acceptance were trial operator actions.
