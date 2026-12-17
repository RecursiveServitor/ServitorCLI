// Verify the recorded inputs and results without executing any recorded commands.
import assert from 'node:assert/strict'
import { createHash } from 'node:crypto'
import { readFileSync } from 'node:fs'

const record = new URL('./live-stagecards-2026-12-17.json', import.meta.url)
const { runs, correction, print_copy, feature_review } = JSON.parse(readFileSync(record, 'utf8'))
const digest = value => 'sha256:' + createHash('sha256').update(value).digest('hex')
const [original, repair, feature] = runs
assert.equal(runs.length, 3)
for (const key of ['run', 'action']) assert.equal(new Set(runs.map(r => r[key])).size, 3)
const attempts = new Set()
for (const r of runs) {
  assert.equal(r.visits[0].stage, 'interpret')
  assert.equal(r.visits[0].outcome, r.route[0])
  assert.equal(r.visits.at(-1).outcome, 'verified')
  assert.equal(r.verification.spec, r.spec)
  assert.equal(digest(r.file), r.verification.candidate)
  assert(r.verification.observations.length > 0)
  for (const obs of r.verification.observations) assert.equal(obs.outcome, 'pass')
  for (const v of r.visits) {
    assert(!attempts.has(v.attempt))
    attempts.add(v.attempt)
  }
  for (const [key, total] of Object.entries(r.totals)) {
    assert.equal(r.visits.reduce((sum, v) => sum + v[key], 0), total, key)
  }
}

assert.equal(original.file, 'Lighting | Blue | 18:05\nSound | Bell | 18:10\nLighting | Gold | 18:25\n')
assert.equal(print_copy, original.file.replace('Sound | Bell | 18:10\n', ''))
assert.equal(repair.file, original.file)
assert.equal(repair.workflow_revision, original.workflow_revision)
assert.notEqual(feature.workflow_revision, original.workflow_revision)
assert.deepEqual(repair.route, ['work', 'dispatch'])
assert(!repair.visits.some(v => v.stage === 'draft'))
for (const key of ['spec', 'approval', 'subject', 'publication']) assert.equal(repair[key], original[key])
const { request, ref, pending, evidence, before, after } = correction
assert.equal(repair.requested_work, ref)
assert.deepEqual(pending, {spec: original.spec, status: 'incomplete', work: [ref]})
assert(request.basis.includes(original.verification.candidate))
assert(feature.basis.includes(original.verification.candidate))
assert.equal(request.kind, 'correction')
assert.equal(request.spec, original.spec)
assert.equal(request.approval, original.approval)
assert(request.quote.length && original.approved_text.includes(request.quote))
assert.deepEqual(request.pins, [])
assert.equal(before.state, 'open')
assert(!before.acceptance)
assert.equal(after.state, 'accepted')
for (const trace of [before, after]) {
  assert.equal(trace.ref, ref)
  assert.equal(trace.spec_ref, original.spec)
  for (const key of ['kind', 'approval', 'quote', 'basis']) assert.equal(trace.origin[key], request[key])
}
assert.equal(after.acceptance.authority, 'trial:stagecards-review')
assert.deepEqual(after.acceptance.evidence_ids, [evidence.id])
assert.equal(evidence.requested_work, ref)
assert.equal(evidence.action, repair.action)
assert.equal(evidence.spec, repair.spec)
assert.equal(evidence.candidate, repair.verification.candidate)

assert.deepEqual(feature.route, ['ready', 'send'])
assert.deepEqual(feature_review, {base: 1, subject: feature.subject, work: [ref]})
assert.match(original.spec, /^telos:spec:[a-f0-9-]+:1$/)
assert.equal(feature.spec, original.spec.replace(/:1$/, ':2'))
assert.notEqual(feature.approval, original.approval)
assert.notEqual(feature.publication, original.publication)
assert.notEqual(feature.subject, original.subject)
for (const r of [original, feature]) {
  assert.equal(digest(r.approved_text), r.subject)
  assert.equal(r.requested_work, undefined)
  assert(r.visits.some(v => v.stage === 'draft' && v.outcome === 'propose'))
}
assert.equal(original.layout.kind, 'delegated')
assert.equal(feature.layout.kind, 'requirement')
assert(feature_review.subject && feature.approved_text.includes(original.verification.candidate))
const cues = original.file.trimEnd().split('\n')
const minutes = cues.map(line => {
  const [hours, mins] = line.slice(-5).split(':').map(Number)
  return hours * 60 + mins
})
const expected = cues.map((line, i) => line + (i + 1 === cues.length
  ? ' | end' : ' | wait ' + (minutes[i + 1] - minutes[i]) + ' min'))
assert.equal(feature.file, expected.join('\n') + '\n')
console.log(`Three verified deliveries, two approvals, one accepted correction, ${attempts.size} visits.`)
