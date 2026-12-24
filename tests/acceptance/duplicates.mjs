import assert from "node:assert/strict";
import { execFileSync, spawn } from "node:child_process";
import { once } from "node:events";
import * as fs from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { test } from "node:test";
import { setTimeout as sleep } from "node:timers/promises";
import { bounded, cli, startServer } from "../web/fixture.mjs";

const brief = "Build a command-line tool that recursively finds duplicate files in a directory, groups them by identical content, and reports how much disk space could be recovered. It must never modify files.";
const answer = "Count logical bytes for all but one path in each group, regardless of filesystem sharing.";
const amendment = "Add --min-bytes N to include only files at least N bytes long. Default to zero.";
const read = file => fs.readFileSync(file, "utf8");
const lines = data => data.trim().split("\n").filter(Boolean).map(line => JSON.parse(line));

function configure(root, cwd, call) {
  const script = read(new URL("./duplicates-provider.cjs", import.meta.url));
  const executable = (file, body) => fs.writeFileSync(file, body, {mode: 0o700});
  // Like atd, return a receipt without tying the worker to the submission timeout.
  executable(join(root, "at"), "#!/bin/sh\nset -e\nsetsid -f sh <&0 >/dev/null 2>&1\necho 'job 1 at now' >&2\n");
  executable(join(root, "adapter"), script);
  fs.copyFileSync(new URL("./dupes.cjs", import.meta.url), join(root, "dupes.cjs"));
  fs.mkdirSync(join(root, "probe"));
  for (const name of ["a", "b"]) fs.writeFileSync(join(root, "probe", name), "abc");
  const [receipt] = call("init", "--provider", "primary", "--subscription", "--executable", join(root, "adapter"));
  const path = name => join(cwd, ".servitor", name);
  const save = (name, data) => fs.writeFileSync(path(name + ".json"), JSON.stringify(data));
  for (const name of ["reserve", "desk"]) executable(path("providers/" + name), script);
  save("executors", {version: 1, executors: {
    default: {providers: [{provider: "primary"}, {provider: "reserve"}]},
    intake: {providers: [{provider: "desk"}]}
  }});
  const providers = {primary: "one", reserve: "two", desk: "three"};
  save("resources", {version: 1, providers, resources: {one: {}, two: {}, three: {}},
    reports: {primary: ["calls"], reserve: ["calls"], desk: ["calls"]}});
  save("run-defaults", {version: 1, grants: Object.fromEntries(
    Object.values(providers).map(key => [key, {access: "subscription"}]))});
  // Keep intake independent so a second objective can proceed during the outage.
  for (const [name, state] of [["telos", "interpret"], ["spec", "draft"]]) {
    const artifact = JSON.parse(read(path("workflows/" + name + ".json")));
    artifact.policy.states[state].executor_profile = "intake";
    save("workflows/" + name, artifact);
  }
  const before = receipt.installed.map(name => read(path(name)));
  assert.deepEqual(call("init")[0].installed, []);
  assert.deepEqual(receipt.installed.map(name => read(path(name))), before);
  return receipt.installed;
}

// Compare names, types, inode identities, bytes and write times after each scan.
// Reads may affect atime. Do not follow symlinks, even when taking the snapshot.
function snapshot(dir, relative = ".") {
  const name = join(dir, relative);
  const stat = fs.lstatSync(name, {bigint: true});
  const {mode, ino, mtimeNs} = stat;
  const data = stat.isSymbolicLink() ? fs.readlinkSync(name) :
    stat.isDirectory() ? fs.readdirSync(name).sort().map(child => snapshot(dir, join(relative, child))) :
      fs.readFileSync(name);
  return {relative, mode, ino, mtimeNs, data};
}

