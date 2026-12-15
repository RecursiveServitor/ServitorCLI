# Live Spec amendment in an existing project

15 December 2026 · [Servitor revision f2cc278](https://github.com/RecursiveServitor/ServitorCLI/commit/f2cc27897410d7be355242a33efe82a31029e8b9) · [Trial evidence](live-spec-amendment-2026-12-15.json) · [First delivery](live-prototype-feedback-2026-12-15.md)

**Setup adapted the installed workflow and preserved the original delivery.** Both approvals refer to the same Spec ID. Each revision has its own Run, workflow instance, verification and retrievable artifact. The test operator approved the amendment, requested one layout change and selected the revised board. No technical intervention was needed.

## What changed

I attached the first Spec to a new brief in the existing DepartureCard project on Forge. I submitted the amendment through the loopback composer API, using the existing starter configuration and scheduler. The intake received the exact body of revision 1. I approved revision 2 through the decision API and used the web UI in Chromium to review the two prototypes.

| Requirement | Revision 1 | Revision 2 |
| --- | ---: | ---: |
| Screen width | 36 columns | 22 columns |
| Departures | 3 | 4 |
| West Bay platform | 1 | 12 |
| Longest delivered line | 26 columns | 22 columns |
| Artifact size | 109 bytes | 117 bytes |

The earlier workflow named the previous departures and width in its instructions. Setup proposed a change against the exact installed revision. I compared the retained definitions. Only the drafting, storage and verification prompts changed. The transition graph, review choices, presentation, executor profiles and check policy stayed the same. Setup selected the revised workflow for the amendment.

## Selection and independent checks

The first preview placed the platform last. I asked for a middle platform column, aligned separators, right-aligned platform numbers, no trailing spaces and a final LF. I compared the displayed preformatted text with the bytes represented by each preview and checked both digests.

As a negative test, I submitted the current decision ID and visit with the **original delivery's** artifact digest. The API returned HTTP 409. The decision, transitions, delivery report, launches and balance were unchanged. I then selected the revised version in Chromium.

A fresh read-only verifier passed all six obligations on its first visit. I separately retrieved the 117-byte artifact and matched it byte for byte to the selected preview, including its final LF. The six visible lines measured 10, 22, 20, 19, 20 and 20 columns. I checked the allowed bytes, exact ordered rows, aligned separators and platform numbers, and absence of obsolete services. In a separate Chromium view set to 22 monospaced columns, every line fit without overflow. Both digits of platform 12 were visible.

## Evidence and accounting

Before submitting the amendment I captured the original Spec body, decision records, transition history, delivery report, artifact bytes, launches, resource usage entries and Run balance. I compared those records after approval, after workflow installation and after the second delivery. All remained unchanged. Both artifacts were retrievable after the controller drained. The boards remain local to the project on Forge.

| Measured Run | Attempts | Input tokens | Cached input | Output tokens |
| --- | ---: | ---: | ---: | ---: |
| Revision 1 | 8 | 1,101,819 | 868,447 | 14,292 |
| Revision 2 | 8 | 1,114,625 | 858,984 | 15,807 |

Cached tokens are included in input. The amendment took 7 minutes 17 seconds from first provider entry to final exit, including operator waits. All eight attempts used GPT-6.2 Sol at medium effort through Codex CLI 0.173.0. Their launch and attempt IDs were distinct from the original Run's. Every usage report matched the resource ledger and the new balance, with no pending or unknown amounts.

The [scripted two-revision acceptance test](../../tests/acceptance/duplicates.mjs) passed alongside 352 checks across [selection](../../tests/workflow-selection.t), [installation](../../tests/workflow-install.t), [Setup](../../tests/workflow-setup.t) and [Telos](../../tests/telos-workflow.t). The live case demonstrates adaptation after a completed delivery. Concurrent amendments and unchanged workflow reuse were outside this trial.
