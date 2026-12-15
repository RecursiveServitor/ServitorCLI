// External acceptance check. Build state with the stable controller, then
// query that same project with a separately extracted candidate.
import assert from "node:assert/strict";
import {spawnSync} from "node:child_process";
import {randomUUID} from "node:crypto";
import {mkdtempSync, rmSync, writeFileSync} from "node:fs";
import {tmpdir} from "node:os";
import {join, resolve} from "node:path";

assert.equal(process.argv.length, 4, "usage: node check-history.mjs CONTROLLER_CLI CANDIDATE_CLI");
const [controller, candidate] = process.argv.slice(2).map(p => resolve(p));
const cwd = mkdtempSync(join(tmpdir(), "delivery-history-"));
const env = {HOME: cwd, PATH: "/usr/bin:/bin", XDG_STATE_HOME: join(cwd, "state")};

function invoke(cli, args) {
  const result = spawnSync(cli, args, {cwd, env, encoding: "utf8"});
  if (result.error) throw result.error;
  assert.equal(result.signal, null);
  return result;
}
function rows(cli, ...args) {
  const {status, stdout, stderr} = invoke(cli, args);
  assert.equal(status, 0, args.join(" ") + "\n" + stderr.split("\n")[0]);
  return stdout.split("\n").filter(Boolean).map(line => JSON.parse(line));
}
const one = (...args) => rows(controller, ...args)[0];
const put = (name, value) => writeFileSync(join(cwd, name), JSON.stringify(value));

function approve(instance, id) {
  one("workflow", "instance", "start", "--definition", "proof", "--revision", "1", "--id", instance);
  const subject = "Approved text for " + instance;
  put("question", {prompt: "Approve?", subject, preview: subject, choices: [
    {id: "approve", label: "Publish", edge: "accept", bind_subject: "candidate"}
  ]});
  const q = one("workflow", "decision", "request", "--id", instance, "--expected", "0", "--file", "question");
  put("answer", {expected: q.visit, subject, operation_id: "answer-" + instance, choice: "approve"});
  one("workflow", "decision", "respond", "--id", q.id, "--file", "answer");
  const visit = ["--id", instance, "--expected", "1", "--operation-id", instance, "--name", "publish"];
  one("workflow", "transition", "reserve", ...visit);
  writeFileSync(join(cwd, "body"), subject);
  const target = id ? ["--id", id, "--expected", "1"] : ["--title", "Same title"];
  const spec = one("telos", "spec", "publish", ...target, "--body-file", "body", "--source-instance",
    instance, "--source-visit", "1", "--source-approval", q.id, "--operation-id", instance);
  one("workflow", "transition", "apply", ...visit);
  return spec.id;
}

try {
  put("publisher", {initial: "review", states: ["review", "release", "done"], terminal: ["done"],
    transitions: [{from: "review", name: "accept", to: "release", requires: ["candidate"]},
      {from: "release", name: "publish", to: "done"}]});
  one("workflow", "definition", "publish", "--id", "proof", "--expected", "0", "--file", "publisher");
  const id = approve("original");
  const other = approve("unrelated");
  assert.equal(approve("amendment", id), id);
  writeFileSync(join(cwd, "body"), "No approval");
  one("telos", "spec", "publish", "--id", id, "--expected", "2", "--body-file", "body");

  const query = ["project", "deliveries"];
  const all = rows(controller, ...query);
  assert.deepEqual(all.map(r => r.spec), ["telos:spec:" + id + ":1", "telos:spec:" + other + ":1",
    "telos:spec:" + id + ":2"]);
  assert.ok(all.every(r => r.status === "incomplete"));
  const view = (...args) => rows(candidate, ...query, ...args);
  assert.deepEqual(view(), all);
  assert.deepEqual(view("--spec", all[0].spec), [all[0]]);
  assert.deepEqual(view("--spec-id", id), [all[0], all[2]]);
  assert.deepEqual(view("--spec-id", other), [all[1]]);
  assert.deepEqual(view("--spec-id", randomUUID()), []);
  for (const args of [["--spec-id", id, "--spec", all[0].spec], ["--spec-id", id.slice(0, 8)],
                      ["--spec-id", all[0].spec], ["--spec-id", ""]]) {
    const {status, stdout, stderr} = invoke(candidate, [...query, ...args]);
    assert.notEqual(status, 0);
    assert.equal(stdout, "");
    assert.ok(stderr.trim());
  }
  assert.deepEqual(rows(controller, ...query), all);
  console.log("Delivery history checks passed");
} finally {
  rmSync(cwd, {recursive: true, force: true});
}
