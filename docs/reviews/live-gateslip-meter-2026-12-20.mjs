// Offline comparison of selected receipts from the GateSlip budget trial.
import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { createHash } from 'node:crypto'

const file = new URL('./live-gateslip-meter-2026-12-20.json', import.meta.url)
const trial = JSON.parse(readFileSync(file, 'utf8'))
const { initial, run, correction, cap, work, publication, project, checks, checkpoints } = trial
const digest = value => 'sha256:' + createHash('sha256').update(value).digest('hex')
const canonical = value => Array.isArray(value) ? value.map(canonical)
  : value && typeof value === 'object'
    ? Object.fromEntries(Object.keys(value).sort().map(key => [key, canonical(value[key])]))
    : value
const request = work.work_request
const workDigest = digest(JSON.stringify(canonical(request)))
const expected = `LANTERN NIGHT\nGate: West\nFree: ${20 - 13}\n`
const candidate = digest(expected)
assert.equal(trial.baseline, expected)
assert.equal(trial.candidate, expected)
assert.equal(trial.damaged, expected.replace('Free: 7', 'Free: 8'))
assert.equal(trial.after, trial.damaged)
assert.equal(project.current_revision, 1)
assert.equal(publication.spec, `telos:spec:${project.spec_id}:1`)
assert.equal(trial.approval.subject, digest(trial.approved))
assert.equal(trial.approval.choice, 'approve')
assert.equal(request.spec, publication.spec)
assert.equal(request.approval, publication.approval)
assert.equal(request.kind, 'correction')
assert.equal(work.state, 'open')
assert.deepEqual(request.pins, [
  { id: 'admission-slip', revision: 1, relation: 'direct' },
  { id: 'capacity', revision: 1, relation: 'dependency' },
])
assert.equal(initial.delivery.deliverable.ref, candidate)
assert.equal(initial.delivery.status, 'verified')
assert.equal(initial.delivery.authorization_id, initial.id)
assert.notEqual(initial.id, run)
assert.equal(trial.delivery.authorization_id, run)
assert.equal(trial.delivery.requested_work, work.ref)
const entries = [...initial.attempts, ...correction].filter(a => a.attempt_id)
assert.equal(new Set(entries.map(a => a.attempt_id)).size, entries.length)
assert.equal(cap, 16)
assert.ok(entries.length <= cap)
const attempts = correction.filter(a => a.attempt_id)
const byID = new Map(attempts.map(a => [a.attempt_id, a]))
const phase = name => {
  const snapshot = checkpoints.find(s => s.phase === name)
  assert.ok(snapshot, name)
  assert.equal(snapshot.balance.mode, 'measured')
  assert.equal(snapshot.balance.grant.access, 'metered')
  assert.equal(snapshot.balance.attempts, snapshot.launches.filter(l => l.attempt_id).length)
  return snapshot
}
const ids = snapshot => snapshot.launches.map(l => l.attempt_id).filter(Boolean)
const [first] = checks
const interrupted = byID.get(first.attempt)
assert.equal(interrupted.usage_state, 'reconciled')
assert.deepEqual(interrupted.metrics, first.usage)
assert.equal(interrupted.metrics.review_starts, 1)
assert.ok(interrupted.metrics.output_tokens > 0)

const held = phase('withheld')
assert.equal(held.balance.pending, 1)
assert.equal(held.launches.at(-1).attempt_id, first.attempt)
assert.equal(held.launches.at(-1).usage_state, 'pending')
assert.deepEqual(held.workflow.checks, [])
assert.ok(first.returned <= held.at && held.at < interrupted.ended_at)

