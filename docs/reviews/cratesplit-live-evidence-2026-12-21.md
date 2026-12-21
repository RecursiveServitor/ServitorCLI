# CrateSplit · Live evidence after scratch cleanup

21 December 2026 · Forge · [ServitorCLI b88aaf2](https://github.com/RecursiveServitor/ServitorCLI/commit/b88aaf2ba02922e5d2887e69c7311cd0b4e0aeec) · [Retrieve a test report](../servitor.md#retrieve-a-test-report)

**The first commit passed live review. After cleanup a second clean CLI clone recovered all 11,083 report bytes and the same seven findings covering eleven obligations.** The Project retained its local state. The independent [export](cratesplit-live/crates.mjs) passed 324 sandboxed executions after cleanup.

## Installation and approval

I repeated the [previous trial's two operator messages and initialization commands](cratesplit-init-2026-12-21.md#reproduction) with a fresh remote clone, empty XDG configuration, cache and state directories under the home directory, and a private temporary directory under `/tmp`. Forge already had an authenticated Codex CLI 0.173.0 and the required runtimes. This placement kept Project state outside the sandbox's writable temporary storage.

The Workspace ran two live interview turns. Project initialization used `--preset codex --model gpt-6.2-sol --effort medium --git-write --setup-timeout-seconds 150 --setup-timeout-retries 1`. Replaying creation before dispatch returned identical JSON. The executor profile stayed unchanged. All six Project launches used Sol at medium effort. Only implementation received Git write permission. Both Runs reported usage for every launch, with no pending reservations after drain.

I reviewed and approved the generated Spec through the CLI. The preview, published text and Workspace snapshot matched byte for byte. Git history and Workspace discovery agreed on revision 1 at `24eba4a1f9186b094c68be0b3f13d0cc0977eea7` with snapshot digest `sha256:99de4db491c2828a2ac6199b3c80446ca7b32a63ea7571567ca01d08ffe5ed4c`. Both Git reads left approval unverified. An early export failed without creating a destination.

## The live handoff

Setup generated an implementation submission requiring both `candidate` and `test_run`, followed by read-only verification. The implementation executor reported that `servitor executor put` exited 30 because the store was read-only. A separate disposable repository reproduced the failure under Codex workspace-write with the same XDG layout. No sandbox or profile changes were made.

The executor returned the report inline and removed its temporary harness and report. I checked that its named scratch directory was absent while review was running. The controller stored the UTF-8 bytes and supplied the artifact reference to review. Reading that reference under a read-only sandbox returned exactly the submitted text.

| Evidence | Value |
| --- | --- |
| Candidate | `91e03b7c45c623e968d5de83e2972247fc964ebe` |
| Implementation action | `f4ce3bc2-86ff-4fb9-bcc1-b3159ccd888f` |
| Report | `sha256:ab0b381bfae32cad3ae06af3f85ef9603538bd96bd64917829c833e17a92aedc` |
| Review action | `e54bb67b-362a-4806-b51f-7db0f94d467a` |
| Export | 639 bytes, `sha256:4f0d7e4eeb6c78de4a8e67f82b3dc7f12c603c77a0fde5833fcfd4501fdb621b` |

The implementation reported 112 cases on each of Node 22.16.0 and 24.23.0 in normal and restricted modes. It recorded the unavailable tracing and network namespace probes. The separate reviewer reported retrieving the digest, checking the candidate and blob, independently reproducing 224 ordinary invocations and running 12 restricted probes. All seven observations passed. The review covered input grammar and limits, arithmetic, exact bytes and status, single-file delivery, runtime, dependencies, offline operation, absence of writes and verification results.

## Recovery and negative control

After draining the controller I recorded the delivery and check receipts, opened a detached review checkout, and compared the retained artifact with the implementation action's inline result. I then removed the trial scratch directory, including the detached checkout, candidate probe, retrieved report, extracted submission and action dumps.

I switched to a second fresh clone of the same CLI commit with a new temporary directory. From the same Project and XDG state I reran the following checks, using a fresh process for every CLI call.

```sh
set -eu
out=$(mktemp -d)
servitor project deliveries > "$out/deliveries.json"
servitor project deliverable > "$out/receipt.json"
ref=$(jq -er .test_run.ref "$out/receipt.json")
servitor executor get "$ref" > "$out/report.log"
test "$(wc -c < "$out/report.log")" -eq "$(jq -er .test_run.bytes "$out/receipt.json")"
test "sha256:$(sha256sum "$out/report.log" | cut -d' ' -f1)" = "$ref"
jq -e '.ref == .test_run.candidate and .verification_action != .test_run.action' "$out/receipt.json"
echo "$out"
```

The retrieved bytes again matched the submission extracted from the controller. Both complete JSON receipts matched their pre-cleanup equivalents after sorting keys. The raw verification string also matched byte for byte. I repeated retrieval under read-only confinement. Neither original scratch directory reappeared.

In a separate copy of state I withheld only the artifact. The current delivery became incomplete, access failed, and the historical verified check retained all seven observations. Restoring those bytes through `executor put` restored verified access. This rules out a silent fallback to the inline result during retrieval.

The independent [Node harness](cratesplit/verify.mjs) exercised the committed blob before cleanup and the export afterward. Each run passed 109 valid cases and 53 invalid cases on each of Node 22.24.0 and 24.23.0. The export, detached checkout and committed blob matched. Neither trial repository was pushed.

**Remaining limitation.** This establishes recovery from local Project state after temporary files disappear. Large logs that cannot fit inline still need a file handoff that works with a read-only artifact store in the executor sandbox. A source clone alone does not carry the execution evidence.
