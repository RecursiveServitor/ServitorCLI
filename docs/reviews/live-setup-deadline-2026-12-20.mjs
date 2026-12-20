import { readFileSync } from 'node:fs'
import assert from 'node:assert/strict'
import { trial as fixture, candidate, commit } from './live-payout-2026-12-20.mjs'

const read = file => JSON.parse(readFileSync(new URL(file, import.meta.url)))
const previous = read('./live-payout-coordinated-2026-12-20.json')
const { run, setup, attempts, balance, checks, commit: effect, git, acceptance, covered_by, status } =
  read('./live-setup-deadline-2026-12-20.json')
assert.deepEqual(setup.applied, setup.bound)
const { read_only_deadline, authorization_id, requested_work, approval, spec } = setup.bound
assert.deepEqual(read_only_deadline, { attempt_timeout_seconds: 60, timeout_retries: 1 })
assert.equal(authorization_id, run)
assert.equal(setup.retries, 1)
assert.equal(setup.outcome, 'ready')
assert.deepEqual(setup.selections, ['implementation'])
assert.deepEqual(setup.events.filter(e => ['launch_dispatched', 'timeout_retry', 'executor_result',
  'transition_receipt'].includes(e)), ['launch_dispatched', 'timeout_retry', 'launch_dispatched',
  'executor_result', 'transition_receipt'])

assert.deepEqual(attempts.map(a => a.visit), ['interpret', 'design', 'design', 'collect', 'review', 'implement', 'review'])
const [, expired, retry] = attempts
assert.ok(setup.held.ready && setup.held.at >= expired.started_at && setup.held.at < expired.ended_at)
assert.match(setup.held.digest, /^[0-9a-f]{64}$/)
assert.equal(expired.exit_status, 124)
assert.equal(expired.timed_out_after_seconds, read_only_deadline.attempt_timeout_seconds)
assert.equal(expired.attempt_id, setup.previous.attempt_id)
assert.equal(expired.launch_id, setup.previous.launch_id)
assert.equal(expired.queue, setup.previous.queue_id)
assert.equal(setup.previous.failure.timed_out_after_seconds, expired.timed_out_after_seconds)
assert.equal(setup.previous.result.outcome, 'executor_error')
assert.equal(retry.launch_id, setup.launch)
assert.notEqual(retry.queue, expired.queue)
assert.equal(retry.session_mode, 'fresh')
assert.equal(retry.source_attempt_id, null)
assert.ok(retry.started_at >= expired.ended_at)
for (const key of ['launch_id', 'attempt_id']) assert.equal(new Set(attempts.map(a => a[key])).size, attempts.length)
for (const a of attempts) {
  assert.equal(a.authorization_id, run)
  assert.equal(a.provider, a.visit === 'design' ? 'trial-sol' : 'codex-sol-medium')
  if (a !== expired) assert.equal(a.exit_status, 0)
  assert.equal(a.usage_state, 'reported')
}
assert.equal(balance.attempts, attempts.length)
assert.equal(balance.pending, 0)
for (const [unit, totals] of Object.entries(balance.units)) {
  assert.equal(totals.unknown, 0)
  assert.equal(totals.reports, attempts.length)
  assert.equal(totals.reported, attempts.reduce((n, a) => n + a.metrics[unit], 0))
}

const manifest = JSON.parse(git.specification.files['specification.json'])
const specification = { ref: 'telos:spec:' + manifest.spec_id + ':' + manifest.revision,
  digest: manifest.digest, commit: commit(git.specification) }
assert.equal(spec, specification.ref)
const failed = { service: commit(previous.git.faultyService), client: commit(fixture.git.changedClient) }
const fixed = { service: commit(git.service), client: commit(git.client) }
for (const name of ['client', 'service']) {
  assert.deepEqual(git[name].files, fixture.git[name].files)
  assert.deepEqual(git[name].commit.match(/^parent .*$/gm), ['parent ' + failed[name]])
  assert.equal(effect.receipt.commits[name].commit, fixed[name])
  assert.equal(effect.receipt.commits[name].parent, failed[name])
}
assert.equal(checks.length, 2)
for (const [i, check] of checks.entries()) {
  assert.equal(check.approval, approval)
  assert.equal(check.requested_work, requested_work)
  assert.deepEqual(check.snapshot, { specification, repositories: i ? fixed : failed })
  assert.equal(check.candidate, candidate(check.snapshot))
  assert.equal(check.status, i ? 'verified' : 'repair')
  assert.equal(check.action, attempts[i ? 6 : 4].launch_id)
  assert.equal(check.reused, undefined)
  assert.deepEqual(check.observations.flatMap(o => o.obligations).sort(), ['client', 'integration', 'service'])
  assert.ok(check.observations.every(o => o.outcome === (i ? 'pass' : 'fail')))
}
assert.equal(effect.receipt.review, checks[0].action)
assert.equal(effect.receipt.proposal, attempts[5].launch_id)
assert.equal(effect.receipt.release, checks[1].candidate)
assert.equal(effect.id, checks[1].basis)
assert.equal(requested_work, 'telos:work:' + acceptance.work_id + ':' + acceptance.work_revision)
assert.deepEqual(acceptance.evidence_ids, [covered_by.evidence])
assert.equal(covered_by.action, checks[1].action)
assert.equal(covered_by.candidate, checks[1].candidate)
assert.equal(status, 'verified')
console.log('Setup timed out once. Fresh retry preserved Work, approval and Run. All usage accounted for.')
