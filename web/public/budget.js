import { el } from "./document.js";

const $ = (id) => document.getElementById(id);
const format = new Intl.NumberFormat();
const amount = ({ amount, resource, unit }) => format.format(amount) + " " + unit + " · " + resource;
const dialog = $("budget-dialog");
const options = $("budget-options");
const apply = $("budget-apply");
const status = $("budget-status");

function describeGrant(grant) {
  if (!grant) return "No access";
  const limits = Object.entries(grant.limits ?? {}).map(([unit, n]) => format.format(n) + " " + unit);
  return [grant.access === "subscription" ? "Subscription" : "Metered",
    ...(limits.length ? limits : ["available quota"])].join(" · ");
}
function describeBudget(budget) {
  if (!budget.run_overrides) return budget.allocations.map(amount);
  return Object.entries(budget.run_overrides).map(([id, grant]) => id + " · " + describeGrant(grant));
}

// Each resource can have several routes with different reporting contracts.
// List every unit once and name the providers that can report it.
function resourceFields(pool, previous, policy) {
  const box = el("fieldset");
  const legend = el("legend", pool.resource);
  if (pool.controls.paused) legend.append(el("small", "Paused"));
  box.append(legend);
  let access;
  if (policy) {
    const inherited = Object.hasOwn(policy.grants, pool.resource) ? policy.grants[pool.resource] : undefined;
    const override = Object.hasOwn(policy.overrides, pool.resource) ? policy.overrides[pool.resource] : undefined;
    const label = el("label", "Run access");
    access = el("select");
    access.setAttribute("aria-label", pool.resource + " access");
    for (const [value, text] of [["inherit", "Project default"], ["subscription", "Subscription"],
      ["metered", "Metered"], ["exclude", "No access"]]) access.add(new Option(text, value));
    access.value = override === undefined ? "inherit" : override?.access ?? "exclude";
    label.append(access);
    box.append(el("small", "Project default · " + describeGrant(inherited)), label);
    const source = override ?? inherited;
    previous = Object.entries(source?.limits ?? {}).map(([unit, amount]) => ({ unit, amount }));
  }
  const fields = [];
  const units = new Set(pool.providers.flatMap((p) => p.reports));
  for (const { unit } of previous) units.add(unit);
  for (const unit of [...units].sort()) {
    const label = el("label");
    const names = pool.providers.filter((p) => p.reports.includes(unit)).map((p) => p.provider);
    const caption = el("span", unit);
    caption.append(el("small", names.join(", ") || "No provider declares this counter"));
    const input = el("input");
    input.type = "text";
    input.inputMode = "numeric";
    input.autocomplete = "off";
    input.placeholder = "Amount";
    input.pattern = "[1-9][0-9]{0,14}";
    input.setAttribute("aria-label", pool.resource + " " + unit);
    input.value = previous.find((item) => item.unit === unit)?.amount ?? "";
    label.append(caption, input);
    box.append(label);
    fields.push({ input, unit });
  }
  const note = el("p");
  box.append(note);
  options.append(box);
  return () => {
    const mode = access?.value;
    for (const { input } of fields) input.disabled = mode === "inherit" || mode === "exclude";
    if (mode === "inherit" || mode === "exclude") {
      access.setCustomValidity("");
      note.hidden = true;
      return mode === "inherit" ? [] : [[pool.resource, null]];
    }
    const selected = fields.filter(({ input }) => input.value !== "");
    const waiting = pool.providers.flatMap((p) => {
      const missing = selected.map(({ unit }) => unit).filter((unit) => !p.reports.includes(unit));
      return missing.length ? [p.provider + " will wait (missing " + missing.join(", ") + ")."] : [];
    });
    note.textContent = !pool.providers.length ? "No provider is mapped to this resource."
      : !fields.length ? "No counters declared by " + pool.providers.map((p) => p.provider).join(", ") + "."
      : waiting.join(" ");
    if (mode) {
      const missing = mode === "metered" && !selected.length;
      access.setCustomValidity(!pool.providers.length || missing ? "Check Run access" : "");
      if (missing) note.textContent = "Metered access needs at least one limit.";
      if (mode === "subscription" && !selected.length)
        note.textContent = "Use available subscription quota. Limits are optional.";
      note.hidden = !note.textContent;
      const limits = Object.fromEntries(selected.map(({ input, unit }) => [unit, Number(input.value)]));
      return [[pool.resource, { access: mode, ...(selected.length ? { limits } : {}) }]];
    }
    note.hidden = !note.textContent;
    return selected.map(({ input, unit }) => ({ resource: pool.resource, unit, amount: Number(input.value) }));
  };
}

