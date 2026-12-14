import { el } from "./document.js";

const $ = (id) => document.getElementById(id);
const format = new Intl.NumberFormat();
const amount = ({ amount, resource, unit }) => format.format(amount) + " " + unit + " · " + resource;
const dialog = $("budget-dialog");
const options = $("budget-options");
const apply = $("budget-apply");
const status = $("budget-status");

// Each resource can have several routes with different reporting contracts.
// List every unit once and name the providers that can report it.
function resourceFields(pool, previous) {
  const box = el("fieldset");
  const legend = el("legend", pool.resource);
  if (pool.controls.paused) legend.append(el("small", "Paused"));
  box.append(legend);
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
    const selected = fields.filter(({ input }) => input.value !== "");
    const waiting = pool.providers.flatMap((p) => {
      const missing = selected.map(({ unit }) => unit).filter((unit) => !p.reports.includes(unit));
      return missing.length ? [p.provider + " will wait (missing " + missing.join(", ") + ")."] : [];
    });
    note.textContent = !pool.providers.length ? "No provider is mapped to this resource."
      : !fields.length ? "No counters declared by " + pool.providers.map((p) => p.provider).join(", ") + "."
      : waiting.join(" ");
    note.hidden = !note.textContent;
    return selected.map(({ input, unit }) => ({ resource: pool.resource, unit, amount: Number(input.value) }));
  };
}

export function createBudgetEditor(request, change) {
  let load = 0;
  let allocations = [];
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
    change({ allocations });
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
      options.append(el("p", budget.objective), ...saved.map((item) => el("p", amount(item))));
      status.textContent = "Run " + budget.authorization_id +
        " was already authorized. Resubmit the same brief to use it. Removing it here leaves the Run open.";
      return;
    }
    try {
      const pools = await request("resources");
      if (token !== load) return;
      // Preserve a draft even when the project changes its mappings.
      for (const { resource } of saved)
        if (!pools.some((pool) => pool.resource === resource))
          pools.push({ resource, controls: {}, providers: [] });
      const read = pools.map((pool) => resourceFields(pool, saved.filter((a) => a.resource === pool.resource)));
      options.oninput = () => {
        allocations = read.flatMap((values) => values());
        const invalid = !!options.querySelector("input:invalid");
        apply.disabled = !allocations.length || invalid;
        status.textContent = !options.querySelector("input")
          ? "Map providers and declare reports in .servitor/resources.json to set a budget."
          : invalid ? "Use positive whole numbers of up to 15 digits, without separators."
          : "Leave unused counters blank. Calls on resources without an allocation will wait.";
      };
      options.oninput();
      options.querySelector("input")?.focus({ preventScroll: true });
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
    $("budget-summary").hidden = !visible || !budget;
    button.toggleAttribute("data-set", !!budget);
    if (!visible || !budget) return;
    $("budget-amounts").textContent = pending && !submitting
      ? "Awaiting confirmation. Open Notices to retry the original submission."
      : mismatch
      ? "This Run belongs to a different brief. Restore the original or detach the Run."
      : (budget.authorization_id ? "Authorized · " : "Authorize on send · ") + budget.allocations.map(amount).join("  /  ");
  }
  return { open, render, close };
}
