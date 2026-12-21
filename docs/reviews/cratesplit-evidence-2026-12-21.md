# CrateSplit · Recovery after scratch cleanup

21 December 2026 · Forge · [Earlier clean installation](cratesplit-init-2026-12-21.md) · [Retrieve a report](../servitor.md#retrieve-a-test-report)

**All 59,338 bytes survived removal of the report's scratch directory.** A new CLI process recovered the log for commit `39bbcfeb3d0f7d8eaff12d6a83bfc47131d1a878`. All 142 case records were present. The eight review observations matched the earlier review separately.

## Replay

The earlier implementation supplied a temporary path. A scripted executor replayed that submission in an isolated Project with its own Servitor state and a fresh clone of the retained private branch. The candidate already existed, so the scripted implementation did not need the workflow's Git creation capability. The original trial and its audit history stayed intact.

1. Copy the original implementation log into a new scratch directory. From the Project, run `servitor executor put < "$scratch/report"`.
2. Close the file, unlink it and remove the directory **before returning the submission**. Return the resulting SHA-256 reference as `test_run` with the full commit ID.
3. In a separate read-only review visit, confirm the directory is absent. Read the report through `delivery_check.test_run.ref`. Check the byte count and embedded commit ID against the checked-out commit. Replay the earlier verification JSON with the new publication's Spec reference.
4. After the controller finishes, use a new CLI process to inspect the receipt and retrieve the report. Compare it byte for byte with the original fixture. Compare the two reviews' observation arrays independently.

| Field | Replay result |
| --- | --- |
| Delivery | Verified |
| Implementation action | `327a5c55-1931-4bb6-afd2-ab9a728f5f3b` |
| Verification action | `0aef46e5-731f-4332-804f-9617df27e675` |
| Original and recovered SHA-256 | `32b171b31f4ad949dbec3c6b11bf641125a42f618af850ddea84269ed548eaf5` |
| Reviewed observations | 8 of 8 identical |

This replay tested the handoff and recovery of captured evidence. It used no fresh model calls or new application test results. The Project artifact store remained available. A clone alone cannot recover local execution evidence.

The [live follow-up](cratesplit-live-evidence-2026-12-21.md) used a fresh installation and new executor results. It also exercised inline report capture when the implementation sandbox could not write to the artifact store.

## Damage and recovery

In a separate copy of the replay's state, I replaced the stored report with different bytes. `project deliveries` reported `incomplete` and `project deliverable` refused retrieval. The original verified check and all eight findings remained visible. Removing the damaged artifact left the same gap. Restoring the exact recovered bytes through `executor put` produced the same digest and restored verified access without rerunning the workflow.

## Regression coverage

Run `prove tests/test-run-evidence.t tests/spec-delivery.t` from the ServitorCLI checkout.

The [controller test](../../tests/spec-delivery.t) also creates executable commits and runs independent probes. The first implementation submits inline output. Its repair stores a file and removes its scratch directory. Verification, a timed-out review and the successful retry all cite the repaired submission. A separate path-only submission returns for repair before a verifier starts.

The [integrity tests](../../tests/test-run-evidence.t) exercise UTF-8 bytes, action provenance, candidate changes, stale history, unreadable reports and corruption during and after review. A failed integrity check leaves the original findings inspectable.
