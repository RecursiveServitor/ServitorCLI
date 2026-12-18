// Check the selected TillPair records without invoking a provider or running recorded instructions.
import assert from 'node:assert/strict'
import { createHash } from 'node:crypto'
import { readFileSync } from 'node:fs'

const record = new URL('./live-tillpair-2026-12-18.json', import.meta.url)
const trial = JSON.parse(readFileSync(record, 'utf8'))
const { runs, revisions, correction, reconciliation } = trial
const [baseline, local, shared] = runs
const [original, revised] = revisions
const digest = value => 'sha256:' + createHash('sha256').update(value).digest('hex')
const graph = rev => new Map(rev.contracts.entities.map(entity => [entity.id, entity]))
function pins(rev, direct) {
  const entities = graph(rev)
  const ids = new Set(direct)
  for (const id of ids) {
    for (const other of entities.get(id).depends_on) ids.add(other)
  }
  return [...ids].sort().map(id => ({
    id, revision: entities.get(id).revision, relation: direct.includes(id) ? 'direct' : 'dependency',
  }))
}

assert.deepEqual(runs.map(r => r.id), ['baseline', 'local', 'shared'])
assert.equal(new Set(runs.map(r => r.run)).size, 3)
assert.equal(revisions.length, 2)
for (const [index, rev] of revisions.entries()) {
  assert.equal(rev.spec, 'telos:spec:' + trial.spec_id + ':' + (index + 1))
  assert.equal(rev.subject, digest(rev.approved_text))
  const entities = graph(rev)
  assert.equal(entities.get('settlement').kind, 'system')
  assert.equal(entities.get('settlement').revision, index + 1)
  for (const id of ['cashier-slip', 'bookkeeper-reconciliation']) {
    assert.equal(entities.get(id).kind, 'feature')
    assert.deepEqual(entities.get(id).depends_on, ['settlement'])
  }
  assert.deepEqual(entities.get('lock-up-card').depends_on, [])
}
assert.notEqual(original.approval, revised.approval)
assert.notEqual(original.publication, revised.publication)
for (const run of [local, shared]) {
  assert.equal(run.base, original.spec)
  assert.equal(run.approved_digest, original.subject)
  assert.equal(run.entity, 'cashier-slip')
  assert.deepEqual(run.focus, { spec: original.spec, id: run.entity, kind: 'feature', revision: 1,
    depends_on: [{ id: 'settlement', revision: 1 }], required_by: [] })
  for (const [key, value] of Object.entries(run.focus)) assert.deepEqual(run.history[key], value)
  assert.equal(run.history.operator, graph(original).get(run.entity).operator)
}

const attempts = new Set()
for (const run of runs) {
  const { visits, delivery } = run
  const rev = run === shared ? revised : original
  assert.equal(visits[0].stage, 'interpret')
  assert.equal(visits[0].outcome, run.route[0])
  for (const v of visits) {
    assert(!attempts.has(v.attempt))
    attempts.add(v.attempt)
    assert(v.start <= v.end)
  }
  const reported = visits.filter(v => v.usage === 'reported')
  assert.equal(visits.length - reported.length, run.unknown)
  assert.equal(run.unknown, run === local ? 1 : 0)
  for (const key of ['input', 'cached', 'output'])
    assert.equal(reported.reduce((sum, visit) => sum + visit[key], 0), run.totals[key])
  for (const key of ['spec', 'approval', 'publication']) assert.equal(delivery[key], rev[key])
  assert.equal(delivery.status, 'verified')
  assert.equal(delivery.candidate, digest(delivery.file))
  assert.equal(delivery.verification.spec, rev.spec)
  assert.equal(delivery.verification.candidate, delivery.candidate)
  assert(visits.some(v => v.action === delivery.action && v.outcome === 'verified'))
  const { observations } = delivery.verification
  assert(observations.length > 0)
  assert.equal(observations.length, delivery.coverage.length)
  for (const [index, obs] of observations.entries()) {
    const row = delivery.coverage[index]
    assert.equal(obs.outcome, 'pass')
    assert.equal(row.index, index)
    assert.deepEqual(row.entities, [...obs.entities].sort())
    assert.deepEqual(row.pins, pins(rev, row.entities))
  }
}

