# A live executor improves a rolling activity report

On 14 December 2026 a Servitor project on Forge gave Codex CLI 0.173.0 (`gpt-6.2-sol`, low reasoning effort) the [original Perl program](activity), a generated sample and the [brief](prompt). The project appended its own startup-inclusive timing of 0.230996 seconds for the 4,000 rows. The model chose how to investigate and edit the program. No alternative implementations or algorithm suggestions were supplied.

## What happened

The original rescanned every prior event after each row. The [submitted candidate](candidate) groups sightings by second, counting a user once within each second. It tracks how many live seconds contain each user. When an old second expires, a user seen in a newer second remains active. The program prints a count after every input row. Memory depends on distinct user and second pairs inside the window. A dense burst may still use substantial memory.

The executor recommended adopting the batch program and keeping the simple ten-row implementation where IDs exclude tabs. It saw little speed benefit on ten rows and considered the deployment cost. It also flagged the original parser's treatment of tabs. These were recommendations in a disposable project. Nothing was deployed.

The executor caught a bug in one of its own checks. With four new users per second it initially expected 240 active users at every row after warmup. At row 241 four sightings expire and only one new sighting has arrived. It corrected the check to expect 237 through 240 as the second fills. That check was the executor's own experiment.

## Independent replay

The [offline test](../../../tests/activity.t) runs a reviewed copy in fresh processes. It computes expected results by tracking each user's last timestamp and recounting eligible users after each prefix. The 8,000-row input was generated outside the model workspace. It mixes bursts, long gaps, repeated IDs and times just below, at and above expiry. Additional cases cover empty input, near-maximum timestamps and renewals. The test restores the original bytes and reruns the withheld batch. Only the disposable project changes.

| Rows | Original | Candidate |
| --- | ---: | ---: |
| 10 | 2.568 ms | 2.345 ms |
| 4,000 sample | 234.510 ms | 4.736 ms |
| 8,000 withheld | 745.985 ms | 7.101 ms |

These are medians of five alternating runs per implementation on Forge including process startup and output redirection. They exclude inference, setup and verification. Every prefix in these three workloads matched the independent calculation. The tiny difference provides little evidence of a benefit on ten rows. No timing threshold is enforced.

One separate case illustrates why comparing only with the baseline can mislead. The test interprets every byte after the first tab up to the newline as the opaque ID. The original merges `team<TAB>a` and `team<TAB>b`. The candidate distinguishes them. Retaining the unmodified original requires an input domain that excludes embedded tabs. Restoring it also restores this limitation.

## Run it

```sh
prove -v tests/activity.t tests/activity-adapter.t tests/activity-recovery.t
ACTIVITY_BENCH=1 prove -v tests/activity.t
```

The [adapter test](../../../tests/activity-adapter.t) uses a local stand-in that prints prose and keeps the program unchanged. Only the following command issues a new model request and consumes provider quota. It requires an authenticated Codex CLI with the configured model available.

```sh
perl docs/workflow-examples/activity/live --live
```

The [driver](live) prints the retained temporary directory, baseline cost and transition refs. From that directory, inspect `servitor executor trace experiment` and `servitor executor get REF` with `XDG_STATE_HOME` set to the directory's `state` subdirectory. Review any fresh output before running it.

## Boundaries and failure evidence

- The prompt specified the counting contract, batch priority, small-report tradeoff and standalone Perl interface. The model chose algorithms, diagnostics, extra tools and recommendation.
- The project generated the sample, timed the baseline, and dispatched a [local executor](propose) through a normal brief and controller steps. The adapter invoked Codex directly. This did not exercise the scheduled provider path. The terminal transition records the before, program and explanation refs. It supplies no deployment permission.
- The host gave the model a temporary writable work directory with no repository, used workspace-write with extra temporary roots excluded, disabled approvals and requested an ephemeral session. The provider needs model service access. The sandbox limits writes and does not guarantee read secrecy. The withheld workload was absent from the model's project. The independent replay ran separately after inspection. There was no publication or installation in a live project.
- An earlier attempt generated code but failed to commit a workflow transition. Provider prose shared stdout with the adapter JSON. The adapter now redirects the child process's stdout separately. A fresh visit used a clarified timestamp range and tiny-report deployment tradeoff. The original artifacts have since been retrieved. The failed visit remains in its original state. The measurements above refer only to the recorded candidate.

