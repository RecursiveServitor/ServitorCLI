import assert from "node:assert/strict";
import { execFileSync, spawn, spawnSync } from "node:child_process";
import { once } from "node:events";
import { existsSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { test } from "node:test";
import { setTimeout as sleep } from "node:timers/promises";
import { bounded, cli, startServer } from "./fixture.mjs";

test("init, start, run and web share one project and controller", { timeout: 60000 }, async t => {
  const cwd = mkdtempSync(join(tmpdir(), "servitor-bootstrap-"));
  const env = { ...process.env, PATH: cwd + ":" + process.env.PATH,
    XDG_STATE_HOME: join(cwd, "state"), FIXTURE: cwd };
  for (const key of Object.keys(env)) if (key.startsWith("SERVITOR_")) delete env[key];
  const options = { cwd, env, encoding: "utf8", timeout: 10000, stdio: ["ignore", "pipe", "pipe"] };
  const call = (...args) => execFileSync(cli, args, options).trim().split("\n").filter(Boolean).map(line => JSON.parse(line));
  const script = (name, body) => writeFileSync(join(cwd, name), "#!/bin/sh\nset -eu\n" + body, {mode: 0o700});
  let controller, server;
  t.after(async () => {
    if (controller && controller.exitCode === null && controller.signalCode === null) {
      const stopped = once(controller, "exit");
      controller.kill();
      await bounded(stopped, 5000, "Controller did not stop");
    }
    await server?.stop();
    rmSync(cwd, {recursive: true, force: true});
  });
  script("at", "sh || :\necho 'job 1 at now' >&2\n");
  script("codex", "exit 91\n");
  script("custom", `cat >/dev/null
echo "$SERVITOR_RUN_ID" >> "$FIXTURE/calls"
echo '{"outcome":"ask","refs":{"question":"Which story?","intent":"Summarize","basis":"Brief"}}' > "$SERVITOR_RESULT_FILE"
`);
  const [init] = call("init", "--provider", "writer", "--executable", "custom");
  assert.equal(init.project, cwd);
  assert.deepEqual(call("init")[0].installed, []);
  assert.ok(!existsSync(join(cwd, "calls")));
  server = await startServer(cwd, env);
  const get = async name => (await fetch(server.url + "/api/" + name)).json();
  const { project } = await get("graph");
  const { triggers: [entry] } = await get("composer");
  const { selection, trigger, revision } = entry;
  assert.equal(selection, "telos");
  const response = await fetch(server.url + "/api/composer", {
    method: "POST",
    headers: { origin: server.url, "content-type": "application/json", "x-servitor-project": project },
    body: JSON.stringify({ selection, trigger, revision, operation_id: "first", text: "Summarize a story" }),
  });
  const result = await response.json();
  assert.ok(response.ok, JSON.stringify(result));
  await server.stop();
  server = null;
  controller = spawn(cli, ["start", "--interval", "1"], { cwd, env, stdio: ["ignore", "ignore", "pipe"] });
  let errors = "";
  controller.stderr.on("data", bytes => errors += bytes);
  let visit;
  for (let i=0; i<80; i++) {
    assert.equal(controller.exitCode, null, errors);
    [visit] = call("workflow", "instance", "list", "--id", result.id);
    if (visit?.state === "clarify") break;
    await sleep(200);
  }
  assert.equal(visit?.state, "clarify", errors);
  const other = spawnSync(cli, ["run", "--interval", "1"], options);
  assert.match(other.stderr, /controller is already running/);
  const launch = readFileSync(join(cwd,"calls"), "utf8").trim();
  assert.match(launch, /^[a-f0-9-]{36}$/);
  assert.equal(call("run", "show", launch)[0].state, "finished");
  assert.equal(call("run", "sessions", launch)[0].executor_route.provider, "writer");
  assert.equal(call("run", "progress", launch)[0].attempt.provider, "writer");
  server = await startServer(cwd, env);
  const graph = await get("graph");
  assert.equal(graph.project, project);
  assert.ok(graph.nodes.some(node => node.key === result.node));
  const stopped = once(controller,"exit");
  call("drain");
  assert.equal((await bounded(stopped, 5000, "Drain did not stop start"))[0], 0);
  assert.ok((await get("graph")).controller.paused);
  assert.equal(call("run")[0].status, "drained");
});

function renameWorkflows(cwd) {
  const file = join(cwd, ".servitor/workflows.json");
  const registry = JSON.parse(readFileSync(file));
  const names = { telos: "intent", explore: "sketch", work: "assignment", spec: "proposal", setup: "strategy", improvement: "revision" };
  const workflows = {};
  for (const [name, path] of Object.entries(registry.workflows)) {
    const artifact = JSON.parse(readFileSync(join(cwd, path)));
    artifact.id = names[name];
    for (const stage of Object.values(artifact.policy.states)) {
      if (stage.handoff) for (const target of stage.handoff.targets ?? [stage.handoff])
        target.selection = names[target.selection] ?? target.selection;
      if (stage.workflow_install)
        stage.workflow_install.selections = stage.workflow_install.selections.map(s => names[s] ?? s);
    }
    const dest = ".servitor/workflows/" + artifact.id + ".json";
    writeFileSync(join(cwd, dest), JSON.stringify(artifact));
    workflows[artifact.id] = dest;
    rmSync(join(cwd, path));
  }
  registry.workflows = workflows;
  registry.entry_points.brief = names.telos;
  registry.installation.revision = registry.installation.improvement;
  delete registry.installation.improvement;
  delete registry.examples["software-delivery"];
  rmSync(join(cwd, ".servitor/examples/software-delivery.json"));
  writeFileSync(file, JSON.stringify(registry));
}

for (const renamed of [false, true]) {
  const name = renamed ? "renamed workflows in an existing checkout" : "default starter outside Git";
  test(name + " can act on the first approved Spec", { timeout: 120000 }, async t => {
    const cwd = mkdtempSync(join(tmpdir(), "servitor-starter-"));
    const env = { ...process.env, PATH: cwd + ":" + process.env.PATH,
      XDG_STATE_HOME: join(cwd, "state"), FIXTURE: cwd, STALL: renamed ? "1" : "" };
    for (const key of Object.keys(env)) if (key.startsWith("SERVITOR_")) delete env[key];
    const options = { cwd, env, encoding: "utf8", timeout: 15000, stdio: ["ignore", "pipe", "pipe"] };
    const call = (...args) => execFileSync(cli, args, options).trim().split("\n").filter(Boolean).map(line => JSON.parse(line));
    const provider = readFileSync(new URL("./starter-provider.cjs", import.meta.url));
    writeFileSync(join(cwd, "at"), "#!/bin/sh\nsh || :\necho 'job 1 at now' >&2\n", {mode: 0o700});
    writeFileSync(join(cwd, "codex"), renamed ? "#!/bin/sh\nexit 91\n" : provider, {mode: 0o700});
    let controller, server, errors = "";
    t.after(async () => {
      if (controller && controller.exitCode === null && controller.signalCode === null) {
        const stopped = once(controller, "exit");
        controller.kill();
        await bounded(stopped, 5000, "Controller did not stop");
      }
      await server?.stop();
      rmSync(cwd, {recursive: true, force: true});
    });
    if (renamed) {
      execFileSync("git", ["init", "-q"], options);
      writeFileSync(join(cwd, "existing"), "unchanged");
      writeFileSync(join(cwd, "adapter"), provider, {mode: 0o700});
      call("init", "--provider", "writer", "--executable", "adapter", "--subscription");
      renameWorkflows(cwd);
      assert.deepEqual(call("init")[0].installed, []);
    } else {
      assert.equal(call("init")[0].preset, "codex");
    }
    assert.ok(!existsSync(join(cwd, "calls")));
    controller = spawn(cli, ["start", "--interval", "1"], { cwd, env, stdio: ["ignore", "ignore", "pipe"] });
    controller.stderr.on("data", bytes => errors += bytes);
    const waitFor = async check => {
      for (let i=0; i<100; i++) {
        assert.equal(controller.exitCode, null, errors);
        const value = check();
        if (value) return value;
        await sleep(350);
      }
      assert.fail(errors + JSON.stringify(call("status")));
    };
    server = await startServer(cwd, env);
    const get = async name => (await fetch(server.url + "/api/" + name)).json();
    const { project } = await get("graph");
    const post = async (name, body) => {
      const response = await fetch(server.url + "/api/" + name, { method: "POST",
        headers: { origin: server.url, "content-type": "application/json", "x-servitor-project": project },
        body: JSON.stringify(body) });
      const result = await response.json();
      assert.ok(response.ok, JSON.stringify(result));
      return result;
    };
    const { triggers: [{ selection, trigger, revision }] } = await get("composer");
    assert.equal(selection, renamed ? "intent" : "telos");
    const text = "Return a document that says Look north.";
    const submitted = await post("composer", { selection, trigger, revision, text, operation_id: "book" });
    assert.ok(submitted.authorization_id);
    const question = await waitFor(() => call("workflow", "decision", "list", "--open")[0]);
    const decision = await get("decisions/" + question.id);
    assert.equal(decision.request.preview, text);
    assert.equal(call("telos", "event", "list").length, 0);
    await post("decisions/" + question.id + "/response", { expected: decision.visit,
      operation_id: "agree", choice: "approve", subject: decision.request.subject });
    await server.stop();
    server = null;
    await waitFor(() => call("workflow", "instance", "list").find(v =>
      v.state === (renamed ? "resting" : "delivered")));
    const [report] = call("project", "deliveries");
    assert.equal(report.status, renamed ? "incomplete" : "verified");
    assert.equal(report.workflows[0].authorization_id, submitted.authorization_id);
    if (!renamed) {
      const ref = report.workflows[0].deliverable.ref;
      assert.equal(execFileSync(cli, ["executor", "get", ref], options), "Look north.\n");
      assert.ok(!existsSync(join(cwd, ".git")));
    } else {
      assert.equal(readFileSync(join(cwd, "existing"), "utf8"), "unchanged");
      assert.notEqual(spawnSync("git", ["rev-parse", "--verify", "HEAD"], options).status, 0);
    }
    const starts = call("project", "subscriptions").filter(s => s.state === "started");
    assert.deepEqual(starts.map(s => s.selection).sort(), renamed ? ["revision", "strategy"] : ["setup"]);
    assert.deepEqual(readFileSync(join(cwd, "calls"), "utf8").trim().split("\n"),
      ["interpret", "draft", "design", "design", "write", "review", ...(renamed ? ["assess"] : [])]);
    const stopped = once(controller, "exit");
    call("drain");
    assert.equal((await bounded(stopped, 5000, "Drain did not finish"))[0], 0);
    const registry = readFileSync(join(cwd, ".servitor/workflows.json"), "utf8");
    assert.deepEqual(call("init")[0].installed, []);
    assert.equal(readFileSync(join(cwd, ".servitor/workflows.json"), "utf8"), registry);
    assert.deepEqual(call("project", "deliveries"), [report]);
  });
}
