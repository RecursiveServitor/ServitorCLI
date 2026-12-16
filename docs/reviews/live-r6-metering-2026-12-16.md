# R6 · Live Sol metering probe

16 December 2026 · [Trial plan](../plans/r6/README.md) · [Recorded counters and receipts](live-r6-metering-2026-12-16.json)

**The five counters matched exactly.** One fresh GPT-6.2 Sol medium invocation returned `R6_OK` in five seconds. The session recorded read-only access and no tool calls. The measured Run closed with 993 of its 1,000 output tokens unused. No development work started.

| Counter | Codex completion | Servitor ledger |
| --- | ---: | ---: |
| Input | 17,481 | 17,481 |
| Cached input | 13,952 | 13,952 |
| Cache write input | 0 | 0 |
| Output | 7 | 7 |
| Reasoning output | 0 | 0 |

Only output tokens counted against the grant. Cached input is included in input. The short response still involved 17,481 input tokens. An output allowance alone cannot predict subscription consumption or cost.

## How the check worked

The controller matched a fresh archive of `4a5cd0e`. The isolated clone had a clean checkout, no remote and empty default grants. A standalone scheduled launch used the subscription resource, the bundled Forge Sol adapter and Codex CLI 0.173.0. A one-use launch guard prevented retries. The [recorder](../plans/r6/capture-codex) independently captured the attempt ID and original completion counters from the Codex event stream.

The Forge preset supplies a global full-access sandbox flag. The adapter adds a read-only flag on the exec subcommand. For this probe only, a wrapper checked the complete argument list and removed the global sandbox flag before starting Codex. The session confirmed read-only mode. The normal preset and controller are unchanged.

The isolated database contained exactly one launch, one provider attempt and one usage entry. The completion, session totals, launch record, resource ledger and Run balance agreed. There were no pending, unknown, reconciled, refused or unmetered attempts. Closing the Run disabled spending and preserved every counter.

The standalone launch had no controller action or Telos execution. The [progress command](../../run) requires one of those links and returned `Unknown run`. The scheduled launch, session, usage and authorization commands exposed the evidence for this check.

This verifies a fresh invocation. Session reuse, repair and recovery were outside this probe. The separate development Run still requires authorization.
