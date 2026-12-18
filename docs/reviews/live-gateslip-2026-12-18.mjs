// Offline comparison of selected GateSlip receipts. No provider or project checkout required.
import assert from 'node:assert/strict'
import { createHash } from 'node:crypto'
import { readFileSync } from 'node:fs'

const record = new URL('./live-gateslip-2026-12-18.json', import.meta.url)
const trial = JSON.parse(readFileSync(record, 'utf8'))
const { project, publication, runs, decisions, contracts, work, verifiers, samples } = trial
const [original, correction] = runs
const digest = value => 'sha256:' + createHash('sha256').update(value).digest('hex')
const expected = `LANTERN NIGHT\nGate: West\nFree: ${20 - 13}\n`
const candidate = digest(expected)
assert.equal(Buffer.byteLength(expected), 33)
assert.equal(trial.baseline, expected)
assert.equal(trial.damaged, expected.replace('Free: 7', 'Free: 8'))
assert.equal(trial.after, trial.damaged)
assert.equal(trial.recovered, expected)
assert.equal(project.current_revision, 1)
assert.equal(publication.spec, `telos:spec:${project.spec_id}:1`)
assert.deepEqual(decisions.map(d => d.choice), ['reconsider', 'approve'])
assert.equal(decisions[1].subject, digest(trial.approved))
assert.equal(decisions[1].id, publication.approval)
assert.equal(contracts.spec, publication.spec)
const feature = contracts.entities.find(e => e.id === 'volunteer-slip')
const system = contracts.entities.find(e => e.id === 'capacity')
assert.equal(feature.kind, 'feature')
assert.equal(system.kind, 'system')
assert.deepEqual(feature.depends_on, [{ id: system.id, revision: system.revision }])
const request = work.work_request
assert.equal(request.kind, 'correction')
assert.equal(request.approval, publication.approval)
assert.equal(request.spec, publication.spec)
assert.ok(request.quote && trial.approved.includes(request.quote))
assert.deepEqual(request.entities, [feature.id])
assert.deepEqual(request.pins, [
  { id: system.id, revision: system.revision, relation: 'dependency' },
  { id: feature.id, revision: feature.revision, relation: 'direct' },
])
assert.equal(work.state, 'open')
assert.equal(correction.delivery.requested_work, work.ref)
assert.equal(correction.brief.entity, feature.id)
assert.notEqual(original.id, correction.id)
const ledger = new Map()
for (const run of runs) {
  assert.equal(run.delivery.status, 'verified')
  assert.equal(run.delivery.deliverable.ref, candidate)
  assert.equal(run.balance.pending, 0)
  assert.equal(run.balance.attempts, run.attempts.length)
  for (const a of run.attempts) {
    assert.ok(!ledger.has(a.attempt_id))
    ledger.set(a.attempt_id, a)
    assert.equal(a.usage_state, 'reported')
    assert.ok(a.started_at <= a.ended_at)
  }
  for (const [unit, totals] of Object.entries(run.balance.units)) {
    assert.equal(totals.unknown, 0)
    assert.equal(totals.reports, run.attempts.length)
    assert.equal(totals.reported, run.attempts.reduce((sum, a) => sum + a.metrics[unit], 0))
  }
}

const limit = trial.policy.attempt_timeout_seconds
assert.equal(limit, 75)
assert.equal(trial.check.find(s => s.stage === 'verify').attempt_timeout_seconds, limit)
assert.ok(!trial.check.find(s => s.stage === 'produce').attempt_timeout_seconds)
const { verify, definition } = trial.selection
assert.equal(correction.delivery.revision, trial.selection.revision)
assert.equal(verify.recovery.read_only, true)
assert.ok(!('attempt_timeout_seconds' in verify.delivery_check))
assert.equal(verify.delivery_check.followups, 2)
assert.ok(definition.transitions.some(t => t.from === 'verify' &&
  t.name === verify.outcomes.incomplete && t.to === 'verify'))
const checks = correction.delivery.checks
assert.deepEqual(checks.map(c => c.status), ['incomplete', 'verified'])
assert.match(checks[0].gap, /75s attempt limit/)
assert.ok(!checks[0].verification)
assert.equal(verifiers.length, 2)
const [stopped, fresh] = verifiers
assert.notEqual(stopped.session, fresh.session)
assert.notEqual(stopped.attempt, fresh.attempt)
assert.equal(stopped.initial_digest, fresh.initial_digest)
assert.equal(stopped.policy_digest, fresh.policy_digest)
assert.equal(fresh.mode, 'fresh')
assert.equal(fresh.source, null)
for (const [i, v] of verifiers.entries()) {
  const attempt = ledger.get(v.attempt)
  assert.ok(correction.attempts.includes(attempt))
  assert.equal(attempt.launch_id, checks[i].action)
  assert.equal(attempt.exit_status, i ? 0 : 124)
  assert.equal(attempt.outcome, checks[i].status)
  assert.deepEqual(attempt.metrics, v.reported)
  assert.ok(attempt.started_at <= v.returned && v.returned <= attempt.ended_at)
  assert.deepEqual(v.rule, { ...verify.delivery_check, attempt_timeout_seconds: limit })
  assert.equal(v.candidate, candidate)
  assert.equal(checks[i].candidate, candidate)
  assert.equal(v.requested_work, work.ref)
  assert.equal(checks[i].requested_work, work.ref)
  assert.deepEqual(v.pins, request.pins)
  for (const [key, value] of Object.entries(publication)) assert.equal(v[key], value)
  assert.equal(v.result, 'verified')
  assert.ok(v.observations.every(o => o.outcome === 'pass'))
  assert.deepEqual(new Set(v.observations.flatMap(o => o.obligations)), new Set(v.rule.obligations))
}
assert.notEqual(stopped.verification, fresh.verification)
assert.equal(checks[1].verification, fresh.verification)
const first = ledger.get(stopped.attempt)
const second = ledger.get(fresh.attempt)
assert.ok(first.ended_at - first.started_at >= limit)
assert.ok(second.started_at >= first.ended_at)
const [held, expired, repeat] = samples
assert.ok(held.time >= stopped.returned && held.time < first.ended_at)
assert.equal(held.adapter_present, true)
assert.equal(held.pending, 1)
assert.equal(held.status, 'incomplete')
assert.deepEqual(held.checks, [])
assert.ok(first.ended_at <= expired.time && expired.time < second.started_at)
assert.equal(expired.adapter_present, false)
assert.equal(expired.pending, 0)
assert.equal(expired.status, 'incomplete')
assert.deepEqual(expired.checks, [])
assert.ok(second.started_at <= repeat.time && repeat.time < second.ended_at)
assert.equal(repeat.adapter_present, false)
assert.equal(repeat.status, 'incomplete')
assert.deepEqual(repeat.checks, ['incomplete'])
assert.equal(repeat.pending, 1)
assert.equal(repeat.status, 'incomplete')
console.log(`GateSlip passed. ${ledger.size} attempts, repeat after ${second.started_at - first.ended_at}s, ${expected.length} bytes.`)
