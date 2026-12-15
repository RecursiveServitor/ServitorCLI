#!/usr/bin/env node
// Scripted decisions only. Run the actual candidate for evidence. The test
// driver uses different data and independently checks the returned commits.
const assert = require("node:assert/strict");
const fs = require("node:fs");
const { execFileSync, spawnSync } = require("node:child_process");
const { join } = require("node:path");
const env = process.env;
fs.readFileSync(0);
const run = (cmd, ...args) => execFileSync(cmd, args, { encoding: "utf8" });
const ctx = JSON.parse(run(env.SERVITOR_CLI, "executor", "context"));
const { visit, initial_refs: initial, workflow_catalog: catalog } = ctx;
const provider = ctx.executor_route.provider;
const file = name => join(env.FIXTURE, name);
const attempt = { visit, provider, run: ctx.authorization_id, attempt: env.SERVITOR_ATTEMPT_ID,
  launch: env.SERVITOR_RUN_ID, resource: env.SERVITOR_RESOURCE_ID };
assert.equal(attempt.run, env.SERVITOR_AUTHORIZATION_ID);
assert.equal(provider, JSON.parse(env.SERVITOR_EXECUTOR_ROUTE).provider);
fs.appendFileSync(file("attempts"), JSON.stringify(attempt) + "\n");
fs.writeFileSync(env.SERVITOR_USAGE_FILE, '{"calls":1}');
if ((provider === "primary" && visit === "design") ||
    (provider === "reserve" && visit === "implement" && !fs.existsSync(file("restored")))) {
  fs.writeFileSync(env.SERVITOR_QUOTA_FILE,
    JSON.stringify({ version: 1, outcome: "quota_exhausted", not_started: true }));
  process.exit(75);
}