export function createBudgetEditor(request, change) {
  let load = 0;
  let selection;
  let inherited;
  function showDefaults(settings) {
    inherited = settings;
  }
  const close = () => { load++; dialog.close(); };
  $("budget-close").onclick = close;
  dialog.oncancel = () => { load++; };
  $("budget-remove").onclick = $("budget-clear").onclick = () => {
    close();
    change(null);
  };
  $("budget-form").onsubmit = (event) => {
    event.preventDefault();
    if (apply.disabled) return;
    close();
    change(selection);
  };

  async function open(scope, budget) {
    const token = ++load;
    const saved = budget?.allocations ?? [];
    $("budget-scope").textContent = budget?.authorization_id ? budget.spec ?? "Original brief" : scope;
    $("budget-clear").hidden = !budget;
    options.replaceChildren();
    options.oninput = null;
    apply.disabled = true;
    apply.hidden = !!budget?.authorization_id;
    $("budget-warning").hidden = apply.hidden;
    status.textContent = "Reading project resources…";
    dialog.showModal();
    if (budget?.authorization_id) {
      options.append(el("p", budget.objective), ...describeBudget(budget).map((text) => el("p", text)));
      status.textContent = "Run " + budget.authorization_id +
        " was already authorized. Resubmit the same brief to use it. Removing it here leaves the Run open.";
      return;
    }
    try {
      const [pools, defaults] = await Promise.all([request("resources"), request("run-defaults")]);
      if (token !== load) return;
      showDefaults(defaults);
      const policy = !budget?.allocations && (defaults.grants || budget?.run_overrides)
        ? { grants: defaults.grants ?? {}, overrides: budget?.run_overrides ?? {} } : null;
      if (policy) {
        for (const resource of Object.keys(policy.overrides))
          if (!pools.some((pool) => pool.resource === resource))
            pools.push({resource, controls: {}, providers: []});
      }
      // Preserve a draft even when the project changes its mappings.
      for (const { resource } of saved)
        if (!pools.some((pool) => pool.resource === resource))
          pools.push({ resource, controls: {}, providers: [] });
      const read = pools.map((pool) => resourceFields(pool, saved.filter((a) => a.resource === pool.resource), policy));
      options.oninput = () => {
        const values = read.flatMap((readPool) => readPool());
        const invalid = !!options.querySelector("input:invalid");
        apply.disabled = !values.length || invalid || !!options.querySelector("select:invalid");
        selection = policy ? { run_overrides: Object.fromEntries(values) } : { allocations: values };
        if (policy) {
          status.textContent = invalid ? "Use positive whole numbers of up to 15 digits, without separators."
            : "Only changed resources override project defaults. Each override replaces all limits for that resource.";
          return;
        }
        status.textContent = !options.querySelector("input")
          ? "Map providers and declare reports in .servitor/resources.json to set a budget."
          : invalid ? "Use positive whole numbers of up to 15 digits, without separators."
          : "Leave unused counters blank. Calls on resources without an allocation will wait.";
      };
      options.oninput();
      options.querySelector("select, input:enabled")?.focus({ preventScroll: true });
    } catch (error) {
      if (token === load) status.textContent = error.message;
    }
  }

  function render(budget, visible, submitting, pending, mismatch) {
    const locked = submitting || pending;
    const button = $("budget-open");
    button.hidden = !visible;
    button.disabled = locked;
    $("budget-remove").disabled = locked;
    const remaining = Object.entries(inherited?.grants ?? {})
      .filter(([id]) => !Object.hasOwn(budget?.run_overrides ?? {}, id));
    const defaults = $("budget-inherited");
    defaults.hidden = !visible || !!budget?.allocations || !!budget?.authorization_id ||
      !(remaining.length || inherited?.error || (inherited?.grants && !budget));
    defaults.textContent = inherited?.error ?? ("Project defaults · " +
      (remaining.map(([id, grant]) => id + " · " + describeGrant(grant)).join("  /  ") || "No access"));
    $("budget-summary").hidden = !visible || !budget;
    button.toggleAttribute("data-set", !!budget);
    if (!visible || !budget) return;
    $("budget-amounts").textContent = pending && !submitting
      ? "Awaiting confirmation. Open Notices to retry the original submission."
      : mismatch
      ? "This Run belongs to a different brief. Restore the original or detach the Run."
      : (budget.authorization_id ? "Authorized · " : "Authorize on send · ") + describeBudget(budget).join("  /  ");
  }
  return { open, render, close, showDefaults };
}
