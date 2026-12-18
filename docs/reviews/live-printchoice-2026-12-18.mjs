// Offline consistency checks for the PrintChoice trial. No provider calls.
import assert from 'node:assert/strict'
import { createHash } from 'node:crypto'
import { readFileSync } from 'node:fs'

const record = new URL('./live-printchoice-2026-12-18.json', import.meta.url)
const trial = JSON.parse(readFileSync(record, 'utf8'))
const { runs, spec, approval, publication, deliveries, desk } = trial
const [baseline, conditional, independent] = runs
const digest = value => 'sha256:' + createHash('sha256').update(value).digest('hex')
function canonical(value) {
  if (Array.isArray(value)) return value.map(canonical)
  if (value && typeof value === 'object')
    return Object.fromEntries(Object.keys(value).sort().map(key => [key, canonical(value[key])]))
  return value
}
assert.deepEqual(runs.map(r => r.id), ['baseline', 'conditional', 'independent'])
assert.equal(new Set(runs.map(r => r.run)).size, runs.length)
assert.deepEqual(runs.map(r => r.visits.length), [6, 1, 5])
assert.equal(trial.revision, 1)
assert.equal(trial.status, 'verified')
const attempts = new Set()
for (const run of runs) {
  assert.equal(run.visits[0].stage, 'interpret')
  assert.equal(run.visits[0].outcome, run.route[0])
  for (const visit of run.visits) {
    assert(!attempts.has(visit.attempt))
    attempts.add(visit.attempt)
    assert(visit.start <= visit.end)
  }
  for (const key of ['input', 'cached', 'output'])
    assert.equal(run.visits.reduce((sum, visit) => sum + visit[key], 0), run.totals[key])
}
const [approved] = baseline.decisions
assert.equal(approved.id, approval)
assert.equal(approved.choice, 'approve')
assert.equal(approved.request.subject, digest(approved.request.preview))
const csv = 'invoice,amount_dkk\nINV-41,120.00\nINV-43,95.50\nINV-44,34.50\n'
assert.equal(desk + 'INV-44,34.50\n', csv)

function checkOpen(snapshot, decision) {
  assert.equal(snapshot.head, 1)
  assert.equal(snapshot.decision, decision.id)
  assert.equal(snapshot.visit, decision.visit)
  assert.equal(snapshot.status, 'open')
  assert.equal(snapshot.request_digest, digest(JSON.stringify(canonical(decision.request))))
  assert(snapshot.at <= decision.responded)
}
for (const followup of [conditional, independent]) {
  assert.equal(followup.base, spec)
  assert.equal(followup.approved_digest, approved.request.subject)
  assert.equal(followup.at_question.desk, desk)
  assert.equal(followup.decisions.length, 1)
  const [question] = followup.decisions
  assert.equal(question.request.subject, digest(question.request.prompt))
  assert.match(question.request.prompt, /PDF/i)
  assert.match(question.request.prompt, /XLSX/i)
  assert.equal(question.choice, 'stop')
  checkOpen(followup.at_question, question)
}
assert.deepEqual(conditional.route, ['ask', 'stop'])
assert.match(conditional.decisions[0].request.prompt, /XLSX.*corrected.*PDF.*alone/)
assert.deepEqual(conditional.at_question.work, [])
assert.deepEqual(conditional.at_question.pending, [])
assert.equal(conditional.at_question.delivery_status, 'verified')
assert.equal(conditional.at_question.instances.length, 1)
assert(!deliveries.some(d => d.run === conditional.run))

const {ref,request,trace,final_desk} = trial.correction
const [question] = independent.decisions
assert.deepEqual(independent.route, ['work_question', 'dispatch_question'])
assert.deepEqual(independent.successors.map(x => x.selection), ['work', 'telos'])
assert.equal(independent.successors[1].instance, question.instance)
assert.equal(question.visit, 0)
assert.match(question.request.preview, /Independent Work will continue/)
assert(question.request.preview.includes(request.instructions))
assert.equal(request.spec, spec)
assert.equal(request.approval, approval)
assert.equal(request.kind, 'correction')
assert.deepEqual(request.pins, [])
assert(request.quote.length && approved.request.preview.includes(request.quote))
assert.doesNotMatch(request.instructions + request.criteria, /PDF|XLSX/i)
assert.deepEqual(independent.at_question.pending, [ref])
assert.equal(independent.at_question.delivery_status, 'incomplete')
assert.equal(independent.visits.filter(v => v.stage === 'interpret').length, 1)
const {drained, restarted, resumed} = trial.restart
assert(independent.at_question.at <= drained.at && drained.at <= restarted && restarted <= resumed.at)
for (const snapshot of [independent.at_question, drained, resumed]) {
  checkOpen(snapshot, question)
  assert.deepEqual(snapshot.work, [{ref, state: 'open'}])
  assert(snapshot.instances.some(i => i.id === question.instance && i.state === 'clarify' && i.sequence === 0))
  assert(snapshot.actions.every(a => a.run === independent.run))
  assert.equal(snapshot.actions.filter(a => a.visit === 'open').length, 1)
  assert.equal(snapshot.actions.find(a => a.visit === 'open').action, ref.split(':')[2])
}
const designs = independent.visits.filter(v => v.stage === 'design')
assert.deepEqual(designs.map(v => v.outcome), ['change', 'ready'])
const [first, second] = designs
assert.equal(first.instance, second.instance)
assert.notEqual(first.action, second.action)
function designStates(snapshot) {
  assert.equal(snapshot.desk, desk)
  assert.deepEqual(snapshot.pending, [ref])
  return snapshot.actions.filter(a => a.visit === 'design').map(a => [a.action, a.state])
}
assert.deepEqual(designStates(independent.at_question), [[first.action, 'running']])
assert.deepEqual(designStates(drained), [[first.action, 'applied']])
assert.deepEqual(designStates(resumed), [[first.action, 'applied'], [second.action, 'running']])
assert(first.end <= drained.at && restarted <= second.start)
assert(second.start <= question.responded && question.responded < second.end)
assert(independent.visits.find(v => v.stage === 'restore').start > question.responded)
assert.equal(final_desk, csv)
assert.equal(deliveries.length, 2)
for (const d of deliveries) {
  assert.equal(d.status, 'verified')
  assert.equal(d.approval, approval)
  assert.equal(d.spec, spec)
  assert.equal(d.publication, publication)
  assert.equal(d.file, csv)
  assert.equal(d.verification.spec, spec)
  assert.equal(d.verification.candidate, digest(csv))
  assert(d.verification.observations.length > 0)
  for (const o of d.verification.observations) assert.equal(o.outcome, 'pass')
  const run = runs.find(r => r.run === d.run)
  assert(run.visits.some(v => v.action === d.action && v.outcome === 'verified'))
}
const original = deliveries.find(d => d.run === baseline.run)
const repair = deliveries.find(d => d.run === independent.run)
assert.equal(original.work, undefined)
assert.equal(repair.work, ref)
assert.notEqual(original.action, repair.action)
assert(independent.visits.find(v => v.action === repair.action).end > question.responded)
assert.equal(trace.spec_ref, spec)
assert.equal(trace.ref, ref)
assert.equal(trace.state, 'accepted')
assert.deepEqual(trace.acceptance.evidence_ids, ['delivery-' + repair.action])
assert.equal(trace.acceptance.authority, 'trial:printchoice-review')
console.log('PrintChoice verified across', runs.length, 'Runs and', attempts.size, 'attempts')
