# Live Markdown link checker trial

15 December 2026 · [Servitor revision fe1d06d](https://github.com/RecursiveServitor/ServitorCLI/commit/fe1d06dd320635dc29f5f87d17b64f5ee0513a46) · [Earlier controlled trial](basic-usage-2026-12-15.md) · [Basic usage objective](../basic-usage.md)

**Delivery verified after manual intervention.** All model work ran on Sol. Review found defects that passed the initial acceptance tests. After the ordinary repair limit, Improvement created a new workflow that delivered a verified Git commit. During verification an operator had to stop a stalled attempt, finish cleanup, reconcile the invocation and request a retest. The trial therefore leaves unattended completion open.

| Result | Evidence |
| --- | --- |
| Approved Spec | `telos:spec:fb7a640f-b298-4a4a-b2bf-da4ee7a3208e:1` |
| Measured Run | `a6d4c1e7-08d4-4f57-8cb3-c76a4c899831`, active at revision 1 after drain |
| Verified project commit | `8a5481b06ecaacd697d4ffd33ba186743d180a3f` in the separate MarkdownLinkCheck checkout |
| Acceptance record | `sha256:2a0bb0f6eceea4f0d5cfa62dcbfd5dfca50a18af4191c9abe10b02e09df9edad` in the trial project |
| Delivery report | `servitor project deliveries` reported verified with all eleven final obligations. The earlier six test and review receipts remained attached. |
| Duration | 40 minutes 37 seconds from first provider entry to final provider exit, including the stall and interventions |
| Regression run | 547 checks passed across 13 ServitorCLI suites for [the stop and Retry changes](https://github.com/RecursiveServitor/ServitorCLI/commit/0e9191e80a0e09afe18e39e6a8c358b3889822ca) |

## Conditions

The project began with an empty Git commit. Forge ran the shipped starter workflows with the real scheduler and a ChatGPT subscription. Every model visit used Codex CLI 0.173.0 and GPT-6.2 Sol at medium effort through the same provider. There was no fallback model or scripted executor. The operator used the loopback web API for the composer and decisions. This exercised the controller behind the web interface. Browser interactions were outside this test.

```sh
servitor init --provider codex-sol-medium-forge --subscription
servitor start --interval 1
servitor web --port 0
```

The brief was deliberately short.

> I want a command-line tool that checks a project's Markdown documentation for broken links. It should be easy to use locally and in CI.

Telos inferred that the checker should support remote URLs and did not ask a question. The first proposed Spec included HTTP redirects and time limits. At review the operator requested an offline first release covering local links and Markdown headings, with a guide, tool and tests in one Git commit. Approval of the redraft published revision 1. This was the final workflow decision.

## Delivery path

Setup installed a project workflow with implementation, testing and separate review. It required six test obligations and five review obligations tied to the submitted commit. It also required an evidence record from a clean checkout. The controller used the same authorization throughout.

The first candidate `ec6e994f4a86bc13c144e4ea73a2e9ff3439c069` passed the supplied tests and an independent suite. Review then found two additional failures.

- An inaccessible target outside the project could produce an unverified finding. The Spec required skipping it.
- After punctuation removal, trimming the remaining spaces made `# !  Setup  !` produce `setup` instead of `-setup-` under the approved heading rule.

The reviewer requested repair. Sol resumed its original implementation session, added regression cases and submitted `292f4df03bf91d7a05d94324e544b3a07b2a7970`. Both candidates have the same parent. The replacement contains the whole deliverable in one commit.

The next review found that an inline HTML line break in a heading joined words instead of separating them. Sol reproduced and fixed it in `976431eb18d729cf3d6d062d8664a9b94cb26a46`. Review then found that leading spaces inside angle-bracketed external destinations caused the checker to report missing local files. This exhausted the workflow's two follow-ups.

Improvement started automatically. It installed a separate repair and review workflow in the supplement slot. The new workflow reused the previous candidate and evidence, required reproduction of both padded URL failures, and incorporated all eleven obligations into a single independent review. The previous workflow remained blocked in history. The delivery report links it as the predecessor of the continuation.

The supplemental candidate `8a5481b06ecaacd697d4ffd33ba186743d180a3f` classifies external destinations before resolving local paths. Independent probes confirmed that the line-break case and both padded URL cases now pass while an adjacent broken local link still fails. A separate machine ran the packaged CLI from the ZIP without installing dependencies.

After verification the test operator fast-forwarded the local project branch to the verified commit and committed the installed workflow files separately. The delivery report remained identical. The checkout retains the candidate branches. No remote project publication was requested. The archive excludes project-specific Servitor configuration.

## Independent checks

A separate harness extracted each candidate using `git archive`. The external fixtures were kept outside the project. The harness checked output and exit codes while tracing network calls with `strace`. It also ran the documented local and CI commands and the supplied acceptance suite inside a new network namespace.

| Case | Observed on the replacement |
| --- | --- |
| Valid nested project with duplicate headings, an escaped fragment, a reference link, code, symlinks and external URLs | 2 Markdown files, no findings, exit 0 |
| Missing file, missing heading and broken reference | All three diagnostics pointed at the expected use lines, exit 1 |
| Broken link plus unreadable target | 1 broken, 2 unverified and 1 scan error, exit 1 |
| Unreadable target alone, absent root, empty root and invalid option | Each returned exit 2 |
| Both review findings, including direct and symlink paths into a protected directory outside the project | Reproduced on the original. The replacement returned 0 with no findings. |
| Network observations | No network calls from the checker in the independent cases. Supplied offline checks passed. |

A read-only scan of ServitorCLI at the trial revision covered 53 Markdown files. One fragment in the reconciliation review uses two hyphens around a removed dash. The approved slug rule collapses adjacent spaces to one hyphen. This is a renderer compatibility question. No documentation was changed to suppress the finding.

## Where the run needed help

The first recheck of `292f4df` stopped emitting new command progress. The Codex process was still receiving data. After ten minutes without a new command or result the test operator stopped this read-only launch. This was an intervention based on elapsed time. The cause of the delay is unknown.

1. `servitor stop` terminated the process but left the launch in `stopping`. Its cleanup list omitted the profile plan, dispatch and per-attempt request. After checking the directory's recorded device and inode, the operator moved those files aside and repeated the stop.
2. The controller scheduled recovery, which waited on `run_interrupted`. With the scheduler process gone, the operator reconciled the one confirmed invocation and left the missing token counters unknown. Servitor then admitted the waiting investigation.
3. Sol inspected the replacement commit and its recorded evidence. It proposed a completed result. The workflow had no independent recovery verifier, so Servitor declined to apply the proposal. The existing Retry path would have started another investigation despite the original launch having settled.
4. An explicit Retry using the corrected CLI requested a fresh read-only test. It preserved the same visit, candidate, role instructions, Run, original attempt and investigation. Repeating the operation ID returned the same receipt. Sol verified the replacement and the controller advanced to review.

The stop cleanup correction ran in regression tests. The live run used the manual cleanup described above. The Retry correction was exercised on the live Run. The existing controller continued running throughout. There was no manual change to the checker, test result, candidate or workflow definition.

## Accounting

The project used subscription quota. Each row in the authorization history matched its resource entry and all attempts used `codex-sol-medium-forge`. The counters for the interrupted visit are unknown. No subscription cost or remaining allowance can be inferred from these counts.

The Codex session resumed for repair. The initial implementation reported 949,295 input tokens, 884,061 cached input tokens and 18,216 output tokens. After repair the same session reported 1,780,039 input, 1,689,907 cached and 22,782 output. The session's recorded cumulative counters confirmed that the second report included the first. The repair increment was 830,744 input, 805,846 cached and 4,566 output. Servitor stored both reports as individual attempts. The ledger remains unchanged.

The second repair also resumed the implementation session, bringing the cumulative report to 2,423,260 input and 24,843 output tokens. Across the 20 invocations there were 19 token reports and one interrupted invocation. Of the 19 reports, two were resumptions. Counting only the increment for each of those two gives the following subtotals.

| Reported tokens | Sum in ledger | Adjusted for session reuse |
| --- | ---: | ---: |
| Input | 8,558,729 | 5,829,395 |
| Cached input, included in input | 7,593,665 | 5,019,697 |
| Output | 108,765 | 67,767 |

These subtotals exclude unreported consumption. They cannot establish subscription charges.

## Follow-up

- Addressed after the trial. A [scripted replay](../../tests/codex-usage.t) through the scheduler and meter recorded 2,423,260 input, 2,313,811 cached and 24,843 output across the implementation and both repairs combined. [Session accounting](../resources.md#codex-session-accounting) leaves missing baselines visible. The table above describes the original ledger.
- After the trial, the [canvas](../servitor.md#workflow-retry-and-recovery) gained long-attempt notices, latest progress, interrupted usage and a repeat action for eligible checks. An [integration test](../../tests/spec-delivery.t) interrupted a read-only check at its workflow-defined deadline and verified the same commit on the next visit. The original trial had no such deadline.
- Exercise cleanup of private worktrees and retained evidence after delivery. This trial left eight clean temporary checkouts for the operator to remove. The operator verified that each commit remained on a branch before removal. A subsequent [scripted trial](../../tests/acceptance/duplicates.mjs) used private worktrees for implementation and temporary archives for verification. Both delivered revisions and their earlier candidates remained reachable after cleanup. A live trial still needs to demonstrate that behavior.
