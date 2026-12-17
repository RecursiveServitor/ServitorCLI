#!/usr/bin/env node
// Run as a project provider or as a local stand-in behind the bundled adapter.
const { readFileSync, writeFileSync, appendFileSync } = require("node:fs");
const { execFileSync } = require("node:child_process");
const assert = require("node:assert/strict");
const env = process.env;
readFileSync(0);
const run = (args, input = "") => execFileSync(env.SERVITOR_CLI, args, { input, encoding: "utf8" });
const ctx = JSON.parse(run(["executor", "context"]));
const { visit, initial_refs: initial, workflow_catalog: catalog } = ctx;
const text = "Look north.\n";
const book = "Return a document that says Look north.";
function result(outcome, refs) {
  appendFileSync(env.FIXTURE + "/calls", visit + "\n");
  const wire = process.argv.indexOf("--output-last-message");
  if (wire !== -1) {
    writeFileSync(process.argv[wire + 1], JSON.stringify({ result: { [outcome]: { refs, extra_refs: [] } } }));
    console.log(JSON.stringify({ type: "turn.completed", usage: { input_tokens: 4, output_tokens: 2 } }));
  } else {
    writeFileSync(env.SERVITOR_RESULT_FILE, JSON.stringify({ outcome, refs }));
  }
  process.exit(0);
}
if (visit === "interpret") {
  assert.equal(initial.brief, book);
  result("ready", { contracts: JSON.stringify({ version: 1, entities: [], retired: [] }), authority: JSON.stringify({ version: 1, decisions: [], technical: [] }), intent: book, basis: "Brief", deliverables: "One document" });
}
if (visit === "draft") result("propose", { draft: initial.intent });
assert.equal(initial.spec_body, book);
if (visit === "design") {
  if (!catalog.workflows.implementation) {
    const artifact = catalog.examples["document-delivery"].artifact;
    result("change", { proposal: JSON.stringify({ selection: "implementation", expected: null, artifact }) });
  }
  result("ready", { plan: JSON.stringify({ selections: ["implementation"], rationale: "One document with verification" }) });
}
if (visit === "write") {
  const { ref } = JSON.parse(run(["executor", "put"], text));
  result("submitted", { candidate: ref });
}
if (visit === "review") {
  const { candidate } = ctx.refs;
  const detail = run(["executor", "get", candidate]);
  assert.equal(detail, text);
  if (env.STALL) result("unresolved", { gap: "Insufficient evidence" });
  result("verified", { verification: JSON.stringify({ version: 1, spec: initial.spec, candidate,
    observations: [{ obligations: ctx.delivery_check.obligations, outcome: "pass", detail }] }) });
}
if (visit === "assess") {
  assert.equal(JSON.parse(initial.evidence).gap, "Insufficient evidence");
  result("rest", { rationale: "Retain the gap" });
}
throw Error("Unexpected visit " + visit);
