// The original trial independently checks the fixture trees and executable code.
import { trial as fixture, commit, candidate, canonical, sha256 } from './live-payout-2026-12-20.mjs'
import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'

const run = JSON.parse(readFileSync(new URL('./live-payout-coordinated-2026-12-20.json', import.meta.url)))
const { approval, git, work, delivery, proposal, commit: effect, attempts, balance, acceptance, evidence } = run
const runs = attempts.filter(a => a.usage_state === 'reported')
const manifest = JSON.parse(git.specification.files['specification.json'])
const spec = ['telos', 'spec', manifest.spec_id, manifest.revision].join(':')
const specification = { ref: spec, digest: manifest.digest, commit: commit(git.specification) }
assert.equal(approval.choice, 'approve')
assert.equal(approval.subject, 'sha256:' + sha256(approval.preview))
for (const path of ['project.md', 'features/payout.md']) {
  assert.ok(approval.preview.includes(git.specification.files[path]))
}
assert.match(approval.preview, /may repair both render\.mjs on local client main and response\.json on local service main/)
assert.equal(work.work_request.kind, 'correction')
assert.equal(work.work_request.approval, approval.id)
assert.equal(work.work_request.spec, spec)
const work_digest = 'sha256:' + sha256(canonical(work.work_request))
const initial = { client: fixture.git.changedClient, service: git.faultyService }
const parents = {}, commits = {}
assert.deepEqual(Object.keys(proposal.edit).sort(), ['client', 'service'])
for (const [name, path] of Object.entries({ client: 'render.mjs', service: 'response.json' })) {
  const parent = parents[name] = commit(initial[name])
  const oid = commits[name] = commit(git[name])
  assert.deepEqual(git[name].commit.match(/^parent .*$/gm), ['parent ' + parent])
  assert.ok(git[name].commit.includes('Repair ' + name + ' for ' + work.ref + '\n'))
  assert.deepEqual(effect.plan[name], { parent, commit: oid, paths: [path] })
  assert.equal(proposal.edit[name].length, 1)
  const [edit] = proposal.edit[name]
  assert.equal(edit.path, path)
  const original = initial[name].files[path]
  assert.equal(original.split(edit.before).length, 2)
  assert.deepEqual(git[name].files, { [path]: original.replace(edit.before, () => edit.after) })
  assert.deepEqual(git[name].files, fixture.git[name].files)
}
assert.deepEqual(git.faultyService.commit.match(/^parent .*$/gm), ['parent ' + commit(fixture.git.service)])
const broken = JSON.parse(git.faultyService.files['response.json'])
const row = JSON.parse(git.service.files['response.json'])
assert.deepEqual(broken, { ...row, amount: 1988 })
const render = async repo => (await import('data:text/javascript;base64,' +
  Buffer.from(repo.files['render.mjs']).toString('base64'))).receipt
const before = await render(initial.client)
const after = await render(git.client)
assert.equal(before(broken), 'EUR 19.89')
assert.equal(before(row), 'EUR 19.89')
assert.equal(after(broken), 'EUR 19.88')
assert.equal(after(row), 'EUR 19.90')
assert.equal(after({ ...row, amount: 101, estimated: 121 }), 'EUR 1.01')

assert.equal(delivery.checks.length, 2)
const [first, last] = delivery.checks
assert.equal(proposal.candidate, first.candidate)
assert.equal(proposal.action, runs[4].launch_id)
assert.deepEqual(effect.receipt, { state: 'present', target: 'implementation', commits: effect.plan,
  release: last.candidate, snapshot: last.snapshot, candidate: first.candidate, review: first.action, proposal: proposal.action })
