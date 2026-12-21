# CrateSplit · Clean installation through delivery

21 December 2026 · Forge · [ServitorCLI e46db64](https://github.com/RecursiveServitor/ServitorCLI/commit/e46db64764eb6b447f0221117d8d20710ceee97d) · [Operator guide](../servitor.md#check-delivery-capabilities)

**The first candidate reached verified delivery.** Servitor checked all seven obligations without operator intervention after approval. The [export](cratesplit/crates.mjs) passed 324 additional sandboxed executions. One Project configuration edit was needed before starting.

## Starting conditions

I cloned the remote into an empty directory and used new XDG configuration, state and cache directories. Forge already had Git 2.47.3, Perl, SQLite, Node 24.23.0, a running atd and an authenticated Codex CLI 0.173.0. This exercises a new Servitor installation on a provisioned Linux host. The [LastCall trial](lastcall-2026-12-21.md) needed a custom provider to retain a commit. This time I used the bundled Codex adapter with the documented Project grant.

I played the operator. Live Sol handled the Workspace interview and Project workflows. The task was to deliver one self-contained offline Node 22+ program. A packer enters an item count and a crate capacity. The program reports full crates, leftover items and the total number of containers to use. It must reject malformed input, including a trailing newline inside an argument.

## Operator steps

```sh
servitor workspace init --model gpt-6.2-sol --effort medium
servitor workspace telos --id pack --file idea
servitor workspace telos --id pack --expected 1 --file reply
servitor workspace telos --id pack --expected 3 --save
servitor project init CrateSplit --from pack --preset codex \
  --setup-timeout-seconds 150 --setup-timeout-retries 1
cd CrateSplit
```

I asked Telos to clarify bounds, zero and error handling. It suggested the JavaScript safe integer limit and exit code 1. I chose 1,000,000 as the maximum for both arguments, allowed zero items, required positive capacity and specified exit code 2 with exactly `Invalid input` and one LF on stderr. The saved brief incorporated those choices.

Before `servitor start`, I set the default Project route in `.servitor/executors.json` to the following entry. Workspace and Project grants are separate. The Git permission covers the disposable checkout and its Git metadata for commit-producing stages.

```json
{"provider":"codex","model":"gpt-6.2-sol","effort":"medium","git_write":true}
```

I reviewed the proposed specification and answered the approval decision through the CLI using its exact subject and visit. The preview, publisher’s stored body and reopened portable body matched byte for byte.

```sh
servitor telos spec history --repository ../CrateSplit.Specification.git --json
servitor project open ../CrateSplit.Specification.git --show
```

Both identified revision 1 at `be51d3ede4dfbc134fbecab259e64e47fe7f1016` with digest `sha256:b532f4703496f140c30e12910b4e80ae2f8eef466a9767b5ccad04ac246e3ebb`. Both Git reads reported unverified approval. The publishing Project recorded the approval separately.

## Setup and permissions

Setup proposed an implementation workflow and installed it on the first attempt. Its next design visit selected the installed workflow. Both visits finished within the configured deadline. The workflow declared a commit requirement on implementation. Running `servitor workflow check implementation` reported `git_commit` as `exercised`. Only the implementation route included `git_write`. The review route used the same model without that grant.

The workflow required evidence for seven obligations covering single-file delivery, Node compatibility, input parsing, arithmetic, successful output, failure output and offline execution. I tried `servitor project deliverable --export ../early` before verification. Servitor declined and left the destination absent.

## Independent check

I wrote the cases and expected results for the [test harness](cratesplit/verify.mjs) outside the Project before seeing the candidate. It calculates the total using integer ceiling division with BigInt and derives how many crates are full. It launches the calculator separately for every case and checks stdout, stderr and exit status. It covers exact and partial crates, neighborhoods of multiples, both limits, incorrect arity, leading zeros, non-ASCII digits, whitespace including trailing line breaks, fractions, exponent notation and oversized integers.

The host supplied Node 24.23.0. I installed a separate Node 22.24.0 runtime in a temporary directory outside the Project for the lower-bound check. The calculator needs neither npm nor a package installation.

I checked commit `6a44af714c6b23175c7a618cd9c9402072835259` directly, then repeated the same cases against the official export. Both runtimes passed 109 valid cases and 53 invalid cases each. The 324 exported-program executions ran in a read-only Linux sandbox. A separate probe returned `EROFS` for file creation and `EPERM` for a loopback listener. Source inspection also showed no imports, storage or network calls.

The first attempt to sandbox the entire harness failed on subprocess creation with `EPERM`. Running each calculator process in its own sandbox with Node’s default socket pairs then lost stdout. The retained harness captures both streams through ordinary files opened by the parent outside the sandbox. Each child inherits the two output descriptors and receives the arguments literally.

To repeat from this checkout, use either installed Node version. The last command requires the Codex CLI on Linux.

```sh
cd docs/reviews/cratesplit
node crates.mjs 23 10
node verify.mjs ./crates.mjs
node verify.mjs ./crates.mjs --sandbox
```

## Delivery and accounting

The first candidate reached `verified` across all seven obligations. Approval to acceptance took 242 seconds. No operator repair, provider replacement, custom workflow or verification retry was needed. The implementation and review visits reported 348 and 412 executions respectively, using temporary Python harnesses. These are executor reports. The independent checks above are separate Node executions. The 879-byte [export](cratesplit/crates.mjs) contains JavaScript only.

| Subscription Run | Provider attempts | Input tokens | Cached input tokens | Output tokens | Pending |
| --- | ---: | ---: | ---: | ---: | ---: |
| Workspace | 2 | 38,249 | 0 | 568 | 0 |
| Project | 6 | 754,734 | 570,779 | 14,996 | 0 |

These are provider-reported counters. The two Setup design visits, implementation and separate review all used the original Project Run. I drained the controller after delivery.

```sh
servitor project deliveries
servitor project deliverable
servitor project deliverable --open ../review
servitor project deliverable --export ../release
```

The detached review checkout had the candidate as HEAD, a clean index and no remote. The export held only `crates.mjs`, byte-identical to both the review checkout and committed blob. Its SHA-256 was `9a632d5143ca60452045d7ee8f38ac299d0ee5514b4c696ce91c1f48904069f6`. The app commit stayed on the local branch `private/crates-calculator`. Neither application nor specification branches were pushed.

## Mapping the delivery

The implementation had no `main` branch. Opening the specification with `--repository app=.` defaulted to `main` and blamed the specification branch, even though its `main` resolved to the approved snapshot. The delivery receipt supplied a working mapping.

```sh
servitor project open ../CrateSplit.Specification.git \
  --repository app=. --branch app=private/crates-calculator \
  --expect-commit app=6a44af714c6b23175c7a618cd9c9402072835259
```

After the trial I changed the diagnostic and replayed the failure in another clean Workspace. The error now names `refs/heads/main` in implementation repository `app`. The failed open produced no stdout and preserved the saved binding. The same receipt arguments selected the exact verified commit.

## Remaining friction

The Project route still needed a manual JSON edit to select the model, effort and Git grant. A useful next trial would set those choices during initialization, then check that repeating initialization preserves edits and that read-only stages receive no Git grant. This run covered a CLI program on an already provisioned host. Browser permissions and amendments were outside this trial.

## Regression checks

The history and surrounding Project workflows passed 1,473 checks in 20 suites. After the branch diagnostic change, 712 checks in ten overlapping suites passed, including repository evidence, repair, delivery resolution and [saved mapping preservation](../../tests/project-open.t). I also replayed the documented direct and sandboxed commands against the retained export on Node 24.