The [recorded transition and provider response](receipt.json) include the original temporary paths as historical evidence. The offline test verifies the exact program, baseline and UTF-8 response against all three recorded SHA-256 refs.

## Recovering a completed invocation

The [first attempt](first-attempt.json) preserves the failed launch ID, request digest, exact mixed stdout and retrieved program. The process exited successfully, but its response failed JSON parsing. The final line pointed to three artifacts. Reading those refs through `executor get` returned the exact original input, candidate and explanation retained in the trial. The [offline test](../../../tests/activity-recovery.t) verifies the archived bytes against the original digests. The old visit had no pinned verifier. No transition was manufactured from that log.

For new visits the brief pins the prompt, original program ref and sample ref. The [project adapter](propose) reserves a directory per launch outside the provider's writable work directory. It checks the starting inputs, waits for successful provider exit, checks that the sample survived and stores the nonempty program and explanation. It then atomically renames a pending file to `completed.json` before emitting the workflow response. An unchanged program can be a valid result.

On an unusable reply, Servitor's ordinary recovery path schedules the [project investigator](recover) in the evidence directory. The same script serves as a separately invoked, pinned verifier in the project directory. It checks the attempt and exact input refs again, compares the finding with the recorded result and retrieves the sample, baseline, program and explanation by digest. Servitor still checks the original outcome contract. Neither role starts Codex, continues a model session or asks the controller to retry the work.

| Injected condition | Observed disposition |
| --- | --- |
| Prose before JSON | Original refs committed once |
| Missing reply, later workspace edit and removed local answer | Original refs committed once from stored evidence |
| Missing explanation, interrupted program write or pending receipt only | Blocked before any workflow transition |
| Different request or unavailable explanation artifact | Blocked with the original evidence retained |

The tests use a synchronous scheduler fixture and a stand-in provider. Each scenario invokes the stand-in once, including after a fresh controller step. Live recovery uses the normal scheduler and requires its configured host dependencies. The experiment assumes a trusted project adapter, verifier and receipt directory. A receipt records completion of the invocation. It does not evaluate the program or authorize execution. A crash before the rename can leave completed work ambiguous. The project keeps that evidence for investigation. Atomic rename covers process interruption here, with no power-loss durability claim.

## Independent evaluation in a separate workspace

Run `prove -v tests/activity-isolated.t` on a supported Linux host. The [fixture](../../../tests/activity-isolated.t) creates a disposable project and imports the F3 artifacts. It checks their refs against the [live receipt](receipt.json) before starting the [evaluation workflow](evaluation.json). This is an offline replay through real Servitor visits. It makes no provider request.

The [evaluator](evaluate) reads a proposed program ref from the brief. Only the trusted project's `.servitor/evaluation.json` supplies the allowed program digests and the expected input digest. This file is distinct from the workflow definition at the project root. The evaluator ignores any grant in the brief, runs the host probe, retrieves the authorized bytes with `executor get` and verifies the digest before execution. The grant applies at evaluation time. It does not authorize adoption or installation.

A separate calculation tracks the latest time per ID and recounts eligible IDs after every row. Each case records input and expected output digests, actual output digests, raw process statuses and elapsed seconds. The candidate receives the case input on stdin. The original held file, expected results and evaluator remain outside the candidate root. A measured outcome means an observation exists. The project interprets the individual checks.

