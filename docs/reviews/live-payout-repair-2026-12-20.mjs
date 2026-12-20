// Check the archived service and faulty client first, including their Git object IDs.
import { trial as fixture, commit, candidate, canonical, sha256 } from './live-payout-2026-12-20.mjs'
import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'

const run = JSON.parse(readFileSync(new URL('./live-payout-repair-2026-12-20.json', import.meta.url)))
const { approval, git, work, delivery, proposal, commit: effect, attempts, balance, acceptance, evidence } = run
const manifest = JSON.parse(git.specification.files['specification.json'])
const spec = ['telos', 'spec', manifest.spec_id, manifest.revision].join(':')
const specification = { ref: spec, digest: manifest.digest, commit: commit(git.specification) }
assert.equal(approval.choice, 'approve')
assert.equal(approval.subject, 'sha256:' + sha256(approval.preview))
for (const path of ['project.md', 'features/payout.md']) {
  assert.ok(approval.preview.includes(git.specification.files[path]))
}
assert.match(approval.preview, /may repair render\.mjs on local client main/)
assert.equal(work.work_request.kind, 'correction')
assert.equal(work.work_request.approval, approval.id)
assert.equal(work.work_request.spec, spec)
const work_digest = 'sha256:' + sha256(canonical(work.work_request))
const service = commit(fixture.git.service)
const parent = commit(fixture.git.changedClient)
const release = commit(git.client)
assert.deepEqual(git.client.commit.match(/^parent .*$/gm), ['parent ' + parent])
assert.ok(git.client.commit.includes('Repair client for ' + work.ref + '\n'))
const { path, before, after } = proposal.edit
assert.deepEqual(proposal.edit, { path: 'render.mjs', before: 'row.estimated', after: 'row.amount' })
const original = fixture.git.changedClient.files[path]
assert.equal(original.split(before).length, 2)
assert.deepEqual(git.client.files, { [path]: original.replace(before, after) })
assert.deepEqual(git.client.files, fixture.git.client.files)

// The first replay checked the complete source text before executing the fixture.
const { receipt } = await import('data:text/javascript;base64,' + Buffer.from(git.client.files[path]).toString('base64'))
const row = JSON.parse(fixture.git.service.files['response.json'])
for (const estimated of [1989, 0, 5000, undefined]) assert.equal(receipt({ ...row, estimated }), 'EUR 19.90')
assert.equal(receipt({ ...row, amount: 2345 }), 'EUR 23.45')

assert.equal(delivery.checks.length, 2)
const [first, last] = delivery.checks
assert.equal(proposal.candidate, first.candidate)
assert.equal(proposal.action, attempts[4].launch_id)
assert.deepEqual(effect.receipt, { state: 'present', target: 'client', path, parent, release,
  candidate: first.candidate, review: first.action, proposal: proposal.action })
assert.equal(first.publication, last.publication)
const servicePass = first.raw.observations[0]
const reused = [{ index: 2, source_index: 0, action: first.action, candidate: first.candidate }]
for (const [i, check] of delivery.checks.entries()) {
  const snapshot = { specification, repositories: { service, client: i ? release : parent } }
  assert.deepEqual(check.snapshot, snapshot)
  assert.equal(check.candidate, candidate(snapshot))
  assert.equal(check.approval, approval.id)
  assert.equal(check.requested_work, work.ref)
  assert.equal(check.status, i ? 'verified' : 'repair')
  assert.equal(check.action, attempts[i ? 6 : 3].launch_id)
  assert.equal(check.basis, attempts[i ? 5 : 2].launch_id)
  const { raw, required_obligations: ids } = check
  assert.deepEqual(ids, i ? ['client', 'integration'] : ['service', 'client', 'integration'])
  assert.deepEqual(raw, { version: 1, spec, requested_work: work.ref, work_digest,
    candidate: candidate(snapshot), observations: raw.observations })
  assert.deepEqual(raw.observations.map(o => o.obligations), ids.map(id => [id]))
  assert.deepEqual(raw.observations.map(o => o.outcome), i ? ['pass', 'pass'] : ['pass', 'fail', 'fail'])
  assert.deepEqual(check.verification, i ? { ...raw, observations: [...raw.observations, servicePass], reused } : raw)
  assert.deepEqual(check.reused, i ? reused : undefined)
  const scopes = { client: ['client'], service: ['service'], integration: ['client', 'service'] }
  for (const [index, o] of check.verification.observations.entries()) {
    const repositories = scopes[o.obligations[0]]
    assert.deepEqual([...o.repositories].sort(), repositories)
    assert.deepEqual(check.repository_scope[index], { index, repositories })
    assert.deepEqual(o.entities, ['payout'])
  }
}
assert.equal(delivery.status, 'verified')
// The original delivery still refers to the first good commit. The repair
// restores that tree under a new parent and a distinct Work request.
const baseline = run.aggregate.workflows.find(w => w.requested_work === null)
const correction = run.aggregate.workflows.find(w => w.requested_work === work.ref)
assert.equal(baseline.candidate, candidate({ specification, repositories: { service, client: commit(fixture.git.client) } }))
assert.deepEqual(baseline.changed, { client: release })
assert.equal(baseline.status, 'incomplete')
assert.equal(correction.candidate, last.candidate)
assert.equal(correction.status, 'verified')
assert.equal(run.aggregate.status, 'incomplete')