function verifyCommit(options, root, ref, amended) {
  const cwd = join(root, ref);
  fs.mkdirSync(cwd);
  const archive = execFileSync("git", ["archive", ref], {...options, encoding: "buffer"});
  execFileSync("tar", ["-x"], {...options, cwd, input: archive});
  assert.deepEqual(fs.readdirSync(cwd).sort(), ["USAGE.md", "check.sh", "dupes"]);
  assert.match(read(join(cwd, "USAGE.md")), amended ? /--min-bytes/ : /dupes DIR/);
  execFileSync("sh", ["check.sh"], {...options, cwd});

  const tree = join(root, "independent " + ref);
  fs.mkdirSync(join(tree, "nested"), {recursive: true});
  const empty = {bytes: 0, files: ["empty", "nested/empty"]};
  const binary = {bytes: 3, files: ["binary", "nested/binary"]};
  const text = {bytes: 5, files: ["a copy", "nested/a", "z"]};
  for (const group of [empty, binary, text]) {
    const data = group === binary ? Buffer.from([255, 0, 127]) : group === text ? "hello" : "";
    for (const file of group.files) fs.writeFileSync(join(tree, file), data);
  }
  fs.writeFileSync(join(tree, "same length"), "world");
  fs.writeFileSync(join(tree, "nested/unique"), "unique");
  fs.symlinkSync("binary", join(tree, "link"));
  fs.symlinkSync("nested", join(tree, "directory link"));
  const before = snapshot(tree);
  const results = [];
  function scan(args, groups, savings) {
    const output = JSON.parse(execFileSync("./dupes", [...args, tree], {...options, cwd}));
    assert.deepEqual(snapshot(tree), before);
    const order = (a, b) => a.bytes - b.bytes;
    assert.deepEqual(output.groups.sort(order), groups);
    assert.equal(output.savings, savings);
    results.push({args, groups: output.groups, savings: output.savings});
  }
  scan([], [empty, binary, text], 13);
  if (amended) {
    scan(["--min-bytes", "0"], [empty, binary, text], 13);
    scan(["--min-bytes", "3"], [binary, text], 13);
    scan(["--min-bytes", "4"], [text], 10);
    scan(["--min-bytes", "6"], [], 0);
  }
  return results;
}

function reconcile(call, attempts, runs, launch) {
  const usage = call("resource", "usage")[0].entries;
  const history = runs.flatMap(id => call("authorization", "launches", "--id", id));
  assert.equal(usage.length, attempts.length);
  assert.equal(history.length, attempts.length);
  assert.equal(new Set(attempts.map(a => a.attempt)).size, attempts.length);
  const receipts = attempts.map(a => {
    const entry = usage.find(row => row.attempt === a.attempt);
    const item = history.find(row => row.attempt_id === a.attempt);
    assert.equal(a.resource, {desk: "three", primary: "one", reserve: "two"}[a.provider]);
    assert.deepEqual([entry.authorization_id, entry.run, entry.provider, entry.resource, entry.state, entry.metrics],
      [a.run, a.launch, a.provider, a.resource, "reported", {calls: 1}]);
    assert.deepEqual([item.authorization_id, item.launch_id, item.provider, item.resource, item.usage_state, item.metrics],
      [a.run, a.launch, a.provider, a.resource, "reported", {calls: 1}]);
    assert.deepEqual(item.executor_route, {provider: a.provider, profile: a.provider === "desk" ? "intake" : "default"});
    assert.equal(item.state, "finished");
    return {...a, exit: item.exit_status};
  });
  const forRun = id => receipts.filter(a => a.run === id);
  const [first, second] = runs.map(forRun);
  assert.deepEqual(first.map(a => a.visit), ["interpret", "interpret", "draft", "design", "design",
    "design", "implement", "implement", "test", "implement", "test", "review"]);
  assert.deepEqual(second.map(a => a.visit), ["interpret", "draft", "design", "implement", "test",
    "assess", "decide", "implement", "test", "review"]);
  const routes = id => receipts.filter(a => a.launch === id).map(a => [a.provider, a.exit]);
  assert.deepEqual(routes(first[3].launch), [["primary", 75], ["reserve", 0]]);
  assert.deepEqual(routes(launch), [["reserve", 75], ["reserve", 0]]);
  assert.equal(receipts.filter(a => a.exit !== 0).length, 2);
  return receipts;
}