const unknown = phase('unknown')
const raised = phase('raised')
const restarted = phase('restart-check')
const reconciled = phase('reconciled')
const resumed = phase('resumed')
const pendingLaunch = unknown.action.launch
for (const snapshot of [unknown, raised, restarted, reconciled]) {
  assert.deepEqual(ids(snapshot), ids(held))
  assert.equal(snapshot.balance.pending, 0)
  assert.equal(snapshot.action.launch, pendingLaunch)
  assert.equal(snapshot.action.entry, unknown.action.entry)
  assert.equal(snapshot.action.state, 'admission_wait')
  assert.equal(snapshot.launches.at(-1).attempt_id, null)
  assert.deepEqual(snapshot.workflow.checks, ['incomplete'])
}
assert.ok(unknown.action.entry)
assert.equal(unknown.balance.units.output_tokens.allocated, 16000)
assert.equal(raised.balance.units.output_tokens.allocated, 17000)
assert.equal(restarted.balance.units.output_tokens.allocated, 17000)
for (const snapshot of [unknown, raised, restarted]) {
  for (const [unit, counter] of Object.entries(snapshot.balance.units)) {
    assert.equal(counter.unknown, 1)
    assert.equal(counter.remaining, null)
    assert.ok(snapshot.action.blocker.includes('run_unknown ' + unit))
  }
  assert.equal(snapshot.launches.at(-2).usage_state, 'missing')
  assert.equal(snapshot.launches.at(-2).exit_status, 124)
}
assert.equal(reconciled.balance.reconciled, 1)
assert.equal(reconciled.launches.at(-2).usage_state, 'reconciled')
assert.equal(reconciled.balance.units.review_starts.remaining, 0)
assert.match(reconciled.action.blocker, /exhausted review_starts/)
assert.doesNotMatch(reconciled.action.blocker, /run_unknown/)
for (const [unit, counter] of Object.entries(reconciled.balance.units)) {
  assert.equal(counter.unknown, 0)
  assert.equal(counter.reported, restarted.balance.units[unit].reported + first.usage[unit])
  assert.equal(counter.remaining, counter.allocated - counter.reported)
}
assert.equal(resumed.balance.units.review_starts.allocated, 3)
assert.equal(resumed.balance.revision, 3)
assert.equal(resumed.action.launch, pendingLaunch)
assert.equal(resumed.balance.pending, 1)
assert.equal(resumed.launches.at(-1).attempt_id, checks[1].attempt)
assert.equal(byID.get(checks[1].attempt).launch_id, pendingLaunch)
assert.ok(resumed.at >= reconciled.at)
assert.deepEqual(trial.events.filter(e => e.action === pendingLaunch && e.event.startsWith('admission_'))
  .map(e => e.event), ['admission_suspended', 'admission_changed', 'admission_resuming'])

const last = phase('final-retry')
assert.deepEqual(last.workflow.checks, ['incomplete', 'incomplete'])
assert.equal(last.launches.at(-1).attempt_id, checks[2].attempt)
const exhausted = phase('exhausted')
assert.equal(exhausted.workflow.state, 'unresolved')
assert.notEqual(exhausted.workflow.status, 'verified')
assert.deepEqual(exhausted.workflow.checks, ['incomplete', 'incomplete', 'unresolved'])
assert.equal(exhausted.balance.pending, 0)
assert.equal(exhausted.balance.units.review_starts.reported, 3)
assert.equal(exhausted.balance.units.review_starts.remaining, 0)
assert.deepEqual(ids(last), ids(exhausted))
const original = trial.delivery.previous ?? trial.delivery
assert.equal(original.instance, exhausted.workflow.instance)
assert.equal(original.requested_work, work.ref)
const visits = checks.filter(c => byID.get(c.attempt).instance === original.instance)
assert.equal(visits.length, 3)
assert.equal(visits.length, first.policy.followups + 1)
assert.equal(new Set(visits.map(v => v.session)).size, visits.length)
assert.deepEqual(original.checks.map(c => c.status), exhausted.workflow.checks)
for (const [i, v] of visits.entries()) {
  const a = byID.get(v.attempt)
  const receipt = original.checks[i]
  assert.equal(v.mode, 'fresh')
  assert.ok(v.session)
  assert.equal(v.source, null)
  assert.equal(v.requested_work, work.ref)
  assert.equal(v.spec, publication.spec)
  assert.equal(v.approval, publication.approval)
  assert.equal(v.publication, publication.publication)
  assert.equal(v.candidate, candidate)
  assert.equal(v.policy.work_digest, workDigest)
  assert.deepEqual(v.policy, first.policy)
  assert.equal(v.policy.attempt_timeout_seconds, 100)
  assert.equal(a.exit_status, 124)
  assert.ok(a.ended_at - a.started_at >= 100)
  if (i) assert.ok(a.started_at >= byID.get(visits[i-1].attempt).ended_at)
  assert.equal(receipt.action, a.launch_id)
  assert.equal(receipt.requested_work, work.ref)
  assert.equal(receipt.candidate, candidate)
  assert.equal(receipt.approval, publication.approval)
  assert.ok(!receipt.verification)
  assert.match(receipt.gap, /100s attempt limit/)
  assert.deepEqual(a.metrics, v.usage)
  assert.equal(v.usage.review_starts, 1)
  assert.ok(v.held && v.returned >= a.started_at && v.returned < a.ended_at)
}

