// Validate the selected receipts offline, without a provider, controller or project.
import assert from 'node:assert/strict'
import { createHash } from 'node:crypto'
import { readFileSync } from 'node:fs'

const record = new URL('./live-gateslip-replay-2026-12-20.json', import.meta.url)
const trial = JSON.parse(readFileSync(record, 'utf8'))
const { project, publication, runs, decisions, contracts, work, verifiers, samples, interruption } = trial
const [original, correction] = runs
const digest = value => 'sha256:' + createHash('sha256').update(value).digest('hex')
const canonical = value => Array.isArray(value) ? value.map(canonical)
  : value && typeof value === 'object'
    ? Object.fromEntries(Object.keys(value).sort().map(k => [k, canonical(value[k])]))
    : value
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
const workDigest = digest(JSON.stringify(canonical(request)))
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
    assert.equal(a.usage_state, a.attempt_id === interruption.attempt ? 'missing' : 'reported')
    assert.ok(a.started_at <= a.ended_at)
  }
  const known = run.attempts.filter(a => a.usage_state === 'reported')
  for (const [unit, totals] of Object.entries(run.balance.units)) {
    assert.equal(totals.unknown, run === correction ? 1 : 0)
    assert.equal(totals.reports, known.length)
    assert.equal(totals.reported, known.reduce((sum, a) => sum + a.metrics[unit], 0))
  }
}
assert.equal(trial.cap, 16)
assert.ok(ledger.size <= trial.cap)

const limit = trial.policy.attempt_timeout_seconds
assert.equal(limit, 75)
assert.equal(trial.check.find(s => s.stage === 'review').attempt_timeout_seconds, limit)
assert.ok(!trial.check.find(s => s.stage === 'restore').attempt_timeout_seconds)
const { review, definition } = trial.selection
assert.equal(correction.delivery.selection, 'supplement')
assert.deepEqual(trial.check.map(s => s.workflow), ['supplement','supplement'])
assert.equal(correction.delivery.revision, trial.selection.revision)
assert.equal(review.recovery.read_only, true)
assert.ok(!('attempt_timeout_seconds' in review.delivery_check))
assert.equal(review.delivery_check.followups, 2)
assert.ok(definition.transitions.some(t => t.from === 'review' &&
  t.name === review.outcomes.incomplete && t.to === 'review'))
const checks = correction.delivery.checks
assert.deepEqual(checks.map(c => c.status), ['incomplete', 'verified'])
assert.match(checks[0].gap, /75s attempt limit/)
assert.ok(!checks[0].verification)
assert.equal(verifiers.length, 2)
const [stopped, fresh] = verifiers
assert.ok(stopped.session && fresh.session)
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
  assert.deepEqual(v.rule, { ...review.delivery_check, attempt_timeout_seconds: limit, work_digest: workDigest })
  assert.equal(v.candidate, candidate)
  assert.equal(checks[i].candidate, candidate)
  assert.equal(v.requested_work, work.ref)
  assert.equal(checks[i].requested_work, work.ref)
  assert.deepEqual(v.pins, request.pins)
  for (const [key, value] of Object.entries(publication)) assert.equal(v[key], value)
}
const first = ledger.get(stopped.attempt)
const second = ledger.get(fresh.attempt)
assert.equal(interruption.attempt, stopped.attempt)
assert.equal(interruption.checkpoint.attempt_id, stopped.attempt)
assert.ok(interruption.checkpoint.session_recorded)
assert.equal(interruption.checkpoint.ended_at, null)
assert.ok(interruption.stream_bytes > 0)
assert.deepEqual(interruption.files, ['result absent', 'usage absent'])
assert.ok(interruption.processes.some(([state, name]) => state.startsWith('T') && name === 'codex'))
assert.equal(stopped.result, null)
assert.equal(stopped.reported, null)
assert.equal(stopped.returned, null)
assert.equal(first.usage_state, 'missing')
assert.ok(first.started_at <= interruption.stalled && interruption.stalled < first.ended_at)
assert.ok(first.ended_at - first.started_at >= limit)
assert.ok(second.started_at >= first.ended_at)
assert.ok(second.started_at <= fresh.returned && fresh.returned <= second.ended_at)
assert.deepEqual(second.metrics, fresh.reported)
assert.equal(fresh.result, 'verified')
assert.equal(digest(fresh.verification_body), fresh.verification)
const verified = JSON.parse(fresh.verification_body)
assert.equal(verified.requested_work, work.ref)
assert.equal(verified.work_digest, workDigest)
assert.equal(verified.candidate, candidate)
assert.equal(verified.spec, publication.spec)
assert.ok(verified.observations.every(o => o.outcome === 'pass'))
assert.deepEqual(new Set(verified.observations.flatMap(o => o.obligations)), new Set(fresh.rule.obligations))
assert.equal(checks[1].verification, fresh.verification)
const [held, expired, repeat] = samples
assert.ok(held.time >= interruption.stalled && held.time < first.ended_at)
assert.equal(held.adapter_present, true)
assert.equal(held.pending, 1)
assert.equal(held.status, 'incomplete')
assert.deepEqual(held.checks, [])
assert.ok(first.ended_at <= expired.time && expired.time < second.started_at)
assert.equal(expired.adapter_present, false)
assert.equal(expired.pending, 0)
assert.equal(expired.status, 'incomplete')
assert.ok(second.started_at <= repeat.time && repeat.time < second.ended_at)
assert.equal(repeat.adapter_present, false)
assert.equal(repeat.status, 'incomplete')
assert.deepEqual(repeat.checks, ['incomplete'])
assert.equal(repeat.pending, 1)
assert.ok(interruption.after_expiry.at >= first.ended_at)
assert.equal(interruption.after_expiry.remaining, 0)
assert.deepEqual(first.metrics, {})
assert.deepEqual(expired.attempts.map(a => [a.usage_state, a.exit_status]), [['missing', 124]])
assert.deepEqual(repeat.attempts.map(a => a.usage_state), ['missing', 'pending'])
assert.deepEqual(trial.events.filter(e => ['launch_dispatched', 'verification_missing', 'executor_result'].includes(e.event))
  .map(e => [e.action, e.event]), [
    [stopped.action, 'launch_dispatched'], [stopped.action, 'verification_missing'],
    [fresh.action, 'launch_dispatched'], [fresh.action, 'executor_result'],
  ])
console.log("GateSlip replay passed.", ledger.size, "attempts, one unknown usage report, repeat after", second.started_at - first.ended_at, "seconds.")
