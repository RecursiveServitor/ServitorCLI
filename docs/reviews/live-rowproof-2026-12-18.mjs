// Offline consistency checks for the selected RowProof records. No provider calls.
import assert from 'node:assert/strict'
import { createHash } from 'node:crypto'
import { readFileSync } from 'node:fs'

const record = new URL('./live-rowproof-2026-12-18.json', import.meta.url)
const trial = JSON.parse(readFileSync(record, 'utf8'))
const { runs, deliveries, desk, spec, approval, publication } = trial
const [baseline, print, office] = runs
assert.deepEqual(runs.map(r => r.id), ['export', 'print', 'office'])
assert.equal(new Set(runs.map(r => r.run)).size, 3)
assert.equal(trial.revision, 1)
assert.equal(trial.status, 'verified')
const digest = value => 'sha256:' + createHash('sha256').update(value).digest('hex')
const attempts = new Set()
for (const run of runs) {
  assert.equal(run.visits[0].stage, 'interpret')
  assert.equal(run.visits[0].outcome, run.route[0])
  for (const visit of run.visits) {
    assert(!attempts.has(visit.attempt))
    attempts.add(visit.attempt)
    assert(visit.start <= visit.end)
  }
  for (const key of ['input', 'cached', 'output']) {
    assert.equal(run.visits.reduce((sum, visit) => sum + visit[key], 0), run.totals[key])
  }
}

const csv = 'invoice,amount_dkk\nINV-41,120.00\nINV-43,95.50\nINV-44,34.50\n'
assert.equal(desk + 'INV-44,34.50\n', csv)
assert.equal(deliveries.length, 2)
for (const delivery of deliveries) {
  assert.equal(delivery.file, csv)
  assert.equal(delivery.verification.candidate, digest(csv))
  assert.equal(delivery.verification.spec, spec)
  assert.equal(delivery.spec, spec)
  assert.equal(delivery.approval, approval)
  assert.equal(delivery.publication, publication)
  assert.equal(delivery.status, 'verified')
  assert(delivery.verification.observations.length > 0)
  for (const o of delivery.verification.observations) assert.equal(o.outcome, 'pass')
  const run = runs.find(r => r.run === delivery.run)
  assert(run.visits.some(v => v.action === delivery.action && v.outcome === 'verified'))
}

assert.deepEqual(baseline.route, ['ready', 'send'])
assert.deepEqual(baseline.decisions.map(d => d.choice), ['approve'])
const [approved] = baseline.decisions
assert.equal(approved.id, approval)
assert.equal(approved.subject, digest(approved.preview))
for (const followup of [print, office]) {
  assert.equal(followup.base, spec)
  assert.equal(followup.approved_digest, approved.subject)
  assert.equal(followup.at_review.head, 1)
  assert.deepEqual(followup.decisions.map(d => d.choice), ['reconsider', 'stop'])
  const [proposal] = followup.decisions
  assert.equal(proposal.subject, digest(proposal.preview))
  assert.match(proposal.preview, /PDF/)
  assert.match(proposal.preview, /INV-44/)
  assert.equal(followup.successors.find(s => s.selection === 'spec').instance, proposal.instance)
}
assert.deepEqual(print.route, ['ready', 'send'])
assert.deepEqual(print.at_review.work, [])
assert.deepEqual(print.at_review.deliveries, [{run: baseline.run, status: 'verified'}])
assert(!deliveries.some(d => d.run === print.run))

const {ref, request, trace, final_desk} = trial.correction
assert.deepEqual(office.route, ['mixed', 'dispatch_both'])
assert.deepEqual(office.successors.map(s => s.selection), ['work', 'spec'])
assert.deepEqual(office.at_review.work, [{ref, state: 'open'}])
assert.deepEqual(office.at_review.pending, [ref])
assert.equal(office.decisions[0].feedback, print.decisions[0].feedback)
assert.equal(request.spec, spec)
assert.equal(request.approval, approval)
assert.equal(request.kind, 'correction')
assert(request.quote.length && approved.preview.includes(request.quote))
assert.match(request.instructions, /INV-44/)
assert.doesNotMatch(request.instructions + request.criteria, /PDF/i)
assert.equal(final_desk, csv)

const original = deliveries.find(d => d.run === baseline.run)
const repair = deliveries.find(d => d.run === office.run)
assert.equal(original.work, undefined)
assert.equal(repair.work, ref)
assert.notEqual(original.action, repair.action)
assert.equal(original.verification.candidate, repair.verification.candidate)
assert.notEqual(original.workflow_revision, repair.workflow_revision)
for (const d of deliveries) {
  assert.equal(digest(JSON.stringify(d.workflow)), 'sha256:' + d.workflow_revision)
}
assert.equal(repair.workflow.id, 'desk-csv-correction')
const [review, close] = office.decisions
const firstDesign = office.visits.find(v => v.stage === 'design')
assert(firstDesign.start < review.responded)
assert(office.visits.some(v => v.stage === 'repair' && v.start >= close.responded))
assert.equal(trace.spec_ref, spec)
assert.equal(trace.ref, ref)
assert.equal(trace.state, 'accepted')
assert.deepEqual(trace.acceptance.evidence_ids, ['delivery-' + repair.action])
assert.equal(trace.acceptance.authority, 'trial:rowproof-review')
console.log('RowProof verified across', runs.length, 'Runs and', attempts.size, 'attempts')
