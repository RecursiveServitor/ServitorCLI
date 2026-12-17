# LabelPair · selective reuse under a delegated change

17 December 2026 · Forge · [ServitorCLI 3da17b4](https://github.com/RecursiveServitor/ServitorCLI/commit/3da17b448d515db8a02adecc551e3137e243c7be) · [Trial records](live-labelpair-2026-12-17.json)

**Setup used the earlier marker finding as a planning baseline.** It kept the installed workflow and required fresh evidence for the entire second file. Both deliveries verified. The trial needed a manual review retry and a redraft.

## Controlled change

A new Project used the starter with two local role additions. The interview was instructed to model the common date convention as one System, use one Feature per detachable label and keep the exact format delegated. The Spec writer was asked to retain unchanged prose. The JSON includes those additions and both briefs. Setup, implementation and verification received no trial-specific instructions from the test operator. This exercise isolates reconciliation. [StallClose](live-stallclose-2026-12-17.md) tested decomposition with the unmodified starter.

The test operator submitted the briefs, read the previews and approved each edition. The second brief requested another format for the same date and attached no Spec. Telos chose the two formats. The Project ID, Spec ID, approved text, decisions, dependencies and three Feature revisions stayed fixed. Only the date System advanced, through its technical choice.

| Label | First edition | Second edition |
| --- | --- | --- |
| Studio C | 8 March 2027 | March 8, 2027 |
| Reservation L7 | 8 March 2027 | March 8, 2027 |
| Supply marker | `Blue chalk \| Shelf 4` | Identical 20 bytes before LF |

The files were 75 and 77 bytes. Replacing the two dates in the first file produced the exact second file, including its line endings.

## Which findings survived

The second Setup visit received the same reconciliation as the direct query. Its plan identified the successful retry, retained the marker as a baseline, and required new checks for both dated Features despite their unchanged revision numbers.

| First review indices | Finding | Why |
| --- | --- | --- |
| 0, 1, 7 | Recheck download, structure and scope | Project-wide findings have no contract pins. |
| 2, 3 | Recheck room and booking labels | Both depend on the date System. |
| 4, 5 | Recheck date matching and replacement | Both directly cite the changed System. |
| 6 | Marker unchanged | Its own revision and dependencies are unchanged. |

The old delivery remained verified against its original publication. The mixed evidence required a new review. The second reviewer downloaded the new candidate, checked its digest, reconstructed its bytes, substituted the first date convention in memory and checked the marker again. There was no automatic transfer of a passing verdict or demonstrated saving of a verification visit.

## Interventions and limits

- The first reviewer completed a probe but returned no verdict within six minutes. The test operator stopped that read-only launch and used `workflow retry`. A fresh session verified the same candidate in 65 seconds. The action, visit, history, inputs, prompt and policy digest were preserved. The underlying cause of the delay is unknown.
- The first writer’s rendering record contained invalid JSON escapes in shell commands. The reviewer disclosed this, treated the record as untrusted text and independently reconstructed the file. The record was internal metadata. The operator required a plain-text file. Setup recommended a JSON encoder in its next plan. That advice did not appear in the unchanged writer prompt or its input references. The second record parsed and matched the file. The trial cannot attribute that improvement to the plan.
- The second proposal inserted two line feeds before a generated appendix. The operator requested a redraft. Both final approval digests matched. The starter still requested another approval for the identical operator text.
- The controller drained after 13 of 18 attempts on `gpt-6.2-sol` at medium effort. Twelve reported 1,003,394 input tokens including 671,877 cached, and 15,813 output tokens. The stopped attempt has unknown usage and is excluded.

## Follow-up verification

The following changes were tested separately after the live inputs were captured.

- The new [Spec outcome](../telos-workflow.md#reuse-the-project-narrative) recovered the original narrative from the pinned input and reproduced the exact approved preview on replay. The [workflow test](../../tests/telos-contracts.t) also changes a System promise and checks that the new appendix replaces the old one.
- [Reconciliation](../telos-workflow.md#reconcile-a-changed-specification) now names the `date-format` choice and its changed `basis` and `value` fields. The JSON records this addition separately as `post_trial_direct_changes`. Removing it reproduced the entire original report.
- The Workflow Designer role now asks producers to check serialized evidence and reviewers to report any required fact that remains unsupported. A live repeat with this guidance is still open.

Run this check from the repository root to verify the two approval hashes, the file hashes and the exact changed bytes. The records generalize local executable paths.

```sh
node <<'JS'
const assert = require('node:assert/strict')
const crypto = require('node:crypto')
const { editions, reconciliation } = require('./docs/reviews/live-labelpair-2026-12-17.json')
const digest = s => 'sha256:' + crypto.createHash('sha256').update(s).digest('hex')
const [a,b] = editions
for (const item of editions) {
  assert.equal(digest(item.approved_text), item.subject)
  assert.equal(digest(item.file), item.candidate)
}
assert.equal(a.subject, b.subject)
assert.equal(a.file.replaceAll('8 March 2027', 'March 8, 2027'), b.file)
assert.deepEqual(reconciliation.deliveries[0].coverage
  .filter(c => c.applicability === 'unchanged').map(c => c.index), [6])
JS
```
