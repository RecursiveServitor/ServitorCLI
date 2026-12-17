# StallClose · one Project, two settlement rules

17 December 2026 · Forge · [ServitorCLI 4f47736](https://github.com/RecursiveServitor/ServitorCLI/commit/4f4773616e3f4b2f9e5159c1f8079aae6f810aeb) · [Trial records](live-stallclose-2026-12-17.json)

Both deliveries verified under one specification. The cashier and bookkeeper received the same revised payout. The separate lock-up card survived byte for byte. **The trial demonstrates reuse of an earlier artifact as a baseline. Selective reuse of earlier findings remains open.**

## Procedure

A test operator supplied two fictional briefs to the default workflows in a new directory Project. For each brief the test operator read and approved the proposed Spec. No intervention was needed during Setup, writing or review. Both briefs were complete enough to proceed without interview questions. The trial did not exercise exploration or correction of an existing defect.

Neither brief attached a Spec or prescribed a contract graph. The second intake received the first approved text, authority and graph. The Project and Spec IDs stayed fixed. The publication, Run and artifact changed. The operator specified arithmetic, disclosure and card content, and delegated layout, production and verification.

| Rule | Gross | Fee | Payout on both sections | File | Findings |
| --- | ---: | ---: | ---: | ---: | ---: |
| 10% rounded on each sale | €22.11 | €2.22 | €19.89 | 567 bytes | 13 |
| 10% rounded on the sum | €22.11 | €2.21 | €19.90 | 558 bytes | 7 |

An independent calculation used integer cents and `floor((gross + 5) / 10)` for a 10% fee rounded half up. Sales of 1,005, 1,005 and 201 cents give fees of 101, 101 and 20 cents individually. Rounding once on 2,211 gives 221 cents. The one-cent difference exposes accidental use of the old rule.

## What changed

The configurable Telos workflow proposed one System, `settlement`, and three Features. The System advanced to revision 2. Both reader Features stayed at revision 1 and inherited the new System through explicit dependencies. The lock-up Feature stayed at revision 1 with no dependency. The technical choice mirrored the required rounding rule in each publication.

Setup cited the earlier verification action and used the first file as a baseline. It installed new writer and reviewer instructions while keeping the same workflow structure. The reviewer retrieved both artifacts, recomputed the settlement, inspected each reader's section in isolation and compared the full card including its final newline. Both reviews covered the same six obligations. The second grouped more checks into individual findings.

The trial audit independently checked the approved previews against the published text, hashed both retrieved files, checked the monetary amounts and cashier disclosure, and compared the 44 card bytes. It reconstructed the dependency pins from the graph for all 20 findings. After the amendment the original publication, delivery, artifact, launches and Run balance were still retrievable unchanged.

## Why all 13 findings required review

Six findings had a changed settlement pin. Five covered the Project as a whole and two covered only the card. The second Spec also rewrote Project prose and the bases of all four decisions. Only the settlement decision changed value. The card now had an explicit obligation to match the first artifact byte for byte. An earlier check of the sentence alone could not establish that comparison.

The captured Setup input matched the reconciliation report. Replaying the same state with the new [report](../telos-workflow.md#reconcile-a-changed-specification) produced the same result after excluding the added `project_changes` field. The JSON separates that diagnostic under `post_trial_project_changes`. It was unavailable to the live executors.

A better control is a delegated change scoped to one System with unchanged Project prose, authority and unrelated obligations. Check that the independent finding stays eligible, that Setup explains its use and that the new candidate still receives its own verification.

## Usage

Codex CLI 0.173.0 ran `gpt-6.2-sol` at medium effort through the subscription provider. Each Run had one interpretation, one draft, two design visits for installation and selection, one write and one independent review. The controller drained after 12 of 20 allowed attempts with no pending, interrupted or unknown usage.

| Revision | First launch to last exit | Input tokens | Cached input included | Output tokens |
| --- | ---: | ---: | ---: | ---: |
| 1 | 276 s | 844,516 | 650,675 | 9,992 |
| 2 | 301 s | 1,011,644 | 805,206 | 11,185 |

The records include the briefs, approvals, approved text, contracts, Setup rationale, outputs, observations and launch counters. Each pin tuple gives the contract ID, revision and relation. The reviewer's local working directory is generalized. To check the recorded hashes and card from the repository root, run

```sh
node <<'JS'
const assert = require('node:assert/strict')
const crypto = require('node:crypto')
const { revisions } = require('./docs/reviews/live-stallclose-2026-12-17.json')
const digest = text => 'sha256:' + crypto.createHash('sha256').update(text).digest('hex')
const cards = revisions.map(r => {
  assert.equal(digest(r.approved_text), r.subject)
  assert.equal(digest(r.output), r.checks[0].candidate)
  const card = Buffer.from(r.output.split('\n\n')[2])
  assert.equal(card.length, 44)
  assert.equal(digest(card), r.oracle.card_digest)
  return card
})
assert.deepEqual(cards[0], cards[1])
JS
```