test("duplicate files from intake through two verified revisions", {timeout: 180000}, async t => {
  const root = fs.mkdtempSync(join(tmpdir(), "servitor-duplicates-"));
  const cwd = join(root, "project");
  fs.mkdirSync(cwd);
  const env = {...process.env, PATH: root + ":" + process.env.PATH, FIXTURE: root,
    XDG_STATE_HOME: join(root, "state"), GIT_CONFIG_GLOBAL: "/dev/null",
    GIT_AUTHOR_DATE: "2026-12-15T00:00:00Z", GIT_COMMITTER_DATE: "2026-12-15T00:00:00Z"};
  for (const key of Object.keys(env)) if (key.startsWith("SERVITOR_")) delete env[key];
  const options = {cwd, env, encoding: "utf8", timeout: 15000};
  const call = (...args) => lines(execFileSync(cli, args, options));
  const git = (...args) => execFileSync("git", args, options).trim();
  const attempts = () => lines(read(join(root, "attempts")));
  let controller, server, errors = "";
  t.after(async () => {
    if (controller && controller.exitCode === null && controller.signalCode === null) {
      const stopped = once(controller, "exit");
      controller.kill();
      await bounded(stopped, 5000, "Controller did not stop");
    }
    await server?.stop();
    fs.rmSync(root, {recursive: true, force: true});
  });
  const start = () => {
    controller = spawn(cli, ["start", "--interval", "1"], {cwd, env, stdio: ["ignore", "ignore", "pipe"]});
    controller.stderr.on("data", bytes => errors += bytes);
  };
  const drain = async () => {
    const stopped = once(controller, "exit");
    call("drain");
    assert.equal((await bounded(stopped, 10000, "Drain did not finish"))[0], 0, errors);
  };
  const waitFor = async check => {
    const until = Date.now() + 50000;
    do {
      assert.equal(controller.exitCode, null, errors);
      const value = check();
      if (value) return value;
      await sleep(350);
    } while (Date.now() < until);
    assert.fail(errors + JSON.stringify(call("status")).slice(-3000));
  };
  git("init", "-q", "-b", "private");
  git("config", "user.name", "Fixture");
  git("config", "user.email", "fixture@example.org");
  git("commit", "--allow-empty", "-qm", "Baseline");
  const baseline = git("rev-parse", "HEAD");
  const installed = configure(root, cwd, call);
  start();
  server = await startServer(cwd, env);
  const get = async name => (await fetch(server.url + "/api/" + name)).json();
  const {project} = await get("graph");
  const post = async (name, body) => {
    const response = await fetch(server.url + "/api/" + name, {method: "POST",
      headers: {origin: server.url, "content-type": "application/json", "x-servitor-project": project},
      body: JSON.stringify(body)});
    const result = await response.json();
    assert.ok(response.ok, JSON.stringify(result));
    return result;
  };
  const submit = async (operation_id, text, spec) => {
    const {triggers: [{selection, trigger, revision}]} = await get("composer");
    return post("composer", {selection, trigger, revision, text, spec, operation_id});
  };
  const decision = async () => {
    const {id} = await waitFor(() => call("workflow", "decision", "list", "--open")[0]);
    return {id, ...await get("decisions/" + id)};
  };
  const respond = (item, operation_id, choice, text) => post("decisions/" + item.id + "/response",
    {expected: item.visit, operation_id, choice, text, subject: item.request.subject});
  const events = () => call("executor", "events");
  const published = () => call("telos", "event", "list");
  const verified = spec => waitFor(() =>
    call("project", "deliveries", "--spec", spec).find(report => report.status === "verified"));

  const first = await submit("first", brief);
  const question = await decision();
  assert.match(question.request.prompt, /logical bytes/);
  await server.stop();
  server = await startServer(cwd, env);
  assert.deepEqual(await decision(), question);
  await respond(question, "accounting", "answer", answer);
  const approval = await decision();
  const original = approval.request.preview;
  assert.ok(original.startsWith(brief + "\n" + answer));
  assert.deepEqual(published(), []);
  assert.deepEqual(attempts().map(a => a.visit), ["interpret", "interpret", "draft"]);
  await respond(approval, "agree", "approve");
  const outage = await waitFor(() => call("executor", "availability")[0]);
  assert.equal(outage.executor, "default");
  assert.equal(outage.affected.length, 1);
  const [{instance, authorization_id, launch_id}] = outage.affected;
  assert.equal(authorization_id, first.authorization_id);
  assert.deepEqual(outage.resources, ["one", "two"]);
  const parked = () => call("action", "list", "--instance", instance)
    .find(action => action.state === "admission_wait" && action.data.launch_id === launch_id);
  await waitFor(parked);
  const spec = published()[0].subject;
  await drain();
  call("resume");
  start();
  call("executor", "recheck");
  const second = await submit("amend", amendment, spec);
  assert.notEqual(first.authorization_id, second.authorization_id);
  const revision = await decision();
  assert.equal(revision.request.preview, original + "\n" + amendment);
  assert.ok(parked());
  assert.deepEqual(events(), [outage]);
  assert.deepEqual(attempts().filter(a => a.run === second.authorization_id).map(a => [a.visit, a.provider]),
    [["interpret", "desk"], ["draft", "desk"]]);
  assert.equal(attempts().filter(a => a.launch === launch_id).length, 1);
  fs.writeFileSync(join(root, "restored"), "");
  execFileSync(cli, ["resource", "observe", "reserve"], {...options,
    input: JSON.stringify({version: 1, state: "available", observed_at: Math.floor(Date.now()/1000)})});
  const one = await verified(spec);
  assert.deepEqual(events().map(e => e.event), ["exhausted", "recovered"]);
  await respond(revision, "approve-amendment", "approve");
  await server.stop();
  server = null;
  const amended = await waitFor(() => published().find(e => e.subject !== spec)?.subject);
  assert.equal(amended, spec.replace(/:1$/, ":2"));
  const two = await verified(amended);
  await drain();
  // A containing branch retains the first receipt, but only its current
  // tip can be offered as a workspace. Every other field must stay fixed.
  const mappings = report => report.workflows[0].deliverable.git.workspace_mappings;
  for (const report of [one, two]) {
    const {ref} = report.workflows[0].deliverable;
    assert.deepEqual(mappings(report), [{branch: "fixture-build", options: [
      "--repository", "app=" + cwd, "--branch", "app=fixture-build", "--expect-commit", "app=" + ref
    ]}]);
  }
  const retained = structuredClone(one);
  retained.workflows[0].deliverable.git.workspace_mappings = [];
  assert.deepEqual(call("project", "deliveries", "--spec", spec), [retained]);
  assert.deepEqual(call("workflow", "decision", "list").map(d => d.response.choice),
    ["answer", "approve", "approve"]);
  assert.deepEqual(call("project", "subscriptions").filter(s => s.state === "started")
    .map(s => s.selection).sort(), ["improvement", "setup", "setup"]);
  assert.deepEqual(call("executor", "availability"), []);
  assert.deepEqual(events().map(e => e.event), ["exhausted", "recovered"]);
  assert.equal(published().length, 2);
  const runs = [first.authorization_id, second.authorization_id];
  const specs = [original, revision.request.preview];
  const states = runs.map((id, i) => {
    const [report, decision] = i ? [two, revision] : [one, approval];
    const [, , specId, number] = report.spec.split(":");
    const [publishedSpec] = call("telos", "spec", "show", "--id", specId, "--revision", number);
    assert.equal(publishedSpec.body, specs[i]);
    assert.equal(report.approval, decision.id);
    assert.equal(report.workflows.length, 1);
    assert.equal(report.workflows[0].authorization_id, id);
    const [{mode, state, revision: version}] = call("authorization", "show", "--id", id);
    assert.deepEqual([mode, state, version], ["measured", "active", 1]);
    return {id, mode, state, version};
  });
  const a = one.workflows[0], b = two.workflows[0];
  assert.deepEqual([a.selection, b.previous.selection, b.selection],
    ["implementation", "implementation", "implementation"]);
  const statuses = workflow => workflow.checks.map(check => check.status);
  assert.deepEqual(statuses(a), ["repair", "verified", "verified"]);
  assert.match(a.checks[0].gap, /dupes-fixture-index ENOENT/);
  assert.notEqual(a.checks[0].candidate, a.deliverable.ref);
  assert.equal(a.checks[0].basis, launch_id);
  assert.equal(b.previous.authorization_id, runs[1]);
  assert.equal(b.previous.revision, a.revision);
  assert.equal(b.previous.artifact_digest, a.artifact_digest);
  assert.notEqual(b.revision, a.revision);
  assert.deepEqual(statuses(b.previous), ["unresolved"]);
  assert.match(b.previous.gap, /boundary/);
  assert.equal(b.previous.checks[0].candidate, b.deliverable.ref);
  assert.deepEqual(statuses(b), ["verified", "verified"]);
  assert.ok(b.checks[0].obligations.includes("minimum"));
  assert.equal(git("rev-parse", b.deliverable.ref + "^"), a.deliverable.ref);
  assert.equal(git("rev-parse", "HEAD"), baseline);
  assert.equal(git("rev-parse", "fixture-build"), b.deliverable.ref);
  assert.equal(git("worktree", "list", "--porcelain").split("\n").filter(l => l.startsWith("worktree ")).length, 1);
  assert.deepEqual(fs.readdirSync(root).filter(name => /^(build|verify)-/.test(name)), []);
  for (const check of [...a.checks, ...b.previous.checks, ...b.checks]) {
    git("merge-base", "--is-ancestor", check.candidate, "fixture-build");
  }
  const receipts = reconcile(call, attempts(), runs, launch_id);
  const checks = [a, b].map((workflow, index) => {
    const {ref} = workflow.deliverable;
    assert.deepEqual(workflow.checks.slice(-2).map(c => [c.visit, c.candidate]),
      [["test", ref], ["review", ref]]);
    return verifyCommit(options, root, ref, index === 1);
  });
  // Let an independent candidate query the two settled deliveries using
  // the stable controller's project, including the superseded workflow.
  if (process.env.U18_HISTORY_CLI) {
    const args = ["project", "deliveries", "--spec-id", spec.split(":")[2]];
    const history = lines(execFileSync(process.env.U18_HISTORY_CLI, args, options));
    assert.deepEqual(history, [retained, two]);
    assert.deepEqual(call("project", "deliveries"), [retained, two]);
  }
  if (process.env.U18_EVIDENCE) {
    const journal = events().map(({event, sequence, executor, resources, affected}) =>
      ({event, sequence, executor, resources, affected}));
    fs.writeFileSync(process.env.U18_EVIDENCE, JSON.stringify({
      installed, specs, deliveries: [retained, two], checks, journal, states, receipts
    }, null, 2) + "\n");
  }
});
