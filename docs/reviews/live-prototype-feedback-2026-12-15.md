# Live prototype feedback after Spec approval

15 December 2026 · [Servitor revision f271eeb](https://github.com/RecursiveServitor/ServitorCLI/commit/f271eeb5a917e25cdddb1690b331a49b4331cec8) · [Trial evidence](live-prototype-feedback-2026-12-15.json) · [Workflow guide](../telos-workflow.md#ask-for-prototype-feedback)

**Servitor delivered the exact version chosen after feedback.** The operator made three decisions in the workflow. I approved the Spec, requested a layout change and selected the revised prototype. No technical intervention was needed to complete the work.

## Conditions

I acted as the test operator on Forge. DepartureCard started as an empty directory with the standard starter workflows. The brief requested a plain-text departure board for a fictional station, a 36-column limit, three fixed services, an iterative review and independent verification of the chosen version. The board itself stays local.

I used the loopback web API for the brief and Spec approval, then the Chromium web UI for feedback and selection. The controller used the real scheduler and a measured subscription Run. Every executor used Codex CLI 0.173.0 and GPT-6.2 Sol at medium effort. Setup designed and installed the workflow without a supplied project-specific state machine.

## What the operator saw

| Review | First draft | Revised draft |
| --- | --- | --- |
| Review visit | 1 | 3 |
| Size | 127 bytes across six lines | 109 bytes across five lines |
| Longest line | 28 columns | 26 columns |
| Operator response | Move the platform between time and destination, shorten its heading, align vertical separators and remove a blank line | Choose this exact board |

The workflow kept drafts in transition history. Each review carried a digest of the board bytes and the full text in a fenced block. I removed the exact display wrapper, recomputed each SHA-256 digest and compared the board with the browser's preformatted text, including spaces and line endings. Both previews matched. The first remained retrievable from history after delivery.

## Restart and stale selection

The first question stayed open for 60 seconds. While it was open, I drained the controller, confirmed the process had exited, resumed the project and started a new controller. The web server stayed up. I opened the decision again in a fresh browser session.

Snapshots 48.644 seconds apart across the restart had identical decisions, transition history, delivery reports, launches, resource usage and Run balances. Both showed five completed attempts, 7,983 output tokens and no pending attempt. Delivery remained incomplete. No executor ran during the wait.

For a separate negative test, I submitted the revised decision ID and visit with the **first** board's digest. The API returned HTTP 409. The current decision remained open with unchanged history and accounting. I then selected the revised board in the UI. The test restart and rejected request were deliberate probes.

## Delivery and accounting

The storage stage wrote only the selected board. A fresh read-only verifier passed all six checks covering review history, bytes and width, departures, readability, feedback and retrieval. I fetched the artifact separately with `servitor executor get`. The bytes matched the chosen preview exactly. I also checked the allowed character set, line lengths, column positions, headings and each departure against the requested order. Only `.servitor/` was present in the project directory after drain.

Run `c6e77940-44ae-41a4-b774-65dc63e6f1ae` remained at revision 1. Its eight attempts took 7 minutes 45 seconds from first provider entry to final exit, including operator waits. All eight usage reports matched the launch ledger and Run balance. The totals were 1,101,819 input tokens including 868,447 cached, and 14,292 output tokens including 1,217 reasoning. No usage remained pending or unknown.

On Forge, 297 checks passed across [workflow validation](../../tests/workflow-check.t), [installation](../../tests/workflow-install.t), [project workflows](../../tests/project-workflows.t) and [Spec delivery](../../tests/spec-delivery.t). The live case covered one revision and a controlled restart while waiting for input. It did not interrupt a running executor or test competing operators.
