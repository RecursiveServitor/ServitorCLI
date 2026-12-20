// First validate the shared Git objects, approval, candidate IDs and both client programs.
import './live-payout-2026-12-20.mjs'
import assert from 'node:assert/strict'
import { createHash } from 'node:crypto'
import { readFileSync } from 'node:fs'

const load = name => JSON.parse(readFileSync(new URL(name, import.meta.url)))
const fixture = load('./live-payout-2026-12-20.json')
const trial = load('./live-payout-selective-2026-12-20.json')
const { work, reviews, delivery, rejection, acceptance, evidence, attempts, resource, balance } = trial
const { spec, approval } = fixture.publication
const canonical = JSON.stringify(work.work_request, (k, v) =>
  v && typeof v === 'object' && !Array.isArray(v)
    ? Object.fromEntries(Object.keys(v).sort().map(key => [key, v[key]])) : v)
const digest = 'sha256:' + createHash('sha256').update(canonical).digest('hex')
assert.equal(work.work_request.approval, approval)
assert.equal(work.work_request.spec, spec)
assert.deepEqual(work.work_request.pins, [{ id: 'payout', revision: 1, relation: 'direct' }])
const scopes = { service: ['service'], selection: ['client'], format: ['client'], integration: ['service', 'client'] }
const rule = trial.policy.delivery_check
assert.deepEqual(rule.selective_reverification, scopes)
assert.deepEqual(rule.obligations, Object.keys(scopes))
assert.deepEqual(rule.joint_obligations, ['integration'])
assert.equal(rule.contract_coverage, 'complete')
assert.equal(reviews.length, 2)
const [first, second] = reviews
const faulty = { candidate: fixture.changedCandidate, snapshot: fixture.snapshotAfter }
const fixed = fixture.sandbox.after
const changes = { client: fixed.snapshot.repositories.client }
assert.deepEqual({ ...faulty.snapshot.repositories, ...changes }, fixed.snapshot.repositories)
assert.deepEqual(faulty.snapshot.specification, fixed.snapshot.specification)

// Derive the carry-forward set from the first report and the changed Git inputs.
const observations = first.raw.observations.map(({ outcome, obligations: [id] }, index) => {
  const repositories = [...scopes[id]].sort()
  const valid = outcome === 'pass' && !repositories.some(name => name in changes)
  return { index, repositories, outcome, applicability: valid ? 'unchanged' : 'recheck' }
})
assert.deepEqual(trial.afterChange, { applicability: 'recheck', changed: changes, unavailable: [], observations })
const eligible = observations.filter(o => o.applicability === 'unchanged')
assert.equal(eligible.length, 1)
const source_index = eligible[0].index
const observation = first.raw.observations[source_index]
assert.deepEqual(observation.obligations, ['service'])
const source = { action: first.receipt.action, candidate: faulty.candidate, source_index }
assert.deepEqual(first.reusable, {})
assert.deepEqual(second.reusable, { service: { source, observation } })
assert.deepEqual(first.required_obligations, rule.obligations)
assert.deepEqual(second.required_obligations, ['selection', 'format', 'integration'])
const reused = [{ ...source, index: second.raw.observations.length }]

for (const [i, { required_obligations, raw, receipt }] of reviews.entries()) {
  const { candidate, snapshot } = [faulty, fixed][i]
  const status = ['repair', 'verified'][i]
  assert.equal(receipt.status, status)
  assert.equal(receipt.action, attempts[3 + i * 2].launch_id)
  assert.equal(receipt.basis, attempts[2 + i * 2].launch_id)
  assert.equal(receipt.approval, approval)
  assert.equal(receipt.requested_work, work.ref)
  assert.equal(receipt.spec, spec)
  assert.equal(receipt.candidate, candidate)
  assert.deepEqual(receipt.snapshot, snapshot)
  assert.deepEqual(raw, { version: 1, spec, candidate, requested_work: work.ref, work_digest: digest,
    observations: raw.observations })
  const ids = raw.observations.map(o => o.obligations[0])
  assert.deepEqual(ids.sort(), [...required_obligations].sort())
  const combined = i ? { ...raw, observations: [...raw.observations, observation], reused } : raw
  assert.deepEqual(receipt.verification, combined)
  assert.deepEqual(receipt.reused, combined.reused)
  assert.deepEqual(receipt.obligations, rule.obligations)
  assert.equal(receipt.observations.length, 4)
  for (const [index, o] of combined.observations.entries()) {
    const { detail, obligations, entities, outcome } = o
    const [id] = obligations
    assert.deepEqual(obligations, [id])
    assert.equal(o.reused, undefined)
    assert.deepEqual(entities, ['payout'])
    assert.equal(outcome, !i && ['selection', 'integration'].includes(id) ? 'fail' : 'pass')
    assert.deepEqual([...o.repositories].sort(), [...scopes[id]].sort())
    assert.deepEqual(receipt.repository_scope[index], { index, repositories: [...scopes[id]].sort() })
    assert.deepEqual(receipt.observations[index], { index, detail, obligations, outcome })
    assert.deepEqual(receipt.coverage[index], { index, entities, obligations, pins: work.work_request.pins })
    if (id === 'integration') assert.ok(detail.includes(i ? 'EUR 19.90' : 'EUR 19.89'))
  }
}

assert.notEqual(rejection.code, 0)
assert.match(rejection.message, /verified result/)
assert.equal(rejection.evidenceBytes, 0)
assert.equal(delivery.status, 'verified')
assert.equal(delivery.state, 'delivered')
assert.equal(work.state, 'accepted')
assert.equal(work.ref, ['telos', 'work', acceptance.work_id, acceptance.work_revision].join(':'))
assert.deepEqual(acceptance.evidence_ids, [evidence.id])
assert.equal(evidence.ref, second.receipt.action)
assert.equal(evidence.work_id, acceptance.work_id)
assert.equal(evidence.work_revision, acceptance.work_revision)
assert.deepEqual(evidence.note, { ...fixed, spec, requested_work: work.ref, instance: delivery.instance,
  action: second.receipt.action, repository_scope: second.receipt.repository_scope, reused })

assert.deepEqual(attempts.map(a => a.stage), ['interpret', 'design', 'collect', 'review', 'collect', 'review'])
assert.deepEqual(attempts.map(a => a.outcome), ['work', 'ready', 'submitted', 'repair', 'submitted', 'verified'])
for (const key of ['launch_id', 'attempt_id']) assert.equal(new Set(attempts.map(a => a[key])).size, 6)
assert.ok(attempts.every(a => a.provider === fixture.provider && a.usage_state === 'reported' && a.exit_status === 0))
assert.equal(balance.attempts, attempts.length)
assert.equal(balance.pending, 0)
assert.equal(resource.after.attempts - resource.before.attempts, attempts.length)
assert.equal(resource.after.unknown, 0)
assert.equal(resource.after.pending, 0)
for (const [unit, totals] of Object.entries(balance.units)) {
  assert.equal(totals.unknown, 0)
  assert.equal(totals.reports, attempts.length)
  assert.equal(totals.reported, attempts.reduce((sum, a) => sum + a.metrics[unit], 0))
}
console.log('Selective repair accepted three fresh findings and the original service pass in one Work.')
