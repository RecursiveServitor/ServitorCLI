// Run from outside the application checkout after reviewing the exported code.
// Usage: node verify.mjs /path/to/crates.mjs [--sandbox]
import { strict as assert } from 'node:assert';
import { spawnSync } from 'node:child_process';
import { mkdtempSync, openSync, closeSync, readFileSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { resolve } from 'node:path';

const program = resolve(process.argv[2]);
const tmp = mkdtempSync(resolve(tmpdir(), 'crate-check-'));
process.on('exit', () => rmSync(tmp, { recursive: true, force: true }));
let valid = 0, invalid = 0;
function check(args, stdout, stderr, status) {
    const command = [process.execPath, program, ...args];
    if (process.argv[3] === '--sandbox') {
        command.unshift('codex', 'sandbox', '-c', 'sandbox_mode="read-only"', '--');
    }
    const [executable, ...argv] = command;
    // Use ordinary files for capture. Node's default socket pairs are restricted in the sandbox.
    const paths = ['stdout', 'stderr'].map(name => resolve(tmp, name));
    const files = paths.map(path => openSync(path, 'w'));
    const run = spawnSync(executable, argv, { timeout: 10000, stdio: ['ignore', ...files] });
    for (const fd of files) closeSync(fd);
    if (run.error) throw run.error;
    assert.deepEqual([...paths.map(path => readFileSync(path)), run.status],
        [Buffer.from(stdout), Buffer.from(stderr), status], JSON.stringify(args));
}
function pack(n, capacity) {
    // Derive the number of containers first, then count the items in the last one.
    const total = (n + capacity - 1n) / capacity;
    const full = total * capacity === n ? total : total - 1n;
    check([String(n), String(capacity)],
        `full=${full} loose=${n - full * capacity} crates=${total}\n`, '', 0);
    valid++;
}
for (const capacity of [1n, 2n, 3n, 7n, 10n, 31n, 499999n, 500000n, 999999n, 1000000n]) {
    const cases = new Set([0n, 1n, 3n, 20n, 23n, 999999n, 1000000n]);
    for (const k of [1n, 2n, 1000000n / capacity]) {
        for (const delta of [-1n, 0n, 1n]) cases.add(k * capacity + delta);
    }
    for (const n of cases) if (n >= 0n && n <= 1000000n) pack(n, capacity);
}
const bad = [[], ['1'], ['1', '2', '3'], ['0', '0'], ['1', '0']];
for (const value of ['', '00', '01', '-0', '-1', '+1', ' 3', '3 ', '3\n', '3\r', '\t4',
    '4.0', '1e3', '0x10', '1_000', '1,000', '١', '２', '2a', 'NaN', 'Infinity',
    '1000001', '9007199254740993', '9'.repeat(500)]) {
    bad.push([value, '10'], ['23', value]);
}
for (const args of bad) {
    check(args, '', 'Invalid input\n', 2);
    invalid++;
}
console.log(JSON.stringify({ node: process.version, valid, invalid }));
