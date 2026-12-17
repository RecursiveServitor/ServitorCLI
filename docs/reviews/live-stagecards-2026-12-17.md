# StageCards · correcting a delivery and changing a promise

17 December 2026 · Forge · [Trial records](live-stagecards-2026-12-17.json) · [Offline checks](live-stagecards-2026-12-17.mjs)

**Telos opened corrective Work for a missing cue. It asked for review when the operator added a wait time to each strip.** Three Runs shared one Project and one specification.

| Brief | Telos result | Review and evidence |
| --- | --- | --- |
| Make a downloadable three-line cue sheet | Propose revision 1 | The test operator approved the sheet and delegated layout. |
| Restore the missing Sound cue in a supplied print copy | Open Work on revision 1 | Same Spec approval and file digest. A new review checked the exact correction. |
| Add waits and keep each existing strip intact | Propose revision 2 | The first revision remained current until the test operator approved the new requirement. |

## A controlled defect

Sol ran the starter with no local role or workflow edits, using `codex-sol-medium-forge` and medium effort. The test operator submitted three briefs without attaching a Spec or selecting a route. Telos kept this small sheet at Project scope. This trial exercises an empty contract list. [LabelEditions](live-delegated-editions-2026-12-17.md) covers a shared System and dependent Features.

The original 69-byte file was correct. The test operator downloaded it and removed just the middle line from a separate print copy in the Project. The operator supplied the damaged copy, leaving the original in Servitor's artifact store.

Telos quoted the existing completeness requirement, compared the two copies and identified the missing Bell cue. While Work awaited selection, the delivery report showed `incomplete` despite the earlier success. Setup reused the installed workflow. The new reviewer checked that inserting exactly 21 bytes at offset 24 restored the original. The file digest alone cannot distinguish the two reviews.

Verification left the Work open. After comparing both downloads and reproducing the damaged copy, the test operator explicitly accepted the correction with `--verified-delivery` under `trial:stagecards-review`. The resulting evidence cited the second verification action. This trial did not automate acceptance.

## A read-only lookup failure

The [initial and correction Runs](https://github.com/RecursiveServitor/ServitorCLI/commit/55381faa834addbe451ea5b96e44c51ab9e2af5c) exposed a problem. The Telos executor could read the artifact, but `project deliveries --spec` tried to create a temporary file in a read-only session. Telos recovered through a stored verification receipt.

The same lookup failed in a separate Codex read-only sandbox with exit 30. The [fix](https://github.com/RecursiveServitor/ServitorCLI/commit/c6dd346103e3e11f563c4cb89006421d6c7273ea) lets read queries use anonymous memory for input and diagnostics when scratch files are unavailable. The exact lookup and Work trace succeeded in that sandbox. The controller was drained and restarted with the fix before the third brief. The before and after acceptance traces in the record also use the updated trace code.

## A new commitment

Telos identified the verified artifact by digest. It recognized that preserving the existing prefixes now fixed the previously delegated field order and separators. The proposal kept the production method delegated. No second Work item opened. Setup revised the installed workflow to compare the new file with the exact revision 1 download.

The elapsed times from 18:05 to 18:10 and 18:10 to 18:25 give the expected suffixes. The verified download read as follows.

```text
Lighting | Blue | 18:05 | wait 5 min
Sound | Bell | 18:10 | wait 15 min
Lighting | Gold | 18:25 | end
```

## Recheck

The three Runs used 6, 4 and 6 executor visits. All 16 reported usage, totalling 2,175,637 input tokens, including 1,703,285 cached, and 25,732 output tokens. After the controller drained, read-only sandbox queries reproduced all three workflow results and downloads and the accepted Work trace. The three Run balances were unchanged.

Run `node docs/reviews/live-stagecards-2026-12-17.mjs` from the repository root. The checker uses the selected records, with local paths abbreviated. It compares approval subjects, checks the Work evidence and file digests, computes the waits from the original lines and reconciles usage totals. It makes no provider calls.

This is one comparison with two separate follow-ups. A single mixed request remains untested.