assert.deepEqual(local.route, ['work', 'dispatch'])
assert.deepEqual(shared.route, ['ready', 'send'])
assert.match(shared.basis, /bookkeeper/i)
assert.match(shared.basis, /shared settlement/i)
for (const id of ['bookkeeper-reconciliation', 'cashier-slip', 'lock-up-card'])
  assert.deepEqual(graph(original).get(id), graph(revised).get(id))
const { ref, request, pending, before, after } = correction
assert.deepEqual(pending, {spec: original.spec, status: 'incomplete', work: [ref]})
assert.equal(local.delivery.requested_work, ref)
assert.equal(request.kind, 'correction')
assert.equal(request.spec, original.spec)
assert.equal(request.approval, original.approval)
assert(request.quote.length && original.approved_text.includes(request.quote))
assert.deepEqual(request.entities, ['cashier-slip'])
assert.deepEqual(request.pins, pins(original, request.entities))
assert(request.criteria.includes(digest(trial.counter).slice(7)))
assert.equal(before.state, 'open')
assert.equal(after.state, 'accepted')
assert.equal(after.ref, ref)
assert.equal(after.spec_ref, original.spec)
assert.equal(after.acceptance.authority, 'trial:tillpair-review')
assert.deepEqual(after.acceptance.evidence_ids, ['delivery-' + local.delivery.action])
assert.equal(new Set(runs.map(r => r.delivery.action)).size, 3)
assert.equal(local.delivery.artifact_digest, baseline.delivery.artifact_digest)
const { review } = trial
assert.equal(review.subject, revised.subject)
assert.equal(review.decision, revised.approval)
assert.equal(review.spec, original.spec)
assert.equal(review.approval, original.approval)
assert.equal(review.base, 1)
assert.deepEqual(review.focus, shared.focus)
assert.deepEqual(review.work, [ref])
assert(review.deliveries.some(d => d.requested_work === ref))

const {retry, repeated, stopped_at, last_observation, candidate, read_only, attempt_timeout_seconds} = trial.recovery
const stopped = local.visits.find(v => v.launch === retry.attempt)
const fresh = local.visits.find(v => v.launch === repeated.attempt)
assert.equal(stopped.outcome, 'stopped')
assert.equal(stopped.usage, 'missing')
assert(!('input' in stopped) && !('output' in stopped))
assert.equal(stopped.action, local.delivery.action)
assert(stopped_at - last_observation.at >= 300)
assert(stopped.end <= fresh.start)
assert.equal(read_only, true)
assert.equal(attempt_timeout_seconds, null)
assert(retry.retest && retry.available)
assert.equal(repeated.visit, retry.visit)
assert.equal(repeated.previous_attempt, stopped.launch)
assert.equal(candidate, local.delivery.candidate)
for (const key of ['action', 'stage', 'instance']) assert.equal(fresh[key], stopped[key])
assert.equal(fresh.outcome, 'verified')
assert.equal(review.status, 'incomplete')
assert.equal(review.deliveries.find(d => d.requested_work === ref).status, 'incomplete')
assert(local.visits[0].end < shared.visits[0].start)
assert(shared.visits.find(v => v.stage === 'draft').end <= stopped_at)
assert(fresh.end <= after.acceptance.decided_at)
assert(after.acceptance.decided_at <= shared.visits.find(v => v.stage === 'design').start)
assert.equal(reconciliation.work.length, 1)
const [historical] = reconciliation.work
assert.equal(historical.work, ref)
assert.equal(historical.state, 'accepted')
assert.deepEqual(historical.changed_pins, ['settlement'])
assert.equal(historical.applicability, 'recheck')
assert.deepEqual(historical.evidence.map(e => e.id), after.acceptance.evidence_ids)