assert.equal(trial.restart.drained, 'drained')
assert.equal(trial.restart.controller_changed, true)
assert.deepEqual(trial.reconciliation, { attempt: first.attempt, metrics: first.usage })
assert.deepEqual(trial.changes.slice(0, 2).map(c => [c.authorization_id, c.revision, c.allocations]), [
  [run, 2, [{resource:'subscription', unit:'output_tokens', amount:1000}]],
  [run, 3, [{resource:'subscription', unit:'review_starts', amount:2}]],
])
assert.equal(original.revision, trial.workflow.revision)
assert.equal(trial.workflow.states.verify.recovery.read_only, true)
assert.deepEqual(first.policy, {...trial.workflow.states.verify.delivery_check,
  attempt_timeout_seconds: 100, work_digest: workDigest})
assert.ok(!('attempt_timeout_seconds' in trial.workflow.states.verify.delivery_check))
assert.equal(trial.check.stages.find(s => s.stage === 'verify').attempt_timeout_seconds, 100)
assert.deepEqual(trial.workflow.def.transitions.filter(t => t.from === 'verify' &&
  ['repeat', 'stop'].includes(t.name)).map(t => [t.name,t.to]), [['repeat','verify'],['stop','unresolved']])
for (const snapshot of [exhausted, {balance:trial.balance, launches:correction}]) {
  const started = ids(snapshot).map(id => byID.get(id))
  assert.equal(snapshot.balance.pending, 0)
  assert.equal(snapshot.balance.reconciled, 1)
  for (const [unit, counter] of Object.entries(snapshot.balance.units)) {
    assert.equal(counter.unknown, 0)
    assert.equal(counter.reports, started.length)
    assert.equal(counter.reported, started.reduce((n, a) => n + a.metrics[unit], 0))
    assert.equal(counter.remaining, Math.max(0, counter.allocated - counter.reported))
  }
}

assert.equal(exhausted.action.state, 'admission_wait')
assert.equal(exhausted.action.visit, 'assess')
assert.match(exhausted.action.blocker, /exhausted review_starts/)
assert.equal(exhausted.launches.at(-1).attempt_id, null)
assert.equal(exhausted.balance.units.output_tokens.remaining, 5794)
const recovery = phase('recovery')
assert.equal(recovery.balance.units.review_starts.allocated, 4)
assert.equal(recovery.action.launch, exhausted.action.launch)
assert.equal(recovery.action.state, 'running')
assert.equal(recovery.balance.pending, 1)
assert.equal(recovery.balance.attempts, exhausted.balance.attempts + 1)
assert.equal(byID.get(recovery.launches.at(-1).attempt_id).stage, 'assess')
assert.equal(trial.observer.authorization_id, run)
assert.equal(trial.observer.id, exhausted.action.instance)
assert.equal(trial.observer.approval, publication.approval)
assert.equal(trial.observer.requested_work, work.ref)
assert.equal(trial.observer.previous, original.instance)
assert.deepEqual(trial.observer.evidence, original)
assert.ok(visits.every(v => v.provider_outcome === 'verified' && v.verification))

const {request: saved, visit, admission, outcome, rationale} = trial.assessment
assert.deepEqual(saved, visit)
assert.equal(visit.launch_id, recovery.action.launch)
assert.equal(visit.run.authorization_id, run)
assert.equal(admission.attempt, recovery.launches.at(-1).attempt_id)
assert.equal(admission.authorization_revision, recovery.balance.revision)
assert.equal(admission.metrics.review_starts, 0)
assert.equal(trial.changes.at(-1).revision, admission.authorization_revision)
assert.equal(trial.balance.revision, admission.authorization_revision)
assert.equal(trial.balance.units.review_starts.remaining, 1)
assert.equal(trial.delivery.state, 'unresolved')
assert.equal(trial.delivery.status, 'incomplete')
assert.equal(outcome, 'rest')
assert.match(rationale, /zero remaining review starts/)

// These are historical receipts. Confirm the discrepancy, independently of
// the controller version used to read the file.
assert.equal(visit.run.revision, exhausted.balance.revision)
assert.deepEqual(visit.run.counter, exhausted.balance.units.review_starts)
assert.equal(visit.run.counter.remaining, 0)
assert.ok(visit.run.revision < admission.authorization_revision)
console.log(`Verified ${entries.length} attempts and ${visits.length} timeouts. Reproduced stale budget in saved assessment: revision ${visit.run.revision} in prompt, ${admission.authorization_revision} at admission.`)