// Re-read the same two deliveries with accepted-correction reconciliation.
const [prior, current] = run.reconciled.workflows
assert.equal(run.reconciled.status, 'verified')
assert.equal(prior.status, 'incomplete')
assert.equal(prior.gap_code, 'repository_inputs')
assert.equal(prior.candidate, baseline.candidate)
assert.equal(prior.selection, delivery.selection)
assert.equal(current.selection, delivery.selection)
assert.equal(current.instance, delivery.instance)
assert.equal(current.status, 'verified')
assert.equal(current.action, last.action)
assert.equal(current.candidate, last.candidate)
assert.deepEqual(current.repository_scope, last.repository_scope)
assert.deepEqual(prior.covered_by, { instance: current.instance, requested_work: work.ref,
  action: last.action, candidate: last.candidate, evidence: evidence.id })
function obligations(item) {
  return item.coverage.flatMap(({ index, obligations, entities, pins }, i) => {
    assert.equal(index, i)
    assert.equal(item.repository_scope[i].index, index)
    return obligations.map(id => canonical({ id, entities, pins, repositories: item.repository_scope[i].repositories }))
  }).sort()
}
assert.deepEqual(current.coverage.map(link => link.obligations), last.verification.observations.map(o => o.obligations))
assert.deepEqual(obligations(prior), obligations(current))

assert.equal(work.state, 'accepted')
assert.equal(work.ref, ['telos', 'work', acceptance.work_id, acceptance.work_revision].join(':'))
assert.deepEqual(acceptance.evidence_ids, [evidence.id])
assert.equal(evidence.ref, last.action)
assert.deepEqual(evidence.note, { action: last.action, candidate: last.candidate, instance: delivery.instance,
  spec, requested_work: work.ref, snapshot: last.snapshot, repository_scope: last.repository_scope, reused })

assert.deepEqual(attempts.map(a => a.stage), ['interpret', 'design', 'collect', 'review', 'implement', 'collect', 'review'])
assert.equal(new Set(attempts.map(a => a.attempt_id)).size, 7)
assert.ok(attempts.every(a => a.provider === 'codex-sol-medium' && a.exit_status === 0 && a.usage_state === 'reported'))
for (const i of [3, 4, 6]) {
  assert.equal(attempts[i].session_mode, 'fresh')
  assert.equal(attempts[i].source_attempt_id, null)
}
assert.equal(balance.attempts, attempts.length)
assert.equal(balance.pending, 0)
for (const [unit, totals] of Object.entries(balance.units)) {
  assert.equal(totals.unknown, 0)
  assert.equal(totals.reports, attempts.length)
  assert.equal(totals.reported, attempts.reduce((sum, a) => sum + a.metrics[unit], 0))
}
console.log('Fresh verifier confirmed EUR 19.90. The accepted correction covers the stale baseline.')