// The counter copy lacks only the six ASCII bytes at the start of the slip.
assert.equal('CEDAR ' + trial.counter, baseline.delivery.file)
assert.equal(local.delivery.file, baseline.delivery.file)
const sales = [1005, 1005, 201]
const sum = cents => cents.reduce((a, b) => a + b, 0)
const fee = gross => Math.floor((gross + 5) / 10)
const gross = sum(sales)
const money = cents => 'EUR ' + (cents / 100).toFixed(2)
const card = 'LOCK-UP CARD\nReturn the brass key to box 7.\n'
for (const run of runs) {
  const totalFee = run === shared ? fee(gross) : sum(sales.map(fee))
  const net = money(gross - totalFee)
  const { file } = run.delivery
  assert(file.endsWith(card))
  const [slip, accounts, ...extra] = file.slice(0, -card.length).split("CEDAR BOOKKEEPER'S RECONCILIATION")
  assert.equal(extra.length, 0)
  assert(slip.startsWith('CEDAR CASHIER SLIP\n'))
  assert.doesNotMatch(slip, /fee|round|account|%/i)
  assert.deepEqual([...slip.matchAll(/^([ABC])\s+(EUR \d+\.\d{2})$/gm)].map(m => m.slice(1)),
    sales.map((gross, i) => ['ABC'[i], money(gross)]))
  assert.equal(slip.match(/^Net payout:\s+(EUR \d+\.\d{2})$/m)[1], net)
  assert.equal(accounts.match(/^Net payout:\s+(EUR \d+\.\d{2})$/m)[1], net)
  assert.equal(accounts.match(/^Total gross sales:\s+(EUR \d+\.\d{2})$/m)[1], money(gross))
  assert.equal(accounts.match(/^Total fees?:\s+(EUR \d+\.\d{2})$/m)[1], money(totalFee))
  if (run === shared) {
    assert.match(accounts, /10% market fee to the combined gross/)
    assert.match(accounts, /Round the fee once/)
    assert.doesNotMatch(accounts, /Rounded fee|1\.01|0\.20/)
    assert.equal(slip, baseline.delivery.file.split("CEDAR BOOKKEEPER'S RECONCILIATION")[0].replace('19.89', '19.90'))
  }
  assert(!file.includes(run === shared ? '19.89' : '19.90'))
}

assert.equal(reconciliation.base, original.spec)
assert.equal(reconciliation.spec, revised.spec)
const affected = new Map(reconciliation.affected.map(item => [item.id, item.reason]))
assert.equal(affected.get('settlement'), 'changed')
assert.equal(affected.get('cashier-slip'), 'dependency')
assert.equal(affected.get('bookkeeper-reconciliation'), 'dependency')
assert.equal(affected.get('lock-up-card'), 'project')
assert.equal(reconciliation.deliveries.length, 2)
for (const run of [baseline, local]) {
  const prior = reconciliation.deliveries.find(d => d.action === run.delivery.action)
  assert(JSON.parse(shared.plan).rationale.includes(prior.action))
  assert.equal(prior.spec, original.spec)
  assert.equal(prior.candidate, baseline.delivery.candidate)
  assert.equal(prior.coverage.length, run.delivery.coverage.length)
  for (const obs of prior.coverage) {
    const originalRow = run.delivery.coverage[obs.index]
    assert.deepEqual(obs.pins, originalRow.pins)
    const relies = obs.pins.some(p => p.id === 'settlement')
    assert.deepEqual(obs.changed_pins, relies ? ['settlement'] : [])
    assert.equal(obs.applicability, 'recheck')
  }
}
for (const feature of ['cashier-slip', 'bookkeeper-reconciliation']) {
  assert(shared.delivery.coverage.some(c => c.entities.includes(feature) &&
    c.pins.some(pin => pin.id === 'settlement' && pin.revision === 2)))
}
assert.notEqual(baseline.delivery.artifact_digest, shared.delivery.artifact_digest)
console.log('TillPair verified across', runs.length, 'Runs and', attempts.size, 'attempts')