assert.equal(first.publication, last.publication)
for (const [i, check] of delivery.checks.entries()) {
  const snapshot = { specification, repositories: i ? commits : parents }
  assert.deepEqual(check.snapshot, snapshot)
  assert.equal(check.candidate, candidate(snapshot))
  assert.equal(check.approval, approval.id)
  assert.equal(check.requested_work, work.ref)
  assert.equal(check.status, i ? 'verified' : 'repair')
  assert.equal(check.action, runs[i ? 5 : 3].launch_id)
  assert.equal(check.basis, i ? effect.action : runs[2].launch_id)
  const { raw, required_obligations: ids } = check
  assert.deepEqual(ids, ['service', 'client', 'integration'])
  assert.deepEqual(raw, { version: 1, spec, requested_work: work.ref, work_digest,
    candidate: candidate(snapshot), observations: raw.observations })
  assert.deepEqual(raw.observations.map(o => o.obligations).sort(), ids.map(id => [id]).sort())
  assert.deepEqual(check.verification, raw)
  assert.equal(check.reused, undefined)
  const scopes = { client: ['client'], service: ['service'], integration: ['client', 'service'] }
  for (const [index, o] of raw.observations.entries()) {
    assert.equal(o.outcome, i ? 'pass' : 'fail')
    const repositories = scopes[o.obligations[0]]
    assert.deepEqual([...o.repositories].sort(), repositories)
    assert.deepEqual(check.repository_scope[index], { index, repositories })
    assert.deepEqual(o.entities, ['payout'])
  }
}
assert.equal(delivery.status, 'verified')
const [prior, current] = run.aggregate.workflows
assert.equal(run.aggregate.status, 'verified')
assert.equal(prior.status, 'incomplete')
assert.equal(prior.gap_code, 'repository_inputs')
assert.equal(prior.candidate, candidate({ specification, repositories: {
  service: commit(fixture.git.service), client: commit(fixture.git.client) } }))
assert.equal(current.instance, delivery.instance)
assert.equal(current.status, 'verified')
assert.equal(current.action, last.action)
assert.equal(current.candidate, last.candidate)
assert.deepEqual(prior.covered_by, { instance: current.instance, requested_work: work.ref,
  action: last.action, candidate: last.candidate, evidence: evidence.id })
assert.equal(work.state, 'accepted')
assert.equal(work.ref, ['telos', 'work', acceptance.work_id, acceptance.work_revision].join(':'))
assert.deepEqual(acceptance.evidence_ids, [evidence.id])
assert.equal(evidence.ref, last.action)
assert.deepEqual(evidence.note, { action: last.action, candidate: last.candidate, instance: delivery.instance,
  spec, requested_work: work.ref, snapshot: last.snapshot, repository_scope: last.repository_scope })

assert.deepEqual(attempts.map(a => a.stage), ['interpret', 'design', 'design', 'collect', 'review', 'implement', 'review'])
assert.equal(new Set(attempts.map(a => a.attempt_id)).size, 7)
assert.ok(attempts.every(a => a.provider === 'codex-sol-medium'))
assert.equal(attempts[1].usage_state, 'missing')
assert.equal(attempts[1].exit_status, null)
assert.equal(attempts[1].ended_at - attempts[1].started_at, 311)
assert.equal(run.retry.previous_attempt, attempts[1].launch_id)
assert.equal(run.retry.attempt, attempts[2].launch_id)
assert.equal(runs.length, 6)
assert.ok(runs.every(a => a.exit_status === 0))
for (const i of [3, 4, 5]) {
  assert.equal(runs[i].session_mode, 'fresh')
  assert.equal(runs[i].source_attempt_id, null)
}
assert.equal(balance.attempts, attempts.length)
assert.equal(balance.pending, 0)
for (const [unit, totals] of Object.entries(balance.units)) {
  assert.equal(totals.unknown, 1)
  assert.equal(totals.reports, runs.length)
  assert.equal(totals.reported, runs.reduce((sum, a) => sum + a.metrics[unit], 0))
}
console.log('Both changes required. Fresh review verified EUR 19.90 and accepted Work covers the baseline.')
