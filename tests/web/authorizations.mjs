import assert from "node:assert/strict";
import { execFileSync } from "node:child_process";
import { existsSync, mkdirSync, mkdtempSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { test } from "node:test";
import { runSubjects } from "../../web/public/run-inspector.js";
import { cli, startServer } from "./fixture.mjs";

const grant = { resource: "pool", unit: "credits", amount: 5 };
const trial = { operation_id: "trial", objective: "Review ændringer", mode: "measured", allocations: [grant] };
const routes = {
  version: 1, resources: { pool: { max_parallel: 2 }, spare: {} },
  providers: { beta: "pool", alpha: "pool", other: "pool" },
  reports: { alpha: ["credits", "tokens"], beta: ["tokens"] },
};

function fixture(t) {
  const root = mkdtempSync(join(tmpdir(), "servitor-runs-"));
  const env = { ...process.env, XDG_STATE_HOME: join(root, "state"), PATH: root + ":" + process.env.PATH };
  for (const key of Object.keys(env)) if (key.startsWith("SERVITOR_")) delete env[key];
  const servers = new Set();
  t.after(async () => {
    try { await Promise.all([...servers].map((server) => server.stop())); }
    finally { rmSync(root, { recursive: true, force: true }); }
  });
  return async (name = "project") => {
    const cwd = join(root, name);
    mkdirSync(join(cwd, ".servitor", "providers"), { recursive: true });
    const server = await startServer(cwd, env);
    servers.add(server);
    const { url } = server;
    const { project } = await (await fetch(url + "/api/graph")).json();
    assert.ok(project);
    const headers = { origin: url, "content-type": "application/json", "x-servitor-project": project };
    const send = (path, data, changes = {}) => fetch(url + "/api/" + path, data === undefined ? {} : {
      method: "POST", headers: { ...headers, ...changes }, body: JSON.stringify(data),
    });
    async function request(path, data, status = 200, changes) {
      const response = await send(path, data, changes);
      const result = await response.json();
      assert.equal(response.status, status, path + " " + JSON.stringify(result));
      assert.equal(response.headers.get("cache-control"), "no-store");
      return result;
    }
    return {
      cwd, root, env, project, send, request,
      configure(config) { writeFileSync(join(cwd, ".servitor/resources.json"), JSON.stringify(config)); },
      async stop() { await server.stop(); servers.delete(server); },
    };
  };
}

test("resource discovery reads provider declarations without opening the meter", async (t) => {
  const p = await fixture(t)();
  const db = join(p.env.XDG_STATE_HOME, "servitor/runs.sqlite3");
  assert.deepEqual(await p.request("resources"), []);
  assert.deepEqual(await p.request("run-defaults"), {});
  assert.deepEqual(await p.request("availability"), []);
  assert.deepEqual(await p.request("authorizations"), []);
  p.configure(routes);
  assert.deepEqual(await p.request("resources"), [
    { resource: "pool", controls: { max_parallel: 2 }, providers: [
      { provider: "alpha", reports: ["credits", "tokens"] },
      { provider: "beta", reports: ["tokens"] },
      { provider: "other", reports: [] },
    ] },
    { resource: "spare", controls: {}, providers: [] },
  ]);
  const source = join(p.cwd, ".servitor/run-defaults.json");
  writeFileSync(source, JSON.stringify({ version: 1, grants: { pool: { access: "subscription" } } }));
  assert.deepEqual((await p.request("run-defaults")).grants.pool,
    { access: "subscription", origin: "project", providers: ["alpha", "beta", "other"] });
  writeFileSync(source, "{}");
  assert.equal((await p.request("run-defaults", undefined, 422)).code, "invalid_defaults");
  p.configure({ ...routes, reports: { unknown: ["tokens"] } });
  assert.equal((await p.request("resources", undefined, 422)).code, "invalid_resources");
  assert.equal(existsSync(db), false);
});

test("reconnect, concurrent top-ups and lifecycle replay preserve exactly one grant", async (t) => {
  const start = fixture(t);
  const first = await start();
  const dropped = await first.send("authorizations", trial);
  assert.equal(dropped.status, 200);
  await dropped.body.cancel();
  await first.stop();
  const { request } = await start();
  const created = await request("authorizations", trial);
  assert.equal(created.mode, "measured");
  assert.equal(created.source.objective, trial.objective);
  assert.deepEqual(await request("authorizations"), [created]);
  assert.equal((await request("authorizations", { ...trial, mode: "shadow" }, 409)).code, "operation_conflict");
  const path = "authorizations/" + created.authorization_id;
  assert.deepEqual(await request(path + "/launches"), []);
  const hold = { expected: 1, operation_id: "hold" };
  const pause = await request(path + "/pause", hold);
  assert.equal(pause.spending_enabled, false);
  assert.equal((await request(path + "/resume", { expected: 1, operation_id: "stale" }, 409)).code, "authorization_conflict");
  const add = { ...grant, expected: 2, operation_id: "extra" };
  const [a, b] = await Promise.all([request(path + "/increase", add), request(path + "/increase", add)]);
  assert.deepEqual(a, b);
  assert.equal(a.state, "paused");
  assert.equal((await request(path + "/increase", { ...add, amount: 7 }, 409)).code, "operation_conflict");
  const balance = await request(path + "/balance");
  assert.equal(balance.resources.pool.units.credits.remaining, 10);
  assert.equal(balance.revision, 3);
  assert.equal((await request(path + "/resume", { expected: 3, operation_id: "go" })).spending_enabled, true);
  const closed = await request(path + "/close", { expected: 4, operation_id: "end" });
  assert.equal(closed.state, "closed");
  await request(path + "/increase", { ...add, expected: 5, operation_id: "late" }, 409);
  assert.deepEqual(await request(path + "/pause", hold), pause);
  assert.deepEqual(await request("authorizations", trial), created);
  assert.deepEqual(await request(path), closed);
  assert.deepEqual((await request(path + "/history")).map((e) => e.action), ["create", "pause", "increase", "resume", "close"]);
});

test("two project servers share storage without sharing Run authority", async (t) => {
  const start = fixture(t);
  const a = await start("a"), b = await start("b");
  assert.notEqual(a.project, b.project);
  const r = await a.request("authorizations", trial);
  const path = "authorizations/" + r.authorization_id;
  await b.request("authorizations", trial, 403, { origin: "http://localhost:1" });
  await b.request("authorizations", trial, 415, { "content-type": "text/plain" });
  await b.request("authorizations", trial, 409, { "x-servitor-project": a.project });
  for (const suffix of ["", "/launches", "/balance", "/history"]) await b.request(path + suffix, undefined, 404);
  await b.request(path + "/close", { operation_id: "foreign", expected: 1 }, 404);
  assert.deepEqual(await b.request("authorizations"), []);
  assert.deepEqual(await a.request(path), r);
  assert.notEqual((await b.request("authorizations", trial)).authorization_id, r.authorization_id);
  execFileSync("git", ["init", "-q"], { cwd: a.cwd, env: a.env });
  assert.equal((await a.request("authorizations", trial, 409)).code, "project_changed");
  assert.deepEqual(await (await start("a")).request("authorizations"), []);
});

test("invalid inputs and unknown operations cannot mutate a Run", async (t) => {
  const { request } = await fixture(t)();
  for (const change of [{ objective: "" }, { allocations: [grant, grant] }, { mode: "unlimited" },
    { allocations: [{ ...grant, amount: "5" }] }, { max_parallel: 3 }, { operation_id: "bad key" }])
    await request("authorizations", { ...trial, ...change }, 400);
  const shadow = await request("authorizations", { operation_id: "old", objective: "Trace" });
  assert.equal(shadow.mode, "shadow");
  const path = "authorizations/" + shadow.authorization_id;
  const change = { expected: 1, operation_id: "op" };
  await request("authorizations/bad-id", undefined, 400);
  await request(path + "/pause", { ...change, extra: true }, 400);
  await request(path + "/increase", { ...change, ...grant, amount: 1.5 }, 400);
  await request(path + "/increase", { ...change, ...grant, unit: "--help" }, 400);
  await request(path + "/resume", { ...change, expected: "1" }, 400);
  await request(path + "/list", change, 404);
  await request(path + "/pause", undefined, 404);
  await request(path + "/close/extra", change, 404);
  assert.deepEqual(await request("authorizations"), [shadow]);
});

test("a measured Spec follows the CLI ledger and distinguishes authorization and launch IDs", async (t) => {
  const { request, cwd, root, env, configure } = await fixture(t)();
  const run = (...args) => JSON.parse(execFileSync(cli, args, { cwd, env, encoding: "utf8", stdio: ["ignore", "pipe", "pipe"] }));
  writeFileSync(join(cwd, "body"), "Review the changes.");
  const spec = run("telos", "spec", "publish", "--title", "Review", "--body-file", "body");
  const source = "telos:spec:" + spec.id + ":";
  await request("authorizations", { ...trial, spec: source + "2" }, 404);
  const created = await request("authorizations", { ...trial, spec: source + "1" });
  assert.equal(created.source.spec, source + "1");
  const path = "authorizations/" + created.authorization_id;
  configure(routes);
  writeFileSync(join(root, "at"), "#!/bin/sh\nexec sh\n", { mode: 0o700 });
  writeFileSync(join(cwd, ".servitor/providers/alpha"),
    "#!/bin/sh\ncat >/dev/null\necho '{\"credits\":7,\"tokens\":2}' > \"$SERVITOR_USAGE_FILE\"\n", { mode: 0o700 });
  const { run_id } = run("schedule", "--json", "--generation", "1", "--countdown", "0",
    "--provider", "alpha", "--prompt", "test", "--authorization-id", created.authorization_id);
  const [attempt] = await request(path + "/launches");
  assert.equal(attempt.launch_id, run_id);
  assert.equal(attempt.authorization_id, created.authorization_id);
  assert.equal(attempt.metrics.credits, 7);
  const balance = await request(path + "/balance");
  assert.deepEqual(balance, run("authorization", "balance", "--id", created.authorization_id));
  assert.equal(balance.resources.pool.units.credits.overrun, 2);
  await request("authorizations/" + run_id, undefined, 404);
});

test("replay between authorization and composer submission preserves the measured binding", async (t) => {
  const start = fixture(t);
  const a = await start();
  const { triggers: [{ selection, trigger, revision }] } = await a.request("composer");
  const original = await a.request("authorizations", trial);
  await a.stop();
  const b = await start();
  const { authorization_id } = await b.request("authorizations", trial);
  assert.equal(authorization_id, original.authorization_id);
  const submission = {
    operation_id: "brief", text: trial.objective, selection, trigger, revision, authorization_id,
  };
  const lost = await b.send("composer", submission);
  assert.equal(lost.status, 200);
  await lost.body.cancel();
  await b.stop();
  const { request, cwd, env } = await start();
  const receipt = await request("composer", submission);
  assert.equal(receipt.authorization_id, authorization_id);
  assert.equal(receipt.state, "queued");
  const queued = (await request("graph")).nodes.find(n => n.key === "workflow:" + receipt.id);
  assert.equal(queued.authorization_id, authorization_id);
  const other = await request("authorizations", { ...trial, operation_id: "other" });
  await request("composer", { ...submission, authorization_id: other.authorization_id }, 409);
  const step = JSON.parse(execFileSync(cli, ["step"], { cwd, env, encoding: "utf8" }));
  assert.equal(step.event, "composer_started");
  assert.equal(step.instance, receipt.id);
  const instance = JSON.parse(execFileSync(cli, ["workflow", "instance", "show", "--id", receipt.id],
    { cwd, env, encoding: "utf8" }));
  assert.equal(instance.authorization_id, authorization_id);
  const graph = await request("graph");
  assert.deepEqual(runSubjects(graph, original, []).map(n => n.kind).sort(), ["brief", "workflow"]);
  assert.deepEqual(runSubjects(graph, other, []), []);
  assert.equal((await request("composer", submission)).id, receipt.id);
  assert.deepEqual(await request("authorizations/" + authorization_id + "/launches"), []);
});

test("composer resolves defaults once across interruptions, replay and project edits", async (t) => {
  const { request, cwd, env, configure } = await fixture(t)();
  const { triggers: [{ selection, trigger, revision }] } = await request("composer");
  const submission = { selection, trigger, revision, text: trial.objective, operation_id: "inherit" };
  const path = join(cwd, ".servitor/run-defaults.json");
  const db = join(env.XDG_STATE_HOME, "servitor/servitor.sqlite3");
  const sql = (statement) => execFileSync("sqlite3", [db, statement]);
  const legacy = { ...submission, operation_id: "old" };
  const original = await request("composer", legacy);
  assert.equal(original.authorization_id, undefined);
  configure(routes);
  writeFileSync(path, JSON.stringify({ version: 1, grants: { pool: { access: "subscription" } } }));
  assert.deepEqual(await request("composer", legacy), original);
  sql("CREATE TRIGGER cut BEFORE INSERT ON workflow_composer_starts BEGIN SELECT RAISE(ABORT,'cut'); END;");
  await request("composer", submission, 500);
  sql("DROP TRIGGER cut;");
  const [created] = await request("authorizations");
  assert.equal(created.mode, "measured");
  assert.equal(created.source.objective, trial.objective);
  assert.equal(created.source.grants.pool.origin, "project");
  writeFileSync(path, "broken");
  const receipt = await request("composer", submission);
  assert.equal(receipt.authorization_id, created.authorization_id);
  assert.deepEqual(await request("composer", submission), receipt);
  await request("composer", { ...submission, text: "different" }, 409);
  await request("composer", { ...submission, operation_id: "new" }, 400);
  assert.deepEqual(await request("authorizations"), [created]);
  rmSync(path);
  const grant = { access: "metered", limits: { credits: 2 } };
  const custom = { ...submission, operation_id: "custom", run_overrides: { pool: grant } };
  const other = await request("composer", custom);
  assert.notEqual(other.authorization_id, created.authorization_id);
  assert.deepEqual(await request("composer", custom), other);
  const balance = await request("authorizations/" + other.authorization_id + "/balance");
  assert.equal(balance.resources.pool.grant.origin, "run");
  assert.equal(balance.resources.pool.units.credits.remaining, 2);
  await request("composer", { ...custom, run_overrides: { pool: null } }, 409);
  await request("composer", { ...custom, authorization_id: other.authorization_id }, 400);
  assert.equal((await request("authorizations")).length, 2);
  const step = () => JSON.parse(execFileSync(cli, ["step"], { cwd, env, encoding: "utf8" }));
  step();
  assert.equal(step().instance, receipt.id);
  const node = (await request("graph")).nodes.find(n => n.key === "workflow:" + receipt.id);
  assert.equal(node.authorization_id, created.authorization_id);
});

test("Run links follow direct evidence even when Runs share a Spec and Work", () => {
  const nodes = [
    { key: "shared", kind: "spec" }, { key: "published", kind: "spec" },
    { key: "a", kind: "workflow", id: "a", authorization_id: "one", published_specs: ["published"] },
    { key: "b", kind: "workflow", id: "b", shadow_authorization_id: "two" },
    { key: "work", kind: "work", spec_ref: "shared" },
    { key: "other", kind: "work", spec_ref: "shared" },
    { key: "visit", kind: "activity", instance: "a" },
    { key: "exec1", kind: "execution" }, { key: "exec2", kind: "execution", run_id: "launch2" },
    { key: "receipt1", kind: "evidence" }, { key: "receipt2", kind: "evidence" },
  ];
  const edges = [
    ["shared", "work", "derived work"], ["shared", "other", "derived work"],
    ["a", "work", "implements through"], ["other", "b", "work"], ["b", "a", "prerequisite"],
    ["visit", "exec1", "recorded"], ["work", "exec1", "execution"], ["work", "exec2", "execution"],
    ["exec1", "receipt1", "produced"], ["exec2", "receipt2", "produced"],
    ["work", "receipt1", "has evidence"], ["work", "receipt2", "has evidence"],
  ].map(([from, to, relation]) => ({ from, to, relation }));
  const subjects = (authorization_id, launches) =>
    runSubjects({ nodes, edges }, { authorization_id, source: { spec: "shared" } }, launches).map(n => n.key);
  assert.deepEqual(subjects("one", []), ["shared", "published", "a", "work", "receipt1"]);
  assert.deepEqual(subjects("two", [{ launch_id: "launch2" }]), ["shared", "b", "work", "other", "receipt2"]);
  assert.deepEqual(subjects("three", []), ["shared"]);
});
