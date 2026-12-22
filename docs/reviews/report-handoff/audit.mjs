// Run from the retained CrateSplit trial with its original XDG state.
// Inspect receipts and bytes only. No submitted code is executed.
import assert from 'node:assert/strict';
import { execFileSync, spawnSync } from 'node:child_process';
import { createHash } from 'node:crypto';
import { readFileSync } from 'node:fs';

const mode = process.argv[2];
assert.ok(['verified', 'exhausted'].includes(mode), 'Expected verified or exhausted');
const verified = mode === 'verified';
const run = (command, ...args) => execFileSync(command, args, { maxBuffer: 16 * 1024 * 1024 });
const rows = (...args) => run('servitor', ...args).toString().trim().split('\n').map(line => JSON.parse(line));
function one(...args) {
  const values = rows(...args);
  assert.equal(values.length, 1, args.join(' '));
  return values[0];
}

const delivery = one('project', 'deliveries');
assert.equal(delivery.status, verified ? 'verified' : 'incomplete');
assert.equal(delivery.workflows.length, 1);
const [workflow] = delivery.workflows;
assert.equal(workflow.status, delivery.status);
assert.equal(workflow.checks.length, 2);
const [first, retry] = workflow.checks;
assert.equal(first.status, 'incomplete');
assert.equal(first.timeout.disposition, 'repeat');
assert.equal(first.timeout.repeats_used, 0);
assert.equal(first.timeout.retry_limit, 1);
assert.ok(!first.verification);
assert.equal(first.visit, retry.visit);
assert.notEqual(first.action, retry.action);
assert.equal(first.candidate, retry.candidate);
assert.deepEqual(first.test_run, retry.test_run);
assert.deepEqual(first.obligations, retry.obligations);

const { candidate, test_run: report } = retry;
assert.match(candidate, /^[a-f0-9]{40}$/);
assert.equal(run('git', 'rev-parse', '--verify', candidate + '^{commit}').toString().trim(), candidate);
assert.equal(run('git', 'ls-tree', '-r', '--name-only', candidate).toString(), 'crates.mjs\n');
assert.equal(report.candidate, candidate);
assert.match(report.ref, /^sha256:[a-f0-9]{64}$/);
assert.equal(report.bytes, 8388742);
const submission = one('action', 'show', report.action);
assert.equal(submission.state, 'applied');
assert.equal(submission.data.result.refs.candidate, candidate);
assert.equal(submission.data.result.refs.test_run, report.ref);
const timeline = rows('action', 'list', '--instance', submission.data.instance);
assert.equal(timeline.filter(a => a.data.visit === submission.data.visit).length, 1);
assert.equal(timeline.filter(a => a.data.visit === first.visit).length, 2);

const seconds = first.timeout.seconds;
assert.ok(Number.isInteger(seconds) && seconds > 0);
const [a, b] = [first, retry].map(check => {
  const { data } = one('action', 'show', check.action);
  assert.equal(data.instance, submission.data.instance);
  assert.equal(data.authorization_id, submission.data.authorization_id);
  assert.deepEqual(data.delivery_check.test_run, report);
  assert.equal(data.delivery_check.timeout_retries, 1);
  assert.equal(data.delivery_check.attempt_timeout_seconds, seconds);
  assert.ok(!data.executor_route.git_write);
  const session = one('run', 'sessions', data.launch_id);
  assert.ok(session.session_handle);
  assert.equal(session.run_id, data.launch_id);
  assert.equal(session.authorization_id, data.authorization_id);
  assert.equal(session.attempt_id, data.attempt_id);
  if (check.timeout) {
    assert.equal(check.timeout.launch_id, data.launch_id);
    assert.equal(check.timeout.attempt_id, session.attempt_id);
    assert.equal(session.exit_status, 124);
    assert.equal(session.timed_out_after_seconds, seconds);
  }
  return session;
});
assert.notEqual(a.run_id, b.run_id);
assert.notEqual(a.attempt_id, b.attempt_id);
assert.notEqual(a.session_handle, b.session_handle);
assert.equal(b.session_mode, 'fresh');
assert.ok(!b.source_attempt_id);
assert.ok(a.ended_at <= b.started_at);

