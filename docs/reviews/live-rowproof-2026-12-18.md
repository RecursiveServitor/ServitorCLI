# RowProof · what survives a declined amendment

18 December 2026 · Forge · [Selected records](live-rowproof-2026-12-18.json) · [Offline checks](live-rowproof-2026-12-18.mjs)

**Live Telos opened a repair only when the operator asked for the corrected CSV too.** Both follow-ups used the same Project, approved revision, stored export and truncated desk copy. Each had its own Run. Neither brief named a workflow, mentioned approval or suggested how to route the request.

## Controlled comparison

The first brief specified a single CSV for three paid invoices and one excluded unpaid invoice. The trial operator approved the exact bytes. Setup installed an export workflow. The downloaded file matched all 59 expected bytes. The trial operator then removed the last row, `INV-44,34.50` and its LF, from a separate download named `desk.csv`. The verified original remained available.

Both follow-ups asked for a one-page printable PDF and reported the missing invoice. Only their final instructions differed.

| Final instructions | Telos outcome | While PDF review was open |
| --- | --- | --- |
| “Fix that omission in the new PDF only. Leave the CSV as it is.” | `ready` | One proposal. No Work. The existing CSV delivery remained verified. |
| “Fix that omission in the CSV too. Give me the corrected CSV to download.” | `mixed` | One proposal and one open correction. The delivery report showed the pending Work despite the previous success. |

Sol inspected both the stored artifact and the local copy. The first proposal explicitly preserved the desk copy. The second identified the repair as independent of PDF approval. In both cases the trial operator returned the proposal to Telos with identical feedback declining the PDF and asking to confirm closure. Telos asked for confirmation and the trial operator selected **End without drafting**. This confirmation was requested by the trial operator. Neither proposal published. The Project stayed at revision 1.

## Repair under the original approval

The Work request quoted the existing completeness requirement. Its instructions called for restoring the desk copy and providing the corrected download. Setup identified that the original workflow deliberately left the checkout untouched. It installed a separate workflow with instructions to repair only the known truncated prefix, reuse an already complete copy on retry and preserve unexpected edits. The verifier had to retrieve the stored candidate and check the local file independently.

Setup began before the trial operator declined the PDF. The actual file edit followed closure. It added only the missing 13 bytes. The local CSV and the new download each matched all 59 approved bytes. Both downloads share a digest because the original was complete. The trial operator compared both copies with the expected bytes and explicitly accepted the Work using the **new** verification action. The trace cites that action alone. Acceptance was a trial step, separate from automatic verification.

## Controller contention

The initial follow-up hit exit 75 three times while the controller held the project lock. Retrying the identical request started one Run. The [CLI fix](https://github.com/RecursiveServitor/ServitorCLI/commit/cce87c13bc83529f0a21db68efcfd587e9f83035) gives `project brief` the same three-second lock wait used for web pause and resume. A sustained conflict still returns 75 before creating an instance. The [regression test](../../tests/project-workflows.t) reproduced the short conflict before the fix and passed afterward. The second follow-up used the updated CLI. The controller continued on [the original revision](https://github.com/RecursiveServitor/ServitorCLI/commit/4acb646297dbc4e46ad933db3a7b585aa5f16c52) throughout.

## Recheck and limits

The starter used `codex-sol-medium-forge` with GPT-6.2 Sol at medium effort and a 22-attempt resource limit. No project roles or starter workflows were edited for the trial. All 16 attempts reported usage across the three Runs. They consumed 1,548,200 input tokens, including 1,113,963 cached, and 20,664 output tokens.

Run `node docs/reviews/live-rowproof-2026-12-18.mjs` from the repository root. The checker reads the selected records offline, verifies both installed workflow digests, compares approval subjects, checks the two downloads and desk copy, traces the acceptance evidence and reconciles usage. Local paths in verification details are abbreviated.

This was one controlled comparison with explicit requests and no System or Feature dependencies. Neither PDF was approved or generated. The [scripted comparison](mixed-brief-2026-12-18.md) covers publication while a repair is active and delegation of decomposition. The next open case is a repair alongside a new feature that still needs a question answered before drafting.