| Case | Observation |
| --- | --- |
| Proposal claims permission for itself | Declined while its digest is absent from the trusted list |
| Original program | Counts the batch correctly but merges two IDs containing tabs |
| Deliberately changed expiry comparison | Exits successfully but miscounts sightings exactly 60 seconds old |
| Corrected proposal without a grant | Declined at recheck, preserving the failed report |
| Authorized live candidate and authorized revision | Both pass the boundary, tab and batch cases |

The [revision executor](revise) is scripted. It reads the failure, corrects the known cutoff defect and stores a new program ref. For this fixture the change reproduces the exact bytes originally submitted by the live provider. The next evaluation links to the first report. The initial program and report remain readable.

On Forge the 6,000-row held batch took a median of 571.809 ms with the original and 7.529 ms with the live candidate across three fresh runs each. Timing starts after staging the root and input and includes namespace setup, process startup and output. It excludes artifact retrieval, verification and controller overhead. No timing threshold determines the result.

### Host limits

The [launcher](Isolated.pm) targets the Linux tools available on Forge. It needs unprivileged user namespaces, Landlock, util-linux with Landlock support in `setpriv`, GNU `timeout`, and the host Perl runtime. The evaluator stops if its preflight fails. There is no unrestricted fallback.

- Each launch copies the program, Perl, launch utilities, their dynamic libraries and a few core modules into a fresh root. The child closes extra descriptors and receives a minimal environment. A private mount namespace and changed root keep the project tree, host procfs and state store outside. Landlock permits file reads and execution inside that root. Output goes to preopened files outside the root.
- A new network namespace has no external interfaces or configured loopback route. A UDP route check to loopback must fail with `ENETUNREACH`. The program can still create sockets.
- The process uses new user, PID and IPC namespaces, an empty capability bounding set and no new privileges. Limits include one process, three CPU seconds, five seconds before timeout termination with a one-second kill grace, 128 MiB of address space, 32 descriptors and 1 MiB per output file. The probe checks that a fork fails, the held file cannot be opened, and neither a new file nor a write to the program is permitted.
- The evaluator, its grant file, the host runtime and the local revision script are trusted. These executors run as the project user. Only the submitted program runs inside the restricted root. The test demonstrates the stated checks on one host. It shares the host kernel, offers no side-channel protection and does not establish safety for arbitrary hostile native programs.

## Selection and later use

On 14 December 2026 the [project driver](selection) imported the two programs by the digests in [the proposal](receipt.json). It ran two fresh evaluation workflows on Forge. Median times for 6,000 rows were 543.9 ms and 7.0 ms across three launches each. The driver supplied the reports, priorities and current selections to two successive read-only Codex invocations (0.173.0, `gpt-6.2-sol`, low effort). The [record](selection-receipt.json) includes the instructions, answers, grants, before and after states, and observations.

| Stage | Batch, 2,100 rows | Tiny, ten rows |
| --- | --- | --- |
| First decision and use | Candidate matched | Original matched |
| IDs with embedded tabs now reach Tiny | Candidate matched | Original exited zero with wrong counts |
| Second decision and repeat on identical input | Candidate matched | Candidate matched |

The model valued throughput for Batch and simplicity for Tiny while the upstream guarantee held. Its second explanation called the successful Tiny run a “later pass”. That pass **preceded** the failure. Both observations came from revision 1. The input to the model labeled them by context (`previous.later` and `changed`) without an explicit sequence. The record establishes the order independently of the explanation. This is one provider observation with synthetic workloads.

### Authority and undo

The trusted driver stages the evaluation grant, issues a separate per-caller selection grant for the two pinned digests, and runs the selected bytes under the same isolation as evaluation. The model supplies choices and reasons. [Selection.pm](Selection.pm) checks the expected revision and current grant under a cooperative lock, stores the receipt and atomically replaces a local pointer. All writers including a concurrent grant issuer would have to honor the lock. The driver initializes grants before any edits. Trusted Perl code shares the project user's permissions. No production configuration changes.

