import { el } from "./document.js";

const $ = (id) => document.getElementById(id);
const fmt = (n) => n == null ? "Unknown" : n.toLocaleString();
const title = (run) => run.source.objective || run.source.spec;
const short = (id) => id.slice(0, 8);
const states = { active: "Active", paused: "Paused", closed: "Closed" };
const reasons = {
  run_paused: "Run paused", run_closed: "Run closed", exhausted: "Allocation exhausted",
  provider_not_granted: "Provider outside the original Run grant",
  unallocated: "No allocation", unsupported: "Provider does not report this counter",
  unmapped: "Provider has no resource", wrong_provider_root: "Use the original provider checkout",
  run_interrupted: "Reconcile interrupted usage", run_unknown: "Reconcile missing usage",
  unmetered_history: "Inspect unmetered attempts", paused: "Resource paused",
  max_attempts: "Resource attempt limit reached", max_parallel: "All resource slots in use",
  interrupted: "Unresolved resource usage", unknown: "Missing resource counter", limit: "Resource limit reached",
};

// Follow only direct bindings and records of execution. A shared Spec or a
// dependency does not make another workflow's work part of this Run.
export function runSubjects(graph, run, launches) {
  const keys = new Set([run.source.spec].filter(Boolean));
  const owners = new Set(), actions = new Set(), executions = new Set();
  const ids = new Set(launches.map((l) => l.launch_id));
  for (const n of graph.nodes) {
    if ((n.authorization_id ?? n.shadow_authorization_id) === run.authorization_id) {
      keys.add(n.key);
      if (n.kind === "interview" || n.kind === "workflow") owners.add(n.id);
      for (const ref of n.published_specs ?? []) keys.add(ref);
    }
    if (n.kind === "execution" && ids.has(n.run_id)) executions.add(n.key);
  }
  for (const n of graph.nodes) {
    if (n.kind === "activity" && owners.has(n.instance)) actions.add(n.key);
    if (n.kind === "draft" && owners.has(n.id)) keys.add(n.key);
  }
  const index = new Map(graph.nodes.map((n) => [n.key, n]));
  for (const { from, to, relation } of graph.edges) {
    if (actions.has(from) && index.get(to)?.kind === "execution") executions.add(to);
    if (owners.has(index.get(to)?.id) && ["workflow", "interview"].includes(index.get(to)?.kind)
        && ["spec", "work"].includes(index.get(from)?.kind)) keys.add(from);
    if (keys.has(from) && relation === "implements through") keys.add(to);
    if (actions.has(to) && index.get(from)?.kind === "work") keys.add(from);
  }
  for (const { from, to, relation } of graph.edges) {
    if (executions.has(from) && relation === "produced") keys.add(to);
    if (executions.has(to) && index.get(from)?.kind === "work") keys.add(from);
  }
  for (const key of [...keys]) {
    const n = index.get(key);
    if (n?.kind === "work" && n.spec_ref) keys.add(n.spec_ref);
  }
  // Keep the Run's existing membership. Order repeated visits by handoff,
  // since instance identifiers do not encode creation order.
  const groups = new Map();
  for (const n of graph.nodes) {
    if (!keys.has(n.key)) continue;
    const key = n.origin_brief ?? n.key;
    if (!groups.has(key)) groups.set(key, []);
    groups.get(key).push(n);
  }
  return [...groups.values()].flatMap((group) =>
    group.sort((a, b) => (a.workflow_step ?? 0) - (b.workflow_step ?? 0)));
}

