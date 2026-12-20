// Replay the saved Git identities and compare Servitor receipts. No provider or checkout required.
import assert from 'node:assert/strict'
import { createHash } from 'node:crypto'
import { readFileSync } from 'node:fs'

const trial = JSON.parse(readFileSync(new URL('./live-payout-2026-12-20.json', import.meta.url)))
const { git, runs, publication, approval, work, acceptance, sandbox } = trial
const sha256 = value => createHash('sha256').update(value).digest('hex')
const canonical = value => JSON.stringify(value, (k, v) =>
  v && typeof v === 'object' && !Array.isArray(v)
    ? Object.fromEntries(Object.keys(v).sort().map(key => [key, v[key]])) : v)

function oid(kind, body) {
  return createHash('sha1').update(`${kind} ${Buffer.byteLength(body)}\0`).update(body).digest('hex')
}

// The fixture consists of regular files, with one subdirectory in the Specification.
function tree(files) {
  const entries = new Map()
  for (const [path, body] of Object.entries(files)) {
    const [name, child] = path.split('/')
    if (!child) entries.set(name, body)
    else {
      if (!entries.has(name)) entries.set(name, {})
      entries.get(name)[child] = body
    }
  }
  const bytes = []
  for (const name of [...entries.keys()].sort()) {
    const value = entries.get(name)
    const dir = typeof value !== 'string'
    bytes.push(Buffer.from((dir ? '40000 ' : '100644 ') + name + '\0'),
      Buffer.from(dir ? tree(value) : oid('blob', value), 'hex'))
  }
  return oid('tree', Buffer.concat(bytes))
}

function commit({ files, commit }) {
  assert.equal(commit.split('\n')[0], 'tree ' + tree(files))
  return oid('commit', commit)
}

const manifest = JSON.parse(git.specification.files['specification.json'])
assert.equal(publication.spec, `telos:spec:${manifest.spec_id}:${manifest.revision}`)
assert.equal(manifest.revision, 1)
assert.equal(publication.approval, approval.id)
assert.equal(approval.choice, 'approve')
assert.equal(approval.subject, 'sha256:' + sha256(approval.preview))
assert.ok(approval.preview.includes(git.specification.files['project.md']))
assert.ok(approval.preview.includes(git.specification.files['features/payout.md']))
const specification = { ref: publication.spec, digest: manifest.digest, commit: commit(git.specification) }
const repositories = { service: commit(git.service), client: commit(git.client) }
const snapshot = { specification, repositories }
const candidate = data => 'repositories:' + sha256(canonical(data))
assert.equal(sandbox.beforeExit, 30)
assert.match(sandbox.beforeError, /Read-only file system/)
assert.deepEqual(sandbox.after, { snapshot, candidate: candidate(snapshot) })

// Check both complete module texts before evaluating either archived function.
const row = JSON.parse(git.service.files['response.json'])
assert.deepEqual(row, { payoutId: 'winter-42', amount: 1990, estimated: 1989, currency: 'EUR' })
const fault = commit(git.changedClient)
assert.ok(git.changedClient.commit.includes('\nparent ' + repositories.client + '\n'))
for (const [source, field, expected, probe] of [
  [git.client, 'amount', 'EUR 19.90', 'EUR 1.01'],
  [git.changedClient, 'estimated', 'EUR 19.89', 'EUR 1.21'],
]) {
  const code = source.files['render.mjs']
  assert.equal(code, `export function receipt(row) {
  return row.currency + ' ' + (row.${field} / 100).toFixed(2)
}
`)
  const { receipt } = await import('data:text/javascript;base64,' + Buffer.from(code).toString('base64'))
  assert.equal(receipt(row), expected)
  assert.equal(receipt({ currency: 'EUR', amount: 101, estimated: 121 }), probe)
}

assert.deepEqual(trial.snapshotAfter, { specification, repositories: { ...repositories, client: fault } })
assert.equal(trial.changedCandidate, candidate(trial.snapshotAfter))
assert.notEqual(trial.changedCandidate, candidate(snapshot))
assert.deepEqual(trial.collection.map(c => c.candidate), [candidate(snapshot), candidate(snapshot), trial.changedCandidate])
assert.ok(trial.collection[0].exits.includes(30))
for (const c of trial.collection.slice(1)) assert.deepEqual(c.exits, [0])