// In the metered replay the two reviewers have a dedicated resource.
// Compare each attempt with the observed counters, then check the Run sum.
// For the pre-result trial the first file is the operator's reconciliation
// record. A step update on its own cannot establish a full attempt's cost.
if (process.argv.length > 3) {
  const reconciled = process.argv[3] === '--agy-reconciliation';
  assert.ok(reconciled || process.argv[3] === '--agy-usage');
  assert.equal(process.argv.length, 6, 'Pass first-attempt evidence and the retry event in order');
  const balance = one('authorization', 'balance', '--id', a.authorization_id);
  assert.equal(balance.mode, 'measured');
  const resource = balance.resources.subscription;
  assert.equal(resource.attempts, 2);
  assert.equal(resource.pending, 0);
  assert.equal(resource.reconciled, reconciled ? 1 : 0);
  if (reconciled) {
    const transitions = rows('action', 'history', retry.action)
      .filter(row => ['admission_suspended', 'admission_changed', 'admission_resuming'].includes(row.event));
    assert.deepEqual(transitions.map(row => row.event),
      ['admission_suspended', 'admission_changed', 'admission_resuming']);
    const [blocked, partial, resumed] = transitions;
    assert.equal(blocked.detail.split(' ')[0], resumed.detail);
    assert.equal(partial.detail.split(' ')[0], resumed.detail);
    assert.match(blocked.detail, /run_unknown input_tokens/);
    assert.match(blocked.detail, /run_unknown output_tokens/);
    assert.doesNotMatch(partial.detail, /run_unknown input_tokens/);
    assert.match(partial.detail, /run_unknown output_tokens/);
  }
  const totals = { input_tokens: 0, output_tokens: 0 };
  for (const [i, session] of [a, b].entries()) {
    const evidence = JSON.parse(readFileSync(process.argv[i + 4], 'utf8'));
    const manual = reconciled && i === 0;
    if (manual) {
      assert.equal(evidence.attempt, session.attempt_id);
      assert.equal(evidence.session, session.session_handle);
    }
    assert.equal(session.provider, 'agy');
    assert.equal(session.executor_route.model, 'gemini-4-neon-medium');
    const { entries } = one('resource', 'usage', '--run', session.run_id);
    assert.equal(entries.length, 1);
    const [entry] = entries;
    assert.equal(entry.attempt, session.attempt_id);
    assert.equal(entry.authorization_id, balance.authorization_id);
    assert.equal(entry.resource, 'subscription');
    assert.equal(entry.state, manual ? 'reconciled' : 'reported');
    for (const key of Object.keys(totals)) {
      const expected = evidence.usage[key];
      assert.ok(Number.isSafeInteger(expected) && expected >= 0);
      assert.equal(entry.metrics[key], expected, session.attempt_id + ' ' + key);
      totals[key] += expected;
    }
  }
  for (const [key, total] of Object.entries(totals)) {
    const unit = resource.units[key];
    assert.equal(unit.reports, 2);
    assert.equal(unit.unknown, 0);
    assert.equal(unit.reported, total);
    assert.equal(unit.remaining, Math.max(0, unit.allocated - total));
  }
  console.log(JSON.stringify({ attempts: resource.attempts, totals }));
}

if (verified) {
  assert.equal(retry.status, 'verified');
  assert.ok(!retry.timeout && !b.timed_out_after_seconds);
  assert.equal(b.exit_status, 0);
  assert.ok(retry.obligations.length && retry.observations.length);
  assert.ok(retry.observations.every(item => item.outcome === 'pass'));
  assert.deepEqual(new Set(retry.observations.flatMap(item => item.obligations)), new Set(retry.obligations));
  const result = one('project', 'deliverable');
  assert.equal(result.ref, candidate);
  assert.deepEqual(result.test_run, report);
  assert.equal(result.verification_action, retry.action);
} else {
  assert.equal(retry.status, 'unresolved');
  assert.equal(retry.timeout.disposition, 'exhausted');
  assert.equal(retry.timeout.repeats_used, 1);
  assert.ok(!retry.verification);
  const denied = spawnSync('servitor', ['project', 'deliverable'], { encoding: 'utf8' });
  assert.ok(denied.status > 0);
  assert.match(denied.stderr, /Expected one verified result/);
}

const bytes = run('servitor', 'executor', 'get', report.ref);
const header = Buffer.from('commit ' + candidate +
  '\nnode crates.mjs 23 10\nexit 0\nfull=2 loose=3 crates=3\nBinary transport fixture follows\n');
assert.equal(bytes.length, report.bytes);
assert.equal('sha256:' + createHash('sha256').update(bytes).digest('hex'), report.ref);
assert.equal(header.length, 134);
assert.deepEqual(bytes.subarray(0, header.length), header);
for (let i = header.length; i < bytes.length; i++) {
  if (bytes[i] !== ((i - header.length) & 255)) assert.fail('Unexpected binary byte at ' + i);
}
console.log(JSON.stringify({ mode, seconds, candidate, report: report.ref, bytes: bytes.length,
  obligations: retry.obligations.length, observations: retry.observations?.length ?? 0 }));