export function createRunInspector({ request, btn, fold, signature, getGraph, openNode, read, save }) {
  const dialog = $("runs-dialog"), picker = $("run-picker"), edit = $("run-edit");
  const overview = $("run-overview"), details = $("run-details"), retry = $("run-retry");
  const fields = edit.elements;
  let generation = 0, loading = false, writing = false, pending, selected, editing;
  let lastView, lastList, readError, catalog = [];
  function message(text = "", transient = false) {
    readError = transient;
    $("run-status").hidden = !text;
    $("run-status").textContent = text;
  }
  function controls() {
    picker.disabled = !!editing || writing || !!pending;
    $("runs-refresh").disabled = !!editing || writing || loading;
    retry.hidden = !pending;
    retry.disabled = writing;
    $("runs-open").toggleAttribute("data-pending", !!pending);
    for (const b of dialog.querySelectorAll("[data-mutation]"))
      b.disabled = !!pending || !!editing || writing || loading;
  }
  function select(id) {
    selected = id;
    save("run-selection", id);
  }
  function clearEdit() {
    edit.hidden = true;
    editing = null;
    edit.reset();
    controls();
  }
  function reset() {
    generation++;
    dialog.close();
    loading = writing = false;
    pending = read("run-change");
    selected = pending?.id ?? read("run-selection");
    $("runs-open").hidden = false;
    clearEdit();
  }
  function open(id) {
    if (pending) select(pending.id);
    else if (id) select(id);
    dialog.showModal();
    message(pending ? "Unconfirmed " + pending.op + " on Run " + short(pending.id) + ". Retry to recover its receipt." : "");
    load(true);
  }
  $("runs-open").onclick = () => open();
  $("runs-dismiss").onclick = () => dialog.close();
  $("runs-refresh").onclick = () => load(true);
  dialog.onclose = () => {
    generation++;
    loading = false;
    clearEdit();
  };
  picker.onchange = () => {
    select(picker.value);
    message();
    load(true);
  };
  function jump(key) {
    dialog.close();
    openNode(key);
  }

  function mutation(label, action) {
    const button = btn(label, action);
    button.dataset.mutation = "";
    return button;
  }
  function startEdit(run, balance, op, resource = "", unit = "") {
    editing = { id: run.authorization_id, expected: balance.revision, op };
    const grant = op === "increase";
    edit.hidden = false;
    $("run-grant").hidden = !grant;
    for (const field of edit.querySelectorAll("input")) field.disabled = !grant;
    $("run-prompt").textContent = grant ? "Increase allocation" : "Close this Run permanently?";
    $("run-confirm").textContent = grant ? "Add to allocation" : "Confirm closure";
    $("run-hint").textContent = grant
      ? "Enter the additional amount. Every provider using this allocation must report this counter. Increasing a paused Run leaves it paused."
      : run.mode === "shadow"
        ? "Closing a shadow Run is permanent. Providers can still spend and report usage."
        : "This stops new spending. Admitted calls can finish and report usage. A closed Run cannot reopen.";
    message();
    controls();
    if (grant) {
      fields.resource.value = resource;
      fields.unit.value = unit;
      const resources = new Set([...Object.keys(balance.resources), ...catalog.map((p) => p.resource)]);
      $("run-pools").replaceChildren(...Array.from(resources, (name) => new Option(name)));
      fields.resource.oninput = () => {
        const name = fields.resource.value;
        const pool = catalog.find((p) => p.resource === name);
        const units = new Set([...Object.keys(balance.resources[name]?.units ?? {}),
          ...pool?.providers.flatMap((p) => p.reports) ?? []]);
        $("run-units").replaceChildren(...Array.from(units, (name) => new Option(name)));
      };
      fields.resource.oninput();
    }
    edit.scrollIntoView({ block: "nearest" });
    (grant ? (unit ? fields.amount : fields.resource) : $("run-cancel")).focus();
  }
  $("run-cancel").onclick = () => { clearEdit(); load(); };
  edit.onsubmit = (event) => {
    event.preventDefault();
    if (!editing) return;
    const { id, expected, op } = editing;
    const extra = op === "increase" ? {
      resource: fields.resource.value, unit: fields.unit.value, amount: Number(fields.amount.value),
    } : {};
    mutate(id, expected, op, extra);
  };
  function mutate(id, expected, op, extra = {}) {
    if (pending || writing) return;
    const intent = { id, op, body: { expected, operation_id: crypto.randomUUID(), ...extra } };
    if (!save("run-change", intent)) {
      message("Cannot save the request for retry. Free browser storage before changing this Run.");
      return;
    }
    pending = intent;
    clearEdit();
    commit();
  }
  retry.onclick = () => commit();
  async function commit() {
    if (!pending || writing) return;
    const intent = pending;
    const { id, op, body } = intent;
    generation++;
    loading = false;
    writing = true;
    controls();
    dialog.scrollTop = 0;
    message("Saving Run change…");
    try {
      const receipt = await request("authorizations/" + id + "/" + op, body);
      if (intent !== pending) return;
      if (receipt.authorization_id !== id || receipt.operation_id !== body.operation_id)
        throw new Error("Unexpected receipt");
      message(({ pause: "Run paused.", resume: "Run resumed.", increase: "Allocation increased.", close: "Run closed." })[op]);
    } catch (error) {
      if (intent !== pending) return;
      if (![400, 404, 409, 413, 422].includes(error.status)) {
        writing = false;
        controls();
        message("No confirmation for " + op + " on Run " + short(id) + ". Retry the same request.");
        return;
      }
      message(error.message);
    }
    pending = null;
    writing = false;
    save("run-change", null);
    select(id);
    controls();
    if (dialog.open) load(true);
  }

  function balances(run, balance, canEdit) {
    const box = el("section", null, "run-balances");
    box.append(el("h3", "Usage"));
    const pools = Object.entries(balance.resources);
    if (!pools.length) box.append(el("p", "No allocations or recorded usage yet."));
    for (const [resource, pool] of pools) {
      const group = el("div", null, "run-pool");
      const heading = el("div", null, "run-heading");
      heading.append(el("strong", resource), el("span", pool.attempts + (pool.attempts === 1 ? " attempt" : " attempts") + " · " + pool.pending + " pending"));
      group.append(heading);
      if (pool.grant) {
        const { access, origin, providers } = pool.grant;
        group.append(el("small", (access === "subscription" ? "Subscription" : "Metered") +
          " · " + (origin === "project" ? "Project default" : "Run override") + " · " + providers.join(", ")));
      }
      for (const [unit, counter] of Object.entries(pool.units)) {
        const { allocated, reported, remaining, overrun, unknown } = counter;
        const row = el("div", null, "run-counter");
        const label = el("div", null, "run-heading");
        label.append(el("code", unit));
        if (canEdit) {
          const add = mutation(allocated ? "Increase" : "Allocate",
            () => startEdit(run, balance, "increase", resource, unit));
          add.setAttribute("aria-label", add.textContent + " " + resource + " " + unit);
          label.append(add);
        }
        row.append(label);
        if (allocated) {
          const meter = el("progress");
          meter.max = allocated;
          meter.value = Math.min(allocated, reported);
          meter.setAttribute("aria-label", resource + " " + unit + " reported");
          row.append(meter);
        }
        const values = el("div", null, "run-values");
        for (const [name, value] of [["Allocated", allocated || "—"], ["Reported", reported],
          ["Remaining", allocated ? remaining : "—"]]) {
          const cell = el("div");
          cell.append(el("small", name), el("strong", fmt(value)));
          values.append(cell);
        }
        row.append(values);
        if (!allocated) row.append(el("small", "Reported counter without an allocation."));
        if (allocated && overrun) row.append(el("p", "Overrun · " + fmt(overrun) + " " + unit, "run-warning"));
        if (unknown) row.append(el("p", "Missing " + unit + " on " + unknown +
          (unknown === 1 ? " completed attempt." : " completed attempts.") + " Reconcile the missing usage before relying on the balance.", "run-warning"));
        group.append(row);
      }
      if (pool.pending) group.append(el("p", "Pending calls can exceed the remaining allocation.", "run-warning"));
      box.append(group);
    }
    if (balance.unmetered_attempts.length) box.append(el("p",
      "Unmetered attempts · " + balance.unmetered_attempts.join(", "), "run-warning"));
    return box;
  }

  function show(run, balance, launches, history, subjects) {
    const id = run.authorization_id;
    const canEdit = run.mode === "measured" && balance.state !== "closed";
    const expanded = new Set([...details.querySelectorAll("details[open]")].map((d) => d.dataset.group));
    const heading = el("div", null, "run-heading");
    heading.append(el("strong", states[balance.state] + " · " + run.mode, "run-state"),
      el("span", "Revision " + balance.revision));
    overview.replaceChildren(heading, el("p", title(run), "run-objective"), el("code", id, "run-id"));
    if (run.mode === "shadow") overview.append(el("p",
      "Shadow accounting only. Pausing or closing this record cannot stop spending.", "run-warning"));
    else if (balance.state === "closed") overview.append(el("p", "Closed permanently. Earlier calls can still report usage."));
    else if (balance.state === "paused") overview.append(el("p", "New calls will wait. Previously admitted calls can finish."));
    if (balance.state !== "closed") {
      const actions = el("div", null, "buttons");
      const paused = balance.state === "paused";
      actions.append(mutation(paused ? "Resume Run" : "Pause Run",
        () => mutate(id, balance.revision, paused ? "resume" : "pause")));
      if (canEdit) actions.append(mutation("Add allocation", () => startEdit(run, balance, "increase")));
      actions.append(mutation("Close Run", () => startEdit(run, balance, "close")));
      overview.append(actions);
    }
    details.replaceChildren();
    const seen = new Set();
    for (const { launch_id, wait } of launches) {
      if (!wait || seen.has(launch_id)) continue;
      seen.add(launch_id);
      const note = el("div", null, "run-wait");
      note.append(el("strong", "Waiting · " + wait.provider + (wait.resource ? " / " + wait.resource : "")));
      const reason = wait.reasons.map((r) => (reasons[r.code] ?? r.code) + (r.unit ? " · " + r.unit : "")).join(", ");
      note.append(el("p", "Last refusal · " + reason));
      if (wait.controller) note.append(el("small", "The controller rechecks this step automatically when dispatch is active."));
      else note.append(el("small", "After resolving the wait, run "), el("code", "servitor resource resume " + wait.entry));
      details.append(note);
    }
    details.append(balances(run, balance, canEdit));
    const links = el("div", null, "run-links");
    for (const n of subjects) {
      const rev = ["spec", "work"].includes(n.kind) ? " r" + n.revision : "";
      const label = n.workflow_label ? [n.workflow_step, n.workflow_label].filter(Boolean).join(" · ") : n.kind + rev;
      const button = btn(label + " · " + n.title, () => jump(n.key));
      button.dataset.subject = n.key;
      button.append(el("small", n.decision ? "Waiting for you" : n.state.replaceAll("_", " ")));
      links.append(button);
    }
    if (subjects.length) details.append(el("h3", "On the canvas"), links);
    function drawer(group, title, content) {
      const d = fold(title, content);
      d.dataset.group = group;
      d.open = expanded.has(group);
      details.append(d);
    }
    const log = el("div");
    const launchKeys = new Set(getGraph().nodes.filter((n) => n.kind === "run").map((n) => n.key));
    const groups = new Map();
    for (const entry of launches) {
      if (!groups.has(entry.launch_id)) groups.set(entry.launch_id, []);
      groups.get(entry.launch_id).push(entry);
    }
    for (const [key, entries] of [...groups].reverse()) {
      const row = el("div", null, "run-log");
      const label = "Launch " + short(key) + " · " + entries[0].state.replaceAll("_", " ");
      row.append(launchKeys.has("run:" + key) ? btn(label, () => jump("run:" + key)) : el("strong", label),
        el("code", key));
      for (const e of entries) {
        if (!e.attempt_id) continue;
        const metrics = Object.entries(e.metrics ?? {}).map(([unit, count]) => fmt(count) + " " + unit);
        row.append(el("span", [e.provider, e.resource, e.usage_state, ...metrics].filter(Boolean).join(" · ")),
          el("code", e.attempt_id));
      }
      log.append(row);
    }
    drawer("launches", "Scheduled launches · " + groups.size, log);
    const events = el("div");
    for (const event of [...history].reverse()) {
      const entry = el("div", null, "run-log");
      entry.append(el("strong", "r" + event.revision + " · " + event.action),
        el("small", new Date(event.at * 1000).toLocaleString()));
      for (const a of event.allocations ?? []) entry.append(el("span", a.resource + " · +" + fmt(a.amount) + " " + a.unit));
      events.append(entry);
    }
    drawer("history", "Run history · " + history.length, events);
  }
  async function load(force = false) {
    if (!dialog.open || writing || editing || (loading && !force)) return;
    const token = ++generation;
    loading = true;
    if (force) {
      dialog.scrollTop = 0;
      lastView = null;
      overview.textContent = "Loading Run…";
      details.replaceChildren();
    }
    controls();
    try {
      const list = (await request("authorizations")).reverse();
      if (token !== generation) return;
      const run = list.find((r) => r.authorization_id === (pending?.id ?? selected)) ?? (pending ? null : list[0]);
      picker.hidden = !run;
      if (!run) {
        if (readError) message();
        overview.textContent = pending ? "Waiting for the original Run." : "No Runs yet. Choose Budget in the composer to authorize a brief.";
        details.replaceChildren();
        return;
      }
      const id = run.authorization_id;
      const path = "authorizations/" + id;
      const [balance, launches, history, resources] = await Promise.all([
        request(path + "/balance"), request(path + "/launches"), request(path + "/history"),
        request("resources").catch(() => []),
      ]);
      if (token !== generation || editing) return;
      if (balance.revision !== history.at(-1)?.revision || balance.revision !== run.revision) {
        message("Run changed during refresh. Reading the latest revision…", true);
        return;
      }
      if (readError) message();
      catalog = resources;
      const listStamp = signature(list.map((r) => [r.authorization_id, r.revision]));
      if (lastList !== listStamp) {
        picker.replaceChildren(...list.map((r) => new Option(
          short(r.authorization_id) + " · " + title(r).slice(0, 100), r.authorization_id)));
        lastList = listStamp;
      }
      selected = picker.value = id;
      const subjects = runSubjects(getGraph(), run, launches);
      const stamp = signature([run, balance, launches, subjects]);
      if (stamp !== lastView) {
        show(run, balance, launches, history, subjects);
        lastView = stamp;
      }
    } catch (error) {
      if (token === generation) message(error.message, true);
    } finally {
      if (token === generation) { loading = false; controls(); }
    }
  }
  setInterval(() => { if (!document.hidden && dialog.open) load(); }, 5000);
  return { open, reset, select };
}