const sessions = new Set()
assert.equal(runs.length, 3)
assert.equal(new Set(runs.map(r => r.id)).size, 3)
for (const { attempts, balance, delivery } of runs) {
  assert.equal(delivery.selection, 'implementation')
  assert.equal(delivery.revision, runs[0].delivery.revision)
  assert.equal(attempts.length, balance.attempts)
  assert.equal(balance.pending, 0)
  for (const a of attempts) {
    assert.equal(a.provider, trial.provider)
    assert.equal(a.usage_state, 'reported')
    assert.equal(a.exit_status, 0)
    assert.equal(a.mode, 'fresh')
    assert.ok(!sessions.has(a.session))
    sessions.add(a.session)
  }
  for (const [unit, totals] of Object.entries(balance.units)) {
    assert.equal(totals.unknown, 0)
    assert.equal(totals.reports, attempts.length)
    assert.equal(totals.reported, attempts.reduce((sum, a) => sum + a.metrics[unit], 0))
  }
}

for (const { delivery, after, attempts } of runs.slice(0, 2)) {
  assert.equal(delivery.status, 'verified')
  assert.equal(delivery.repository_review.applicability, 'unchanged')
  assert.equal(delivery.checks.length, 1)
  const check = delivery.checks[0]
  assert.equal(check.action, attempts.find(a => a.stage === 'review').launch_id)
  assert.equal(check.approval, approval.id)
  assert.equal(check.publication, publication.publication)
  assert.equal(check.status, 'verified')
  assert.deepEqual(check.snapshot, snapshot)
  assert.equal(check.candidate, candidate(snapshot))
  const verification = JSON.parse(check.verification)
  assert.equal(verification.spec, publication.spec)
  assert.equal(verification.candidate, check.candidate)
  assert.equal(verification.requested_work, delivery.requested_work)
  if (delivery.requested_work) {
    assert.equal(delivery.requested_work, work.ref)
    assert.equal(verification.work_digest, 'sha256:' + sha256(canonical(work.work_request)))
  }
  const findings = verification.observations
  assert.deepEqual(findings.map(o => [...o.repositories].sort()), [['service'], ['client'], ['client', 'service']])
  assert.match(findings[2].detail, /EUR 19\.90/)
  assert.equal(after.status, 'incomplete')
  assert.deepEqual(after.repository_review.changed, { client: fault })
  assert.deepEqual(after.repository_review.unavailable, [])
  assert.equal(after.repository_review.applicability, 'recheck')
  for (const [index, o] of findings.entries()) {
    assert.equal(o.outcome, 'pass')
    assert.deepEqual(o.entities, ['payout'])
    assert.deepEqual(check.coverage[index].pins, [{ id: 'payout', revision: 1, relation: 'direct' }])
    const scope = { index, repositories: [...o.repositories].sort() }
    assert.deepEqual(check.repository_scope[index], scope)
    assert.deepEqual(after.repository_review.observations[index], {
      ...scope, applicability: o.repositories.includes('client') ? 'recheck' : 'unchanged'
    })
  }
}

const negative = runs[2].delivery
const failure = negative.checks[0]
assert.equal(negative.requested_work, trial.faultWork.ref)
assert.equal(negative.status, 'incomplete')
assert.equal(negative.state, 'unresolved')
assert.equal(failure.status, 'unresolved')
assert.equal(failure.approval, approval.id)
assert.equal(failure.candidate, trial.changedCandidate)
assert.deepEqual(failure.snapshot, trial.snapshotAfter)
assert.match(failure.gap, /row\.estimated/)
assert.match(failure.gap, /EUR 19\.89/)
assert.match(failure.gap, /EUR 19\.90/)
assert.ok(failure.gap.includes('sha256:' + sha256(canonical(trial.faultWork.work_request))))
assert.equal(trial.improvement.outcome, 'rest')
assert.equal(trial.faultWork.state, 'open')
assert.notEqual(acceptance.faultRejection.exit, 0)
assert.match(acceptance.faultRejection.error, /verified result/)
assert.equal(acceptance.afterRestore.find(w => w.ref === work.ref).state, 'accepted')
assert.equal(acceptance.afterRestore.find(w => w.ref === trial.faultWork.ref).state, 'open')

