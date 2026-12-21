# Servitor develops its own verification controls

21–22 December 2026 · Forge · [Pinned host](https://github.com/RecursiveServitor/ServitorCLI/commit/50122da2568831f26106bbbaaa5e8f6c8ae3f261) · [First submission](https://github.com/RecursiveServitor/ServitorCLI/commit/6a4c00e691fa175a31d91ec9b207347af9f8881d) · [Operator guide](../servitor.md#configure-delivery-verification)

**Servitor delivered its own verification controls after one repair.** The second live review recorded nine passing observations across all eight obligations. After verification, the operator fast-forwarded the main checkout to the verified commit, then added test entry points and the trial record separately.

A clean checkout of ServitorCLI ran a live development workflow against a second checkout of its own source. The operator scoped the feature, approved the generated Spec and retained control of promotion. The executor could commit on a private branch in the candidate checkout. It had no configured remote. The host stayed at `50122da` throughout.

## What ran

The candidate started at the same commit as the host with isolated XDG state. The host initialized the candidate with the Codex preset, model `gpt-6.2-sol`, medium effort, Git write permission for eligible stages and a 240-second Setup limit with one retry. The host lacked the new flags, so the operator set `verification.attempt_timeout_seconds` to 300 in the trial registry before dispatch. The candidate's own initialization was tested separately in fresh Projects.

Telos interpreted the brief. The operator compared the proposal with the request and approved that exact subject. Spec published the feature to a separate local Git repository. The snapshot recovered from Git matched the decision preview. Git history alone left approval unverified. Setup generated and selected a two-stage workflow requiring a retained commit, a test report and an independent read-only review.

| Record | Value |
| --- | --- |
| Run | `2efd792b-4720-45aa-a5c5-1032427e57b9` |
| Specification commit | `817fd92d597ff68c73e5c3f568acaebc63d7e09e` |
| First implementation | `a2659a35-36a6-4ee3-92f9-a6c7aba6a68f` |
| First review | `87b0621c-42cc-48b6-a269-05199e0d4afa` |
| First report | 104,140 bytes, `sha256:80ff0032a3d3243e8dd0d296b0c8933c84180dc095007bf43ca6a0cac9673ce8` |
| Repair | `09d28aa1-2966-4b97-a4e5-b1de28820444` |
| Second review | `0514eb21-7da6-423e-be35-1bd87c57239a` |
| Second report | 168,678 bytes, `sha256:92dac1beafca5930a069e9906ca8ad24bad3dd7c6d2695785300977af489e644` |

The Run accounted for eight live model attempts at medium effort and ended with no reservations pending. Only the two implementation visits received Git write permission. The two reviews each had a 300-second deadline and both finished within it. All 19 installed files matched their post-Setup digests when the controller drained.

## What the live review caught

The first submission passed 1,311 assertions across 20 files in an independent checkout. The reviewer still requested repair. A custom workflow could route an incomplete review back to implementation or another check. Reusing that route for a confirmed timeout could change the subject of verification or reset the retry count. Three of the eleven observations flagged routing, retry limits and missing regression coverage.

Servitor dispatched a second implementation visit in the same Run. [The repair](https://github.com/RecursiveServitor/ServitorCLI/commit/3a29b84823f161b75260ec276d454de2c5eb1e4a) pins a transition back to the same check when a positive allowance needs it. A timeout cannot borrow an earlier session after provider fallback. An ordinary failure still follows the custom transition.

Four additional disposable workflows checked those distinctions. With an explicit allowance the first submission incorrectly ran implementation again in one case and repeated a test stage in another. The repair passed all 64 assertions. The same candidate and report survived a successful repeat and an exhausted repeat. Both controls, an omitted allowance and an ordinary provider exit of 124, retained their original custom routing.

## Independent checks

The initial commit, `eb24f95`, could replace a report integrity finding with a retry when verification timed out. An independent corruption probe failed four assertions. The implementer independently corrected the priority of the two decisions in `6a4c00e` before submitting it. The same probe then passed. With the subsequent routing repair, unavailable inputs and an explicit allowance leave verification unresolved with the integrity finding intact. The second commit also recovered pending settings after an interruption between writing the installation receipt and publishing the registry.

The independent harness used the successor CLI to initialize fresh Projects, checked 14 invalid argument combinations and exercised installation preservation, creation replay, conflicts and separate Setup settings. Four scripted deliveries used a two-second workflow deadline under a three-second Project ceiling. A provider wrote a premature passing result before deliberately stalling. Each repeat retained the same candidate and report. The four runs passed 59 assertions.

| Retry allowance | Scripted reviews | Final disposition |
| --- | --- | --- |
| 0 | Timeout | Unresolved |
| 1 | Timeout, pass | Verified |
| 1 | Timeout, timeout | Unresolved |
| Omitted | Timeout, pass | Verified |

The repository scenarios also test a shorter Project deadline, pinning across configuration edits, the workflow follow-up limit, metering, an operator stop and an ordinary provider exit of 124. The latter two produce no supervisor timeout receipt.

On the repaired commit a separate checkout passed 1,376 assertions across 22 files and 30 more in the Setup recovery fixture. The extra regression tests cover report corruption and supervisor evidence. Nine test entry points include the bounded scenarios in ordinary test discovery. Together with the two evidence fixtures, they passed 315 assertions. To rerun this subset from the repository root, use the following command.

```sh
prove -j2 tests/verification-timeout-*.t tests/check-deadline.t tests/test-run-evidence.t
```

Two earlier test runs had timing failures under concurrent load. The implementer's Setup recovery fixture missed a retry event. The independent contradictory-delivery fixture reached its 45-second stall limit. Both passed in isolation and again on the repaired commit. The cause of the earlier failures remains unconfirmed.

## Evidence after scratch cleanup

Both implementation visits submitted the output of `servitor executor put` by reference. With both executor scratch directories gone, the pinned host and a clean checkout of the repaired commit each retrieved both artifacts from the retained Project state. The lengths and SHA-256 digests matched the references in the respective review requests. The first review and its failed findings remained visible alongside the second. The reports contain local run details and stay in the Project store.

To repeat the check from the retained Project, use a fresh process for each call.

```bash
set -euo pipefail
out=$(mktemp -d)
servitor project deliveries > "$out/deliveries.json"
servitor project deliverable > "$out/receipt.json"
jq -e '.status == "verified" and (.workflows[0].checks | length) == 2' "$out/deliveries.json"
jq -er '.workflows[].checks[].test_run | [.ref, .bytes] | @tsv' "$out/deliveries.json" |
while read -r ref bytes; do
    servitor executor get "$ref" > "$out/report"
    test "$(wc -c < "$out/report")" -eq "$bytes"
    test "sha256:$(sha256sum "$out/report" | cut -d' ' -f1)" = "$ref"
done
jq -e '.ref == .test_run.candidate and .verification_action != .test_run.action' "$out/receipt.json"
```

This trial used a feature Spec and retained local Project state. The live handoff exercised review and repair. The timeout cases used scripted providers and actual scheduler deadlines. The separate large-report trial with a deliberately interrupted live review remains open. The original host remains available for rollback.
