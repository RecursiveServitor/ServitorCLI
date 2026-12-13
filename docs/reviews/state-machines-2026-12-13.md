# Claim ownership and delivery state machines

13 December 2026 · Forge · baseline `a109334`

## Reassignment could restore an obsolete claim

The queue checked a completion against the item's current token. On the baseline, claiming an item with A, transferring it to B, then transferring it back to A allowed the original attempt to complete the replacement's work. A separate replay check accepted any predecessor when the proposed replacement token was already current.

Each new claim or transfer now records the item, token and predecessor in the same SQLite transaction as the ownership change. An item cannot reuse a token after release or transfer. Retrying an unchanged current claim returns the original token. Transfer replay requires the original predecessor and current replacement. Operators can still override the current owner. Terminal items cannot be claimed again, so their token rows are deleted.

The first queue command upgrades the database in place. The previous schema retained only active tokens. An imported active token can acknowledge a pre-upgrade transfer by matching the current replacement alone, since the predecessor is unavailable. This compatibility path cannot change ownership. After release or transfer, that imported token is retired. Tokens discarded before migration cannot be reconstructed.

## Reproducing the checks

```sh
prove -v tests/claim-lifecycle.t tests/delivery-state-machine.t
SERVITOR_TEST_SEED=29 prove -v tests/claim-lifecycle.t
prove tests/servitor-recovery.t tests/workflow-recovery.t tests/actualization.t
```

[Claim lifecycle](../../tests/claim-lifecycle.t) exercises the real CLI and an isolated SQLite queue. It imports a live claim, races two replacement processes and checks the winner against late completion. For each seed, an independent ownership model checks the queue after each of 42 commands. The prefix covers lost acknowledgements and token reuse, followed by generated claims, transfers, releases and delayed results. A failure reports the seed and command prefix.

[Delivery state machine](../../tests/delivery-state-machine.t) explores a finite model breadth first. The first failing path is a shortest counterexample in that model. Two independent tasks and one dependent compete for one or two worker slots. The independent competitor shares a resource with either the prerequisite or the dependent. The controller serializes admissions, so the model interleaves one observation or operation at a time.

| Worker limit | Competitor shares with | Reachable states | Transitions |
| --- | --- | ---: | ---: |
| 1 | Prerequisite | 282 | 638 |
| 1 | Dependent | 282 | 633 |
| 2 | Prerequisite | 298 | 766 |
| 2 | Dependent | 298 | 757 |

The model checks production composition and admission decisions against expected slot and resource ownership after each transition. It includes a dispatched investigator whose controller receipt is missing, an operator decision, a retry retaining its resources, restoration after release, and old action rows from earlier visits. It checks dependency eligibility, cancellation propagation and the requirement that every child succeed before a join.

The 1,160 states and 2,794 transitions are totals across these four configurations. The model supplies executor outcomes and assumes serialized controller steps. The separate recovery and actualization fixtures exercise real persistence, interruptions and restart behavior.
