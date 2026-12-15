#!/usr/bin/env node
// Small-tree fixture. Base64 preserves exact equality including binary input.
const fs = require("node:fs");
const path = require("node:path");
const args = process.argv.slice(2);
const minimum = 0;
if (args.length !== 1 || !Number.isSafeInteger(minimum) || minimum < 0) process.exit(2);
const contents = new Map();
function scan(dir) {
  for (const entry of fs.readdirSync(dir, { withFileTypes: true })) {
    const file = path.join(dir, entry.name);
    if (entry.isDirectory()) scan(file);
    if (!entry.isFile()) continue;
    const bytes = fs.readFileSync(file);
    if (bytes.length < minimum) continue;
    const key = bytes.toString("base64");
    if (!contents.has(key)) contents.set(key, { bytes: bytes.length, files: [] });
    contents.get(key).files.push(path.relative(args[0], file));
  }
}
scan(args[0]);
const groups = [...contents.values()].filter(g => g.files.length > 1);
for (const group of groups) group.files.sort();
const savings = groups.reduce((sum, g) => sum + (g.files.length - 1) * g.bytes, 0);
console.log(JSON.stringify({ groups, savings }));