assert.notEqual(acceptance.rejection.exit, 0)
assert.match(acceptance.rejection.error, /verified result/)
assert.equal(acceptance.rejection.state, 'open')
assert.equal(acceptance.rejection.evidenceBytes, 0)
assert.deepEqual(acceptance.restored, sandbox.after)
assert.equal(acceptance.evidence.requested_work, work.ref)
assert.equal(acceptance.evidence.action, runs[1].delivery.checks[0].action)
assert.deepEqual(acceptance.receipt.evidence_ids, ['delivery-' + acceptance.evidence.action])
assert.deepEqual(acceptance.evidence.snapshot, snapshot)
assert.deepEqual(acceptance.evidence.repository_scope, runs[1].delivery.checks[0].repository_scope)
console.log(`Payout verified across three repositories and ${sessions.size} live sessions. Changed client rejected. Original pair accepted.`)

// A new investigation revisited the same faulty commit after the controller
// learned to keep scoped observations alongside a non-success outcome.
const replay = JSON.parse(readFileSync(new URL('./live-payout-observations-2026-12-20.json', import.meta.url)))
const { check, before, restored, rejection, improvement, attempts, balance, resource } = replay
assert.equal(replay.delivery.status, 'incomplete')
assert.equal(check.status, 'unresolved')
assert.equal(check.candidate, trial.changedCandidate)
assert.deepEqual(check.snapshot, trial.snapshotAfter)
assert.equal(check.approval, approval.id)
assert.equal(check.spec, publication.spec)
assert.equal(check.requested_work, replay.work.ref)
assert.notEqual(check.requested_work, trial.faultWork.ref)
const report = JSON.parse(check.verification)
assert.equal(report.work_digest, 'sha256:' + sha256(canonical(replay.work.work_request)))
assert.equal(report.requested_work, check.requested_work)
assert.equal(report.candidate, check.candidate)
assert.deepEqual(check.observations.map(o => o.outcome), ['pass', 'fail', 'pass', 'fail'])
assert.match(check.observations[1].detail, /row\.estimated/)
assert.match(check.observations[3].detail, /EUR 19\.89/)
assert.deepEqual(before.changed, {})
assert.deepEqual(restored.changed, { client: repositories.client })
for (const [index, o] of report.observations.entries()) {
  const { outcome, obligations, detail } = o
  const scope = { index, repositories: [...o.repositories].sort() }
  assert.deepEqual(check.observations[index], { index, outcome, obligations, detail })
  assert.deepEqual(check.repository_scope[index], scope)
  assert.deepEqual(check.coverage[index].pins, [{ id: 'payout', revision: 1, relation: 'direct' }])
  for (const review of [before, restored]) {
    const changed = scope.repositories.some(name => name in review.changed)
    const applicability = outcome === 'pass' && !changed ? 'unchanged' : 'recheck'
    assert.deepEqual(review.observations[index], { ...scope, outcome, applicability })
    assert.equal(review.applicability, 'recheck')
  }
}
assert.deepEqual(before.observations.filter(o => o.applicability === 'unchanged').map(o => o.index), [0, 2])
assert.deepEqual(restored.observations.filter(o => o.applicability === 'unchanged').map(o => o.index), [0])
assert.equal(improvement.check, check.action)
assert.equal(improvement.result.outcome, 'rest')
assert.notEqual(rejection.code, 0)
assert.match(rejection.message, /verified result/)
assert.equal(rejection.evidenceBytes, 0)
assert.equal(replay.work.state, 'open')

assert.deepEqual(resource.events.map(e => e.event), ['admission_suspended', 'admission_resuming'])
assert.ok(resource.events.every(e => e.action === check.basis))
assert.equal(resource.before.attempts, 16)
assert.equal(resource.after.attempts, 19)
assert.equal(attempts.length, 5)
assert.equal(balance.attempts, attempts.length)
assert.equal(balance.pending, 0)
assert.ok(attempts.every(a => a.provider === trial.provider && a.usage_state === 'reported' && a.exit_status === 0))
for (const [unit, totals] of Object.entries(balance.units)) {
  assert.equal(totals.unknown, 0)
  assert.equal(totals.reported, attempts.reduce((sum, a) => sum + a.metrics[unit], 0))
}
console.log('Mixed review preserved two passing observations. Only the service finding survived client restoration.')

export { trial, commit, candidate, canonical, sha256 }
