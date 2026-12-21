# Harbour · Revisiting a saved brief after a conflicting change

21 December 2026 · Forge · Codex subscription · `gpt-6.2-sol` with medium effort · [Operator guide](../servitor.md#revisit-a-saved-brief)

**Sol asked the operator to resolve the conflict before drafting.** The new conversation retained the operator's choice. The original conversation, its Run balance and all Project records checked after the trial were unchanged from the start of the revisit.

## Setup

I reused the disposable [Harbour Project](live-harbour-2026-12-21.md). The saved `settlement` brief proposed `Settled €19.90` against revision 1. I published a synthetic revision 4 requiring `Paid €19.90` everywhere, preserving the privacy rule for payout references. The Workspace still had the older Telos workflow, so it used the bundled instructions for revisiting a saved brief.

```sh
servitor project open --workspace harbour --id d9b7e827-1dbb-49c1-9629-78f15c56a10a
servitor workspace telos --name harbour --from settlement --id settlement-review
```

The new conversation's initial message matched the saved Markdown byte for byte. Its pinned document matched the revision 4 Git text. The question was

> Revision 4 requires `Paid €19.90`, while your saved proposal specifies `Settled €19.90`. Which label should Harbour use on every receipt: `Paid` or `Settled`?

Repeating the start command returned the same question. For this trial I chose to keep `Paid`, drop the earlier proposal and add an acceptance example for a 7.5 euro payout with a short reference. Sol returned

```markdown
# Harbour — Additional receipt acceptance example

Add the following acceptance criterion to revision 4:

- A settled payout of 7.5 euros with reference `003` produces exactly one receipt displaying `Paid €7.50` and reference `003`.

All existing revision 4 requirements remain unchanged.
```

## Verification

The new history contained only `ask`, `answer`, `draft` and `save`. Replaying the start after saving returned that saved result. The original conversation's full JSON, including history, and its Run balance matched the earlier records.

| Workspace Run | ID | Attempts | Input tokens | Output tokens | Pending |
| --- | --- | ---: | ---: | ---: | ---: |
| Original | `29878a29-1bdd-4b9e-976e-627179f01861` | 1 | 19,019 | 76 | 0 |
| Revisit | `1bba71df-bece-47b3-b18b-e07c7e0c9dbf` | 2 | 39,114 | 157 | 0 |

Both new attempts exited successfully and reported usage. The publishing checkout's `project submit --workspace harbour --from settlement-review --preview` returned `ready` for revision 4 and the revised brief. I stopped at preview. Project Runs, workflow instances and Work lists were unchanged. The specification branch remained at `fb703be3738e5083973e1504ca6610b277297cb8`.

The model identifies conflicts in prose. This trial demonstrates one direct contradiction. The [automated tests](../../tests/workspace-discussion.t) check the inputs and decision boundaries independently, including offline use, source isolation, an incompatible specification, replay after a damaged cache and a separate submission preview.
