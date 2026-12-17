// Offline checks for the recorded Sol trial. Treat all transcript fields as data.
import assert from 'node:assert/strict'
import { createHash } from 'node:crypto'
import { readFileSync } from 'node:fs'

const record = new URL('./live-delegated-editions-2026-12-17.json', import.meta.url)
const { editions, approval_lookup } = JSON.parse(readFileSync(record, 'utf8'))
const digest = value => 'sha256:' + createHash('sha256').update(value).digest('hex')
const [original, format, move] = editions
assert.equal(editions.length, 3)
for (const key of ['spec', 'publisher', 'publication', 'run', 'candidate', 'verification']) {
  assert.equal(new Set(editions.map(e => e[key])).size, 3, key)
}
const attempts = new Set()
assert.match(original.spec, /^telos:spec:[a-f0-9-]+:1$/)
for (const [index, e] of editions.entries()) {
  assert.equal(e.visits.at(-1).outcome, 'verified')
  assert.equal(e.visits.find(v => v.visit === 'draft').outcome, e.route[0])
  assert.equal(e.spec, original.spec.slice(0, -1) + (index + 1))
  assert.equal(digest(e.approved_text), e.subject)
  assert.equal(digest(e.file), e.candidate)
  for (const visit of e.visits) {
    assert(!attempts.has(visit.attempt))
    attempts.add(visit.attempt)
  }
  for (const [key, total] of Object.entries(e.totals)) {
    assert.equal(e.visits.reduce((sum, v) => sum + v[key], 0), total, key)
  }
  const graph = new Map(e.graph.map(contract => [contract.id, contract]))
  const covered = new Set()
  for (const finding of e.findings) {
    assert.equal(finding.outcome, 'pass')
    const scope = new Set(finding.entities)
    for (const id of finding.entities) covered.add(id)
    for (const id of scope) for (const dependency of graph.get(id).depends_on) scope.add(dependency)
    assert.deepEqual(finding.pins, [...scope].sort().map(id => ({
      id, revision: graph.get(id).revision,
      relation: finding.entities.includes(id) ? 'direct' : 'dependency'
    })))
  }
  assert.deepEqual(covered, new Set(graph.keys()))
}

assert.deepEqual(original.route, ['propose', 'approve', 'publish'])
assert.deepEqual(format.route, ['technical', 'publish'])
assert.equal(format.technical_proposal.topic, 'date-format')
assert.equal(format.approval, original.approval)
assert.equal(format.subject, original.subject)
assert.deepEqual(approval_lookup, { [format.spec]: original.spec })
assert.deepEqual(format.authority.decisions, original.authority.decisions)
for (const edition of [original, format]) {
  assert.deepEqual(edition.authority.technical.map(t => t.id), ['date-format'])
  assert.equal(edition.authority.decisions.find(d => d.id === 'date-format').kind, 'delegated')
}
assert.notEqual(format.authority.technical[0].value, original.authority.technical[0].value)
assert.deepEqual(format.graph, original.graph.map(c => c.id === 'shared-date' ? {...c, revision: 2} : c))
assert.equal(format.reconciliation.project_changed, false)
const [baseline] = format.reconciliation.deliveries
assert.equal(baseline.action, original.verification)
assert.equal(baseline.candidate, original.candidate)
assert.equal(baseline.coverage.length, original.findings.length)
for (const link of baseline.coverage) {
  const prior = original.findings[link.index]
  assert.deepEqual(link.pins, prior.pins)
  assert.deepEqual(link.entities, prior.entities)
  const affected = link.pins.some(p => p.id === 'shared-date')
  assert.deepEqual(link.changed_pins, affected ? ['shared-date'] : [])
  assert.equal(link.applicability, affected || !prior.entities.length ? 'recheck' : 'unchanged')
}
assert.deepEqual(baseline.coverage.filter(c => c.applicability === 'unchanged').map(c => c.entities),
  [['supply-bin-marker']])
assert.equal(original.file, 'Studio C | 8 March 2027\nReservation L7 | 8 March 2027\nBlue chalk | Shelf 4\n')
assert.equal(format.file, original.file.replaceAll('8 March 2027', 'March 8, 2027'))

assert.deepEqual(move.route, ['propose', 'approve', 'publish'])
assert.equal(format.workflow, original.workflow)
assert.equal(move.workflow, format.workflow)
assert.equal(format.workflow_revision, original.workflow_revision)
assert.notEqual(move.workflow_revision, format.workflow_revision)
assert.deepEqual(move.authority.decisions, format.authority.decisions)
assert.deepEqual(move.graph, format.graph.map(c => c.id === 'supply-bin-marker'
  ? { ...c, revision: 2, operator: c.operator.replace('Shelf 4', 'Shelf 9') } : c))
assert.equal(move.reconciliation.project_changed, true)
assert.notEqual(move.approval, format.approval)
assert.notEqual(move.subject, format.subject)
assert.deepEqual(move.authority.technical, format.authority.technical)
assert.equal(move.file, format.file.replace('Shelf 4', 'Shelf 9'))
console.log(`Three verified editions, two approvals, ${attempts.size} executor visits.`)
