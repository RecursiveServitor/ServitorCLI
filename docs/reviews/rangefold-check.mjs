// Run from an extracted RangeFold candidate with Node.js 24.
import { strict as assert } from "node:assert";
import { spawnSync } from "node:child_process";

let passed = 0;
function check(input, pairs, badLine) {
  const { stdout, stderr, status, error } = spawnSync("./rangefold", [], {
    input, encoding: "utf8", timeout: 5000,
  });
  assert.ifError(error);
  if (badLine !== undefined) {
    assert.equal(status, 2, JSON.stringify(input));
    assert.equal(stdout, "");
    assert.match(stderr, new RegExp("\\bline\\s+" + badLine + "\\b", "i"));
  } else {
    assert.equal(status, 0, stderr);
    assert.equal(stderr, "");
    // Model each minute independently, without sorting or joining intervals.
    const busy = new Uint8Array(1440);
    for (const [a, b] of pairs) busy.fill(1, a, b);
    const ranges = [];
    let start;
    for (let i = 0; i <= busy.length; i++) {
      if (busy[i] && !busy[i - 1]) start = i;
      if (!busy[i] && busy[i - 1]) ranges.push([start, i]);
    }
    const minutes = busy.reduce((total, x) => total + x, 0);
    assert.deepEqual(JSON.parse(stdout), { ranges, minutes });
  }
  passed++;
}

check("", []);
check("\r\n \t \r\n\n", []);
check(" \t0002\t0003 \r\n 000  01\r\n1 2", [[2, 3], [0, 1], [1, 2]]);
check("1439 1440\n0 1\n1 1439\n22 33\n0 1\n", [[0, 1440]]);
check("9 20\n0 10\n2 4\n21 22\n21 22\n", [[0, 20], [21, 22]]);
check("0".repeat(4096) + "1 02", [[1, 2]]);
check("0 1\n".repeat(20000), [[0, 1]]);
for (const invalid of ["4 4", "23 22", "0 1441", "1440 1441", "-1 2", "+2 3",
  "2.0 3", "0x0 5", "0 1e2", "1", "1 2 3", "1,2", "1 2x", "1\u00a02",
  "1\u00002", "1 ٢", "1 ２", "0 " + "9".repeat(1000)]) {
  check("1 2\r\n \t\r\n\n" + invalid + "\nBAD\n", null, 4);
}
check("bad", null, 1);
check("1 2\n".repeat(20000) + "bad", null, 20001);
let seed = 1215;
function random(n) {
  seed = (Math.imul(seed, 1664525) + 1013904223) >>> 0;
  return seed % n;
}
for (let i = 0; i < 100; i++) {
  const pairs = Array.from({length: 1 + random(100)}, () => {
    const start = random(1440);
    return [start, start + 1 + random(Math.min(1440 - start, 1 + i))];
  });
  const input = pairs.map(([a, b]) => " 0" + a + "\t " + b + "\t").join(i % 2 ? "\r\n" : "\n");
  check(input, pairs);
}
console.log(passed + " independent cases passed");
