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
echo '{"outcome":"ask","refs":{"questions":"Which story?"}}' > "$SERVITOR_RESULT_FILE"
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
  assert.equal(selection, "interview");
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
    if (visit?.state === "awaiting_answer") break;
    await sleep(200);
  }
  assert.equal(visit?.state, "awaiting_answer", errors);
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