function result(outcome, refs) {
  fs.writeFileSync(env.SERVITOR_RESULT_FILE, JSON.stringify({ outcome, refs }));
  process.exit(0);
}
if (visit === "interpret") {
  const intent = initial.brief;
  if (!initial.base_body && !ctx.refs.answer)
    result("ask", { intent, basis: "Copy accounting affects savings.",
      question: "Count logical bytes per duplicate path or physical space after filesystem sharing?" });
  result("ready", { intent, basis: ctx.refs.answer || initial.base_body,
    deliverables: "An executable ./dupes, USAGE.md and checks in a Git commit." });
}
if (visit === "draft") {
  const previous = initial.base_body;
  const draft = previous ? previous + "\n" + initial.intent :
    [initial.intent, initial.basis, initial.deliverables,
      "Run ./dupes DIR. Report JSON groups with sorted relative files and bytes per file, plus total savings.",
      "Include empty and binary files. Ignore symlinks. Preserve all input paths and contents."].join("\n");
  result("propose", { draft });
}
if (visit === "design" || visit === "decide") {
  if (!catalog.workflows.implementation) {
    const artifact = catalog.examples["software-delivery"].artifact;
    result("change", { proposal: JSON.stringify({ selection: "implementation", expected: null, artifact }) });
  }
  result("ready", { plan: JSON.stringify({ selections: ["implementation"],
    rationale: "Use the installed commit, test and review workflow for this revision." }) });
}
if (visit === "assess") {
  assert.match(JSON.parse(initial.evidence).gap, /boundary/);
  const { artifact, revision } = catalog.workflows.implementation;
  artifact.policy.states.test.delivery_check.obligations.push("minimum");
  artifact.policy.states.test.prompt += " Verify equality at the inclusive minimum and exclusion below it.";
  artifact.policy.states.implement.prompt += " Reuse the submitted commit when only verification is missing.";
  result("change", { rationale: "Add the missing boundary check and retain the candidate.",
    proposal: JSON.stringify({ selection: "implementation", expected: revision, artifact }) });
}
const revised = initial.spec_body.includes("--min-bytes");
const git = (...args) => run("git", ...args).trim();
if (visit === "implement") {
  if (initial.previous) {
    const { candidate } = JSON.parse(initial.evidence).checks.at(-1);
    assert.equal(candidate, git("rev-parse", "fixture-build"));
    result("submitted", { candidate });
  }
  // Match a private implementation checkout. Retain each submission on
  // the fixture's branch and retire only this attempt's clean worktree.
  const project = process.cwd();
  const worktree = file("build-" + attempt.attempt);
  const branch = "fixture-build";
  git("worktree", "add", "-q", ...(revised || ctx.refs.gap ? [worktree, branch] : ["-b", branch, worktree]));
  process.chdir(worktree);
  let source = fs.readFileSync(file("dupes.cjs"), "utf8");
  if (revised) {
    source = source.replace("const minimum = 0;",
      'const minimum = args[0] === "--min-bytes" ? Number(args.splice(0, 2)[1]) : 0;');
  } else if (!ctx.refs.gap) {
    source = source.replace("scan(args[0]);",
      'require("node:child_process").execFileSync("dupes-fixture-index", [args[0]], { env: { PATH: __dirname } });\nscan(args[0]);');
  } else {
    assert.match(ctx.refs.gap, /dupes-fixture-index ENOENT/);
  }
  fs.writeFileSync("dupes", source, { mode: 0o755 });
  const command = revised ? "./dupes [--min-bytes N] DIR" : "./dupes DIR";
  fs.writeFileSync("USAGE.md", command + "\nRecursively groups regular files by exact bytes. Skips symlinks.\n" +
    "JSON savings counts logical bytes for all but one copy per group.\n" +
    (revised ? "Include files at least N bytes long. Default 0.\n" : ""));
  fs.writeFileSync("check.sh", '#!/bin/sh\nset -eu\nd=$(mktemp -d)\ntrap \'rm -rf "$d"\' EXIT\n' +
    "printf abc > \"$d/a\"\ncp \"$d/a\" \"$d/b\"\n./dupes \"$d\" | grep -q '\"savings\":3'\n");
  git("add", "dupes", "USAGE.md", "check.sh");
  git("commit", "-qm", revised ? "Support a minimum size" :
    ctx.refs.gap ? "Remove unavailable index helper" : "Submit initial scanner");
  const candidate = git("rev-parse", "HEAD");
  assert.equal(git("status", "--porcelain"), "");
  process.chdir(project);
  assert.equal(git("rev-parse", branch), candidate);
  git("worktree", "remove", worktree);
  result("submitted", { candidate });
}
assert.equal(env.SERVITOR_READ_ONLY, "1");
const { candidate } = ctx.refs;
assert.equal(candidate, git("rev-parse", "fixture-build"));
// Read-only verification needs no worktree entry or change to the project.
const snapshot = file("verify-" + attempt.attempt);
fs.mkdirSync(snapshot);
const archive = execFileSync("git", ["archive", candidate]);
execFileSync("tar", ["-x", "-C", snapshot], { input: archive });
const control = process.cwd();
process.on("exit", () => {
  process.chdir(control);
  fs.rmSync(snapshot, {recursive: true});
});
const readCandidate = path => git("show", candidate + ":" + path);
const usage = readCandidate("USAGE.md"), executable = readCandidate("dupes");
process.chdir(snapshot);
const { obligations } = ctx.delivery_check;
let detail;
if (visit === "test") {
  const probe = spawnSync("./dupes", [file("probe")], { encoding: "utf8" });
  if (probe.status !== 0) {
    const failure = probe.stderr.match(/spawnSync dupes-fixture-index ENOENT/);
    assert.ok(failure, probe.stderr);
    result("repair", { gap: "Candidate failed with " + failure[0] });
  }
  assert.equal(JSON.parse(probe.stdout).savings, 3);
  run("sh", "check.sh");
  detail = "sh check.sh passed and the probe saved three bytes.";
  if (revised) {
    if (!obligations.includes("minimum"))
      result("unresolved", { gap: "Verification policy lacks the new minimum boundary obligation." });
    for (const [minimum, savings] of [[3, 3], [4, 0]])
      assert.equal(JSON.parse(run("./dupes", "--min-bytes", String(minimum), file("probe"))).savings, savings);
    detail += " Three-byte copies count at 3 and disappear at 4.";
  }
} else {
  assert.equal(visit, "review");
  assert.match(usage, revised ? /--min-bytes/ : /dupes DIR/);
  assert.match(executable, /isFile\(\)/);
  assert.equal(JSON.parse(ctx.refs.delivery).status, "verified");
  detail = "Reviewed the documented command, regular file traversal and passing test receipt.";
}
result("verified", { verification: JSON.stringify({ version: 1, candidate, spec: initial.spec,
  observations: [{ obligations, outcome: "pass", detail }] }) });
