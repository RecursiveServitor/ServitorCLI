# Direct verification of retained checks

16 December 2026 · [Configuration](../servitor.md#send-a-passing-check-directly-to-verification) · [Integration test](../../tests/direct-verification.t) · [Prior live comparison](live-executor-wait-2026-12-16.md)

The previous live trial spent 437 output tokens on a return visit that forwarded a passing command receipt. A workflow can now send that result straight to an independent verifier. Setup can select this route when the project grants a suitable check. The starter still works without any grants.

## Visits on a successful delivery

| Route | Provider visits in order | Calls |
| --- | --- | ---: |
| Direct | Setup, implement, test, review | 4 |
| Callback | Setup, implement, implement, test, review | 5 |
| Inline | Setup, implement, test, review | 4 |

The fixture used a scripted publication decision, selection through Setup, the software delivery starter with a granted `unit` check, isolated Git repositories, a real local shell and a measured Run with synthetic credits. The provider and the at daemon were simulated. The direct and callback routes ran the command once in a private checkout. The inline route ran it once in the original fixture. Each call charged one credit. Neither read-only verification step was skipped.

## Evidence and recovery

- A nonzero exit took the failure route back to implementation without a verifier call. Changing the checked tree, losing the receipt or substituting another candidate took the incomplete route. No such case appeared as verified in the delivery report.
- Pausing the Run held the verifier until admission resumed. Removing the last retaining branch during that pause forced repair even though the Git object was still readable.
- With a two-outcome job, exit 7 still produced `reported`. The scripted verifier deliberately claimed success. The controller rejected it because the direct receipt recorded a nonzero exit.
- A weak command checked only that the file was nonempty. The independent verifier read the exact committed blob and rejected its contents. The implementer then submitted a corrected commit inline. Both verification stages passed, and the final receipt carried no link to the earlier job.
- On direct success, both entries in `servitor project deliveries` identified the originating job. The controller uses the applied transition history to distinguish that job from older results in the combined workflow references.

## Scope

All 11 scenarios passed 130 assertions on Forge. Nine related suites passed 448 top-level tests. The retained-check suite also passed four additional policy assertions covering both outcome forms and the required evidence edge.

This comparison establishes a reduction of one provider call in the scripted workflow. Live timing, token savings and a designer's choice under an open-ended brief remain unmeasured for this route. Keep callbacks available when the result needs interpretation or repair. Queue settlement replay is the next recovery case in the [roadmap](../../ROADMAP.md).
