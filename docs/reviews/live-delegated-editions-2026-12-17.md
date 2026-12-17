# LabelEditions · three deliveries under two approvals

17 December 2026 · Forge · [ServitorCLI 8186d93](https://github.com/RecursiveServitor/ServitorCLI/commit/8186d934783755ee9327bb34e7b7b3b097e5172e) · [Trial records](live-delegated-editions-2026-12-17.json) · [Offline checks](live-delegated-editions-2026-12-17.mjs)

**Sol changed a delegated date format without asking again. It stopped for approval when the required text of a label changed.** Each brief produced a new revision of the same Project specification, a separate Run and a separately verified file.

| Edition | Request | Spec workflow | Result |
| --- | --- | --- | --- |
| 1 | Create three labels and choose the date format | Propose, approve, publish | Both dates read `8 March 2027`. Marker ends in `Shelf 4`. |
| 2 | Choose a different format within the same delegation | Technical revision, publish | Both dates read `March 8, 2027`. All other bytes match. |
| 3 | Move the bin to Shelf 9 and preserve the dated labels | Propose, approve, publish | Only the digit in `Shelf 4` changed. |

## What the workflow chose

The first two briefs repeat [LabelPair](live-labelpair-2026-12-17.md) on a fresh Project with the stock starter. There were no local role additions, Spec attachments or manual route selections. The test operator submitted three briefs, inspected the proposed texts and approved editions 1 and 3. Sol ran through Codex CLI 0.173.0 at medium effort. This is one live classification trial. A controller step briefly blocked submission of the third brief. Retrying the same intake ID created one Run. No executor required a manual retry.

Telos chose one shared date System, two dependent Features and an independent marker Feature. For edition 2 the Spec writer chose `technical` for `date-format`. Only the System advanced. The approved text and decision ID stayed identical. The new publication had its own publisher and began with incomplete delivery.

Setup reused the installed workflow. Of six earlier findings, only the marker remained applicable for planning. Three findings depended on the changed System and two applied to the whole file. The reviewer checked the new download afresh. Both files matched their LabelPair counterparts byte for byte.

## Changing a requirement

While the third decision was open, edition 2 remained current and only two deliveries existed. The proposed change advanced the marker Feature and preserved both delegation decisions. The new Project prose also required an exact comparison with edition 2, so the other contracts needed review despite their unchanged versions.

Telos reported that it could not find a prior file in the checkout. The proposal repeated that uncertainty. Setup independently found the edition 2 artifact through its verification record. It changed the writer and reviewer prompts to retrieve that exact file, check its digest and compare the dated lines. The test operator supplied no artifact or retrieval hint.

The starter instructions now direct Telos to check the pinned delivery when a brief depends on earlier output. The live trial predates that instruction change.

## Run accounting

The three Runs used 6, 5 and 6 executor visits respectively. All 17 visits reported usage. The balances summed to 2,177,119 input tokens, including 1,692,319 cached tokens, and 24,494 output tokens. The trial controller drained with no open decisions or outstanding visits.

## Recheck the record

Run `node docs/reviews/live-delegated-editions-2026-12-17.mjs` from the repository root. It checks the recorded approval subjects, revisions, dependencies, verification findings, file digests, byte differences and usage totals without calling a provider. The record contains selected evidence with local paths abbreviated. It cannot reproduce the model's decisions.

The `approval_lookup` field comes from replaying exact delivery queries after the reporting change. Only edition 2 returned `approval_spec`, pointing directly to edition 1. The original delivery reports otherwise matched, and all three downloads and Run balances were unchanged.
