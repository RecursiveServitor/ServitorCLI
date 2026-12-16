# Live Sol comparison of inline and suspended checks

16 December 2026 · [Benchmark](../../bench/live-executor-wait.mjs) · [Per-call counters and verification](live-executor-wait-2026-12-16.json) · [Scripted comparison](executor-wait-comparison-2026-12-16.md)

**Suspending the submitter let another task start 25.7 seconds earlier.** With one available provider slot, the second task finished before the check ended. Sol resumed the original session, read the receipt and returned the same evidence as the inline submitter. Both deliveries passed a separate read-only review.

## Measurements on Forge

| Measurement | Inline | Handoff |
| --- | ---: | ---: |
| Observed check duration | 20.143 s | 20.164 s |
| Second task entered provider after submission | 27.236 s | 1.552 s |
| Second task finished after submission | 32.077 s | 6.744 s |
| Time from start to verifier entry | 59.619 s | 57.069 s |
| Both workflows complete | 114.049 s | 97.934 s |
| Provider calls including Setup and second task | 4 | 5 |
| Input tokens including cache hits | 286,447 | 180,970 |
| Cached input | 204,635 | 99,358 |
| Uncached input | 81,812 | 81,612 |
| Output tokens | 3,026 | 2,459 |
| Output from submitter visits alone | 669 | 656 |
| Unused output allowance | 1,974 | 2,541 |

One pair cannot establish a typical cost or speedup. The verifier accounted for 560 of the 567 fewer output tokens. By verifier entry the handoff was only 2.55 seconds ahead. Almost all the input difference was cached. The clearest result is the change in availability during the check. The inline task encountered an explicit concurrency refusal, then resumed admission when capacity became available.

## What was controlled

- The two isolated projects used controller `e0ff976`, Codex CLI 0.173.0, GPT-6.2 Sol medium and a single provider slot. All nine calls recorded read-only mode. Each measured Run had 5,000 output tokens for all visits combined. Both closed with zero pending attempts.
- The driver published an identical fixture Spec through a scripted decision. A selection-only variant of Setup chose between the same two installed workflows. The design prompts specified whether the check had to stay inside the original call or release capacity. Sol chose the matching workflow in each case. This tests compliance with a scheduling requirement. Autonomous choice under an open-ended brief remains unmeasured.
- The supplied commit was `7c86be18c6bc7bd6e6a4fe4409305cfa1db18880` in both repositories. The task was to certify a function mapping signed minutes to minutes of day. The command `/usr/bin/perl check.pl` checked six examples and slept for twenty seconds. Only the handoff selection had a named grant, `clock`, with exactly this argument vector under `build-test`. Its receipt identified the originating action, Run, commit, exit 0 and matching output.
- The driver sampled the check process between controller steps and submitted a second task asking whether 31 is prime. Delay starts immediately before submission and ends at entry to the provider wrapper. Completion uses the applied transition. Overall time starts after fixture publication and ends when the driver observes both terminal states. Sampling adds some uncertainty to check duration.
- The initial dry setup published the fixture before activating its subscription. That unused Run was closed with no calls. The corrected driver activates subscriptions first. Neither measured delivery required intervention.

## Resumption and verification

The handoff submitter used 37,826 input and 219 output tokens before suspension. The same Codex thread ended at 79,976 input and 656 output. Servitor charged the return visit **42,150 input and 437 output**, including 40,164 cached input. The original and returning ledger entries summed to the final thread counters.

Each delivery reached a fresh verification session on the submitted commit. Both tested negative inputs, day boundaries and signed 64-bit limits. The inline verifier reported using Python to correct four expected values. The benchmark also checked both unchanged Perl modules against an independent addition and subtraction loop for all 20,161 integers from −10,080 to 10,080. All matched. The related usage, measured Run and job wait suites passed 192 top-level tests.

## Reproduction

The first two commands prepare private projects without invoking a model. Use Linux with Git, Perl, Node, SQLite, procps, a running at daemon and the Servitor prerequisites.

```sh
base=$(mktemp -d)
node bench/live-executor-wait.mjs prepare "$base" inline
node bench/live-executor-wait.mjs prepare "$base" handoff
```

The following commands authorize live spending on the configured Codex subscription. Run them sequentially. Admission checks each balance before a call and a final call can exceed its allowance. Use `inspect` in place of `run-live` to check a completed trial without further calls.

```sh
node bench/live-executor-wait.mjs run-live "$base" inline
node bench/live-executor-wait.mjs run-live "$base" handoff
```

The driver expects the observed JSON evidence format, call counts and successful outcomes. A different model response may require manual inspection. On interruption, the project is under `$base/ARM/project` and its `XDG_STATE_HOME` is `$base/ARM/state`. Inspect the Run in `$base/ARM/id` before using `resume-live` or closing an unfinished Run.

## Next case

The return visit copied the successful receipt into `test_run`. Test whether a verifier can consume the receipt directly and still catch a failed test, missing evidence and a mismatched candidate. Keep a return to the submitter available when interpretation or repair is useful.