To undo a selection, read the receipt referenced by the current pointer with `executor get`. Submit the desired caller's digest from `before.callers` to `Selection::apply` with the current revision and a new decision ref. The grant must still allow that destination. The [test](../../../tests/activity-selection.t) exercises a one-caller reversal, stale revisions, partial authorization and revocation. Neither live decision requested rollback.

### Reproduce

From the repository root on a host meeting the evaluation requirements, run `prove tests/activity-selection.t`. Alternatively run `perl docs/workflow-examples/activity/selection --replay` for JSON. Replay takes only the recorded answers and reruns the programs. The test reconstructs the report and decision digests and checks the recorded behavior. Timings can vary.

Use `perl docs/workflow-examples/activity/selection --live` for two fresh authenticated Codex calls. Capture stdout for a new record. The temporary project and artifact store are removed on exit unless you append `--keep`. See [recovering a selection](#recovering-a-selection).

## Ordered observations

Two uses of the same selection can disagree. The [project executor](select-stage) numbers each completed use within one serial run. The [timeline tool](timeline) retains the full observation, including program, input, expected and actual output digests, status, duration and selection revision. Each event includes its caller, the assumption in effect for the project, a JSON pointer into the source record and a digest over the sequence, caller, assumption and observation. Pair the source record digest with the pointer when citing a specific run.

From this directory, these commands run offline.

```sh
perl timeline --g3
perl selection --replay | perl timeline --record
perl timeline --sort < shuffled-events.json
```

The archived G3 record predates sequence numbers. Its importer uses the [original driver's call order](https://github.com/RecursiveServitor/ServitorCLI/blob/0c0c138/docs/workflow-examples/activity/selection). Batch ran before Tiny at each of three stages. New records carry their own order. The sorter takes a JSON array from a single stream, permits gaps for filtered views and reports missing or duplicate sequence numbers. It assumes trusted records. It cannot infer order across independent writers.

### Fresh explanation

On 14 December 2026, `perl timeline --live` repeated the second decision with the same model, instructions, original evaluations, prior choice and observations. It uses one authenticated, read-only Codex call. The [project tool](Timeline.pm) replaced the nested observations with a chronological array. The prompt omitted the original second answer and both follow-up runs. This command leaves the selection untouched.

| Occurrence | Tiny revision | Input | Result |
| --- | --- | --- | --- |
| 2 | 1 | Tab-free | Matched |
| 4 | 1 | Embedded tabs | Mismatched |
| 6 | 2 | Same embedded tabs | Matched |

The [fresh answer](timeline-receipt.json) correctly identified occurrence 4 as the latest Tiny use and recommended the candidate for both callers. It omitted occurrence 2. G3 described that earlier match as a later pass. One fresh answer cannot establish a general improvement in model reliability.

The [offline tests](../../../tests/activity-timeline.t) reconstruct the prompt digest, resolve source pointers, shuffle records and check the chronology independently of the model's choices. The selection replay uses the archived answers with the new evidence layout. Its decisions are labeled offline replay.

## Recovering a selection

The [setup](SelectionWorkflow.pm) installs a two-round project workflow. The driver stages the evaluations, grants and provider choice, then submits a single brief. The [executor](select-stage) proposes a selection, runs the selected programs after the transaction, supplies the ordered observations to the second decision and measures subsequent use. These are scripted opportunities to reconsider. The model chooses implementations.

Each invocation saves the answer and proposed changes as artifacts, then atomically publishes a completion record keyed by launch ID before emitting its reply. The existing project investigator looks up the attempt. A [verifier](verify-selection) checks the original inputs, recorded result and referenced artifacts before recovery. If the invocation finished but its completion record is missing, the workflow cannot establish which result to use. It stops with the evidence intact. This leaves an uncertainty window between a provider returning and the record becoming available.

The [effect adapter](select-effect) handles one conditional selection transaction. Its candidate is the immutable plan. Its release is the receipt for the outcome of that transaction. Under the project lock it checks the current revision and per-caller grant. A successful edit publishes its receipt reference with the new pointer in one rename. A stale revision or insufficient authority publishes a separate refusal receipt and leaves the pointer alone. The following executor records the conflicting observations for review. A completed transaction alone says nothing about whether the selection changed.

After a lost reply, observation searches the receipt chain by operation and plan so a subsequent edit can remain in place. A missing chain link cannot prove completion. Servitor's ordinary effect recovery bounds further observations after dispatch. The example assumes cooperative writers, retained artifact storage and atomic local rename. It tests process interruption. Power-loss durability and hostile project code are outside this experiment.

### Retain and inspect a run

Run `perl docs/workflow-examples/activity/selection --replay --keep` from the checkout. The driver prints the retained project directory on stderr. To resume an interrupted trial after brief submission, set `SERVITOR_CLI` to the absolute path of this checkout's `bin/servitor`, enter the retained directory and run the following commands. Repeat the step command as needed while the trial advances. Scheduled recovery uses the host scheduler.

```sh
export XDG_STATE_HOME="$PWD/state"
"$SERVITOR_CLI" step
"$SERVITOR_CLI" executor trace trial
```

Read the final report with `"$SERVITOR_CLI" executor get REF` using the last transition's report reference. Retained projects include the answer artifacts and recovery evidence.

The [fault tests](../../../tests/selection-recovery.t) instrument only disposable copies. They use archived answers, a synchronous scheduler and separate CLI processes. They interrupt after saving an answer and after each pointer update, race another selection, revoke authority and remove a completion record. No new model requests are needed.

## Reconsideration after ordinary reports

On 14 December 2026 the [later work experiment](later) started from the first G3 selection, with a new grant covering Tiny alone. It submitted six ordinary report briefs. Only the project’s existing `project.quiescent` subscription could start the [observer](watch-reports). The [live record](later-receipt.json) retains each job’s measurement, snapshot references, the provider input and answer, and the transaction receipt.

| Quiet period | Work completed before the observer ran | Provider calls | What happened |
| --- | --- | ---: | --- |
| 1 | Tiny, two distinct IDs | 0 | Output matched |
| 2 | Same Tiny input | 0 | Same measurement |
| 3 | Tiny with embedded tabs and a separate Batch report | 1 | Tiny returned the wrong count. Batch matched. The executor switched Tiny. |
| 4 | Same inputs for both callers | 0 | Both matched |

Each period produced one observer invocation. Three consecutive idle checks per period found no additional wakeups. The unchanged duplicate still cost a local observer invocation. Batch completed in the same snapshot as the Tiny mismatch and again after the edit. The experiment measures progress across quiet periods. It does not establish how quickly reconsideration happens under continuous load.

### Who decides

The [report executor](run-report) stores the actual output, input and project reference output. The observer asks about mismatches on the current program that earlier completed observations have yet to consider. It groups identical measurements by digest. This example includes the pointer revision in that digest. The project prompt mentions that the tab guarantee may have changed. The selector has the two archived programs to choose from. Only the local effect can update a caller under the current grant.

The live model chose the candidate for Tiny. Its claim about the same input can be checked against the candidate’s earlier opaque-ID test by digest. The [offline exercise](../../../tests/activity-later.t) also supplies a scripted choice to retain the original. The same incorrect result then recurs, with a reference to the earlier consideration and no repeat request. This exposes a limit of the project's suppression rule. A persistent problem can remain visible indefinitely without a new decision. An earlier consideration also says nothing about whether an edit was authorized or applied.

### Reproduce

From the repository root run `prove tests/activity-later.t` for both offline paths. Use `perl docs/workflow-examples/activity/later --replay` for JSON or `--live` for fresh authenticated provider access. Replay requires the same prompt and takes only the recorded answer. The driver creates a temporary project and removes it on exit. The observer currently scans the snapshot and prior subscriptions on each wakeup.
