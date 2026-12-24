# Verda executor

## General-purpose execution

Install the pinned dependencies with `npm ci --ignore-scripts --prefix integrations/pi`
using Node 24 and configure the operator-owned key at
`~/.config/servitor/secrets/verda.key` (0600). Use `--preset verda` for
a Workspace or Project. The preset grants a metered $1 per new Run. Override
the grant before launch for a different ceiling. A Project can grant
`--git-write` for commit stages. Existing Projects can add the preset's
resource and report entries, then select a profile such as

```json
{"providers":[{"provider":"verda","model":"deepseek-4-1-flash-1214","effort":"high","git_write":true}]}
```

Measured visits run Pi with a Bash tool and a literal editor on writable
visits. The default effort is low. Supported values are none, low, high
and max. No file manifest is required. The driver validates final JSON
against the visit contract. It imports staged test reports after success.
The shared Landlock write policy permits private scratch and the granted
checkout and staging directory. Review and recovery cannot write the
checkout. Tools run with a scratch HOME, restricted reads and a filtered
environment. The sandbox does not isolate networking. Only use this
provider for repositories approved for external inference.

The Run grant must include cost_ceiling_microusd. A private ledger under
`~/.local/state/servitor/verda/runs/<authorization-id>.sqlite` reserves
each request across all visits before sending. Keep it through retries.
An uncertain request blocks further inference. Run increases apply on
the next visit. This is a conservative cost estimate, not a guarantee of
provider billing. The Run allocation is shared across visits, with no
separate per-visit dollar or iteration cap. General visits reserve input
using serialized UTF-8 bytes plus template headroom, and reserve the full
output allowance. The shared local window uses the observed 100 requests
and 3 million tokens per minute. A temporarily full window sleeps until
the blocking reservations expire. Only admitted calls invalidate the last
usage receipt. Each new ledger row links to its attempt via the attempts
table. Check the ledger for unresolved requests before reconciling usage.

Tool output exceeding 16 KiB per stream is excerpted for inference. The
full streams remain in TMPDIR/tool-logs. Set SERVITOR_TOOL_TIMEOUT_SECONDS
for a per-command timeout. The default relies on the visit deadline.
General visits use a deterministic assignment prefix. The scheduler envelope
contributes the approved inputs once, then the instructions, workflow binding,
transition history and changed refs. Volatile launch and queue identifiers
stay in the controller. Unrecognized payloads pass through intact. The adapter
appends complete tool observations and the provider's required tool-call
messages within an execution. It never evicts older exchanges to meet a byte
target. The separate qualification harness still supports compactReads.

The checkpoint tool saves a full, bounded working note to the private Run
ledger, with an attempt ID, scope digest and integrity check. Include completed
work, findings, decisions, failed approaches, remaining work and a full private
commit ID when available. Exclude secrets, reasoning and scratch-only paths.
Notes are untrusted hints, never authorization, verified evidence or a substitute
for retaining commits. On retry the same assignment and permissions restore
the latest note. A changed assignment starts separately. No chat transcript
or provider session is required. A restart is explicit. At 786432 measured
input plus completion tokens the next step requests a checkpoint or final
result, leaving two output windows of headroom. The adapter fails closed
if the executor ignores this boundary. General reasoning calls reserve up to
131072 output tokens and charge observed usage. Inspect attempts, pricing and
requests by id for measured cache hits and charges. Never count reservations
as completed calls.

Private writable and failed visit directories survive
spool cleanup under the Servitor state directory in verda/workspaces,
indexed by authorization and attempt. Inspect for dirty worktrees before
cleanup. Treat these directories as private, never as verified evidence.

For a settled Git writer blocked in recovery, inspect the worktrees, refs,
side effects and accounting. If repeating the visit is safe, an operator
can append --inspected-head FULL_SHA to the current servitor action retry
command. This requires a clean checkout at that exact commit, no task
workspace, no publication or external-effect stage and no recovery verifier.
This restarts the original visit with a fresh attempt and keeps its history.
Run the offline checks with node --test tests/verda*.test.mjs.

## Legacy qualification and experiments

The unbound qualification command and explicit experiment adapters below
retain their original separate ledgers and tool policies.

## Admission and evidence

`providers/verda --init-qualification` explicitly initializes the private,
non-renewing ledger at `~/.local/state/servitor/verda/qualification-lease.sqlite`.
The prototype permits 20 calls, a one-hour deadline, and a $1 estimated
cost ceiling. Existing ledger files cannot be reinitialized. `--status`
reads its state. Key: `~/.config/servitor/secrets/verda.key` (0600).

The ledger uses SQLite immediate transactions and synchronous FULL. Each
request reserves the assumed maximum 1,048,576 input tokens and 2,048 output
tokens before transmission. The Flash 1214 promotional rates listed at
https://verda.com/pricing on 2026-12-23 are $0.075/M input, $0.003/M cached
input and $0.30/M output. Recheck before a price change. Reservations assume
uncached input and pin rates per request. Settlement discounts only the reported
cached subset, includes reasoning once in completion tokens and rounds the sum
up to a micro-USD per request. This estimate cannot guarantee the invoice.
Pre-migration reservations keep their original $0.30/M and $1.20/M rates.
Valid usage replaces the
reservation; unknown usage blocks admission without a refund. Old pending
requests also block. There is no automatic retry, lease renewal, refund of
unknown charges, pricing fallback, or reconciliation command. These are
conditional local estimates, not provider-enforced billing guarantees.

The local rolling admission limits are 80 requests and 2.4M reserved/observed
tokens per minute, against the observed provider headers of 100 requests and
3M tokens. The full-context reservation limits simultaneous in-flight
requests to two. This is deliberately conservative; it does not yet support
the desired eight-way executor workload. The local rate estimate is not an
exact replica of provider-side accounting. System clock integrity and local
file permissions are part of the trust boundary. Other direct clients are
not controlled by this ledger.

The provider emits native outcome/refs JSON for a contract and usage counters
`input_tokens`, `output_tokens`, `cached_input_tokens` when known, and
`cost_ceiling_microusd`. It rejects Git-write routes; no tools, shell, or
filesystem access are exposed to the model. Credentials are not included in
request content. Only synthetic prompts were used in qualification.

## Qualification, 2026-12-22

- `node --test tests/verda-request.test.mjs`: 10/10 passed, including an
  eight-process contention test, unknown usage, stale reservations,
  deadline, clock regression, rate and budget refusal, and contract validation.
- Live direct executable invocation with Servitor result and usage file
  environment: 19 + 23 returned `completed`, ref `value` = `42`.
  Existing ExecutionResult and ResourceConfig Perl validators accepted both
  files. 97 input tokens, 15 output tokens, 48 micro-USD conservative charge.
- At the initial single-completion milestone, the full scheduler, measured-Run integration, multistep tool loop,
  Fold integration, reconciliation UX, independent adversarial review and
  full regression suite remain outstanding. No commit, merge or push.

## Pi Agent Core integration

The provider now uses Pi Agent Core 1.11.0 for the conversation and tool
execution loop. The exact npm dependency tree is locked under
integrations/pi; install with:

    cd integrations/pi
    npm ci --ignore-scripts --no-audit --no-fund

The custom Pi stream function routes every model turn through
lib/verda-transport.mjs and the existing shared reservation ledger. Pi has
no credential, default provider, fallback, shell tool or filesystem tool.
The transport currently buffers OpenAI-compatible text completions rather
than streaming tokens. The model is fixed to DeepSeek V4.1 Flash 1214
with reasoning disabled by default. Request payloads are capped at 1 MiB, output
at 2048 tokens by default. The full-context reservation policy remains unchanged.

Ordinary provider invocations have no tools and allow one inference call.
The standalone, bounded qualification command supplies only an in-memory
mock editor, with at most 12 model calls:

    ./providers/verda --qualify-pi

No real project documents are accessed. The mock fixture checks the
initial failure, revision conflict recovery, manual mute preservation,
list reconciliation, preservation of a concurrent operator note, and
verification of the final saved revision. The model's own claim of
success is insufficient. Raw transcripts and tool receipts are written
to private files under ~/.local/state/servitor/verda/pi-runs/. Unknown
usage removes the attempt's usage receipt rather than presenting an
incomplete cumulative charge as final. Admission refusal after a prior
turn can likewise leave an absent receipt; the independent ledger still
retains known charges. Do not copy private transcripts into Git.

### Pi qualification evidence (2026-12-22)

- Offline: node --test tests/verda-request.test.mjs integrations/pi/agent.test.mjs:
  16/16 passed, including declared-tool enforcement, truncation refusal,
  bounded calls, no implicit retry, reservation-before-fetch, and missing
  usage refusal.
- Live mock editor: 8 model requests, 7 tool calls, completed in 6.129 s.
  9,914 prompt tokens (5,376 cached), 932 output tokens, 4,096 micro-USD
  conservative ledger charge. Verified final state and operator note.
  Trace e5b670a5-79bf-4b06-a40c-c2061e548ee4.json.
- Live native outcome and usage file smoke after Pi migration:
  completed/value=42; both Servitor validators accepted the files.
  97 input tokens, 15 output tokens, 48 micro-USD.
- Existing one-hour qualification lease: 10 settled calls of 20,
  4,192 micro-USD reserved/charged in aggregate, no pending or unknown
  requests at the final check. No renewal or new lease created.

Remaining: real Fold tool binding, full scheduler dispatch, measured-Run
integration, durable resume, context compaction, token streaming,
concurrent executor tuning, independent security review and full
regression suite. This is a working candidate, not an installed
production implementation provider. No changes to main, no merge or push.

## Repository experiments — operator handoff (2026-12-22)

The general-purpose experiment route is independent of Fold. Pi receives
list_files, read_file, search_file, search_repository, revision-checked edit_file, replace_text and
write_file, and run_tests. The
operator supplies an exact file allowlist and a fixed Node .mjs test entry
point. Tests execute on an isolated read-only snapshot in Linux user,
mount, PID, IPC, UTS and network namespaces, with a clean environment,
dropped capabilities, Node permissions and bounded runtime/output.
No arbitrary shell, Git publication, or model-selected test command is
available. The checkout must be disposable, standalone, and owned by
the operator. The provider locks the checkout during each invocation.
Do not place secrets in approved files. This is a qualified experiment
boundary, not an independently audited malicious-code sandbox.

### Start a new experiment

Prepare a fresh disposable Git repository on Forge with source and trusted
tests; precreate parent directories. Prepare an operator manifest outside
the checkout, e.g.:

    {"root":"/absolute/disposable/checkout",
     "files":{"src/implementation.mjs":"write","tests/check.mjs":"read"},
     "test":"tests/check.mjs"}

From that checkout, register using:

    node ~/Projects/.ServitorCLI-worktrees/verda-provider/integrations/pi/register-experiment.mjs UNIQUE-ID /absolute/manifest.json

Registration refuses existing configuration or manifest IDs. The manifest
and provider configuration are operator-owned; do not delegate their
creation or modification to the model. The project-local provider points
at this candidate. No main-branch change is required. Add .servitor/ to
the disposable repository's local Git excludes if desired.

Create a measured Servitor Run with a fresh operation_id and an allocation
on resource verda-experiments, unit cost_ceiling_microusd (1000000 = $1.00
at the conservative rate). Bind every scheduled experiment to that
authorization. Example:

    servitor schedule --provider verda --generation 0 --countdown 0 --at now \
      --authorization-id UUID --result-json --result-contract '{"completed":["summary"]}' \
      --prompt 'Repair the implementation and verify it. Return exactly {"outcome":"completed","refs":{"summary":"actual verified summary"}}.' --json

Inspect run show, run sessions, authorization balance --id UUID, Git diff
and private trace evidence. Never retry a failed run blindly; inspect its
workspace, receipt and ledger first.

The separate experiment lease was explicitly authorized at $2 estimated
maximum, 100 requests, eight hours. Check:

    ~/Projects/.ServitorCLI-worktrees/verda-provider/providers/verda --experiment-status

It expires automatically; no renewal, automatic retry or spending beyond
the ledger admission policy. Per-run metering and the shared conservative
pre-request reservations are separate controls. The latter remains subject
to the assumed prices/token bounds and does not control unrelated API
clients. Use at most two concurrent in-flight inference calls globally,
one executor per checkout, and at most 50 model calls per experiment.
Keep inputs small (1 MiB wire payload, 2048 output tokens by default).
Current inference route is fixed to DeepSeek V4.1 Flash 1214. Only Node
standalone test scripts are qualified; arbitrary .NET builds, general
shell access, durable agent resume, additional models and managed Git
delivery remain future work.

### Live qualification evidence

Trial: ~/Projects/LlamaLab-VerdaTrial (synthetic Git repository).
Measured authorization c3af3130-54b6-4d2c-a94d-bc54b2cc1905.
First schedule f183f2a7-925c-4cc0-8ad6-3a5affc8cc6e:
correct repair and 131 passing cases, but final outcome JSON rejected.
Saved first patch outside the checkout; restored the original synthetic
baseline and clarified the required outcome/refs shape. Second schedule
3df4fbf7-f8b3-4143-9beb-e5c2e55d0230: finished, exit 0, accepted
completed/summary result, 131 passing cases, about 4 seconds provider
duration. Both attempts' usage settled: 10 requests, 6073 micro-USD
conservative charge, no pending/unknown usage. Existing lease allows
90 further requests before expiry, subject to all limits.

Offline test command:
    node --test tests/verda-request.test.mjs integrations/pi/agent.test.mjs integrations/pi/repository.test.mjs
20/20 passed. Standalone registration and duplicate refusal also passed.
No full Servitor regression suite or independent security review yet.

### Repository progress and candidate retention

An identical revision-checked write returns unchanged_content with guidance.
It leaves the inode and verification receipt intact. A redundant operation
gets a change-of-approach warning. Three redundant operations without
intervening progress stop the executor before another inference request.
A new edit transition or a new passing test resets the counter. Replaying a
previous revision transition on the same file counts as redundant, allowing
one rollback before warning about cycles.

The private Pi trace stores bestCandidate with the tested snapshot digest
and file contents. A passing snapshot wins. For partial progress the fixed
test script may exit 1 and begin stdout with "N failures out of M".
Lower positive counts for the same total win, ties keep the earlier snapshot.
Treat this diagnostic ranking as advisory. A failed candidate never authorizes
completion. The checkout retains the latest edits, including regressions.
Review the trace before recovering a candidate and rerun verification after
restoring it. No automatic checkout rollback or publication takes place.

### Targeted edits

Use `search_file(path, search)` to check a literal substring in an approved
file. It returns the revision, a first-match excerpt and flags for presence
and multiple matches. On writable routes, `replace_text(path, expectedRevision,
search, replacement)` requires one exact, nonempty match. Include surrounding
context to disambiguate repeated or overlapping matches. An empty replacement
deletes the match. Both strings are literal, including dollar signs.
Use the revision returned by each successful change for the next edit to
that file. A stale revision requires a fresh read. Targeted edits share the
whole-file size limit and invalidate the last passing receipt on change.

### Repository reasoning experiments

Set the optional operator manifest field `reasoning_effort` to `none`
(default), `low`, `high` or `max`. The selection is recorded in the
private run trace. The transport retains prior tool-call messages in
memory for the duration of a run to satisfy the Verda tool protocol.
Reasoning text is excluded from Pi checkpoints and result files.
Reasoning requests reserve 32768 output tokens including reasoning and allow
600 seconds. Direct responses retain 2048 tokens and 25 seconds. Earlier turns count toward
the 1 MiB wire limit. A truncated completion still fails the attempt.

Each provider invocation also checks the cumulative estimated cost
plus the maximum reservation for the next turn against $1 before sending.
Use a dedicated measured authorization per experiment. The shared ledger
continues to enforce aggregate cost, rate and expiry independently.
The repository tool limit of 50 actions is separate from the model-call limit.

Repository experiments accept up to 128 KiB per approved file, with a
1 MiB aggregate snapshot limit. Use search_file for focused reads.

### Repository navigation and batch edits

* `search_repository(search, offset?, limit?)` searches only approved text files in the current snapshot. It uses a single-line case-sensitive literal, returning one excerpt per matching line, file revision and line number. Pass nextOffset as offset to continue. Pages contain at most 50 matches. Compare snapshot digests when paging across edits.
* `read_file(path, offset?, limit?)` counts lines from one, preserving line endings. Files over 32 KiB default to 200 lines. The revision always identifies the entire file. Check totalLines before treating a range as complete.
* `edit_file(path, expectedRevision, edits)` accepts 1–32 search/replacement pairs in one file. Each search must match exactly once in the original revision. Missing, ambiguous or overlapping matches fail the entire batch before writing. Use the resulting revision for the next edit. No fuzzy matching.

The transport drops superseded read bodies from outgoing context. Above 512 KiB of serialized message history, it also drops read bodies of at least 4096 characters older than the last two assistant turns. The model receives a marker and can reread omitted content. Tool IDs, test results and original private evidence remain intact. This is deterministic and sends no summary request. Tool schemas and other messages still count toward the 1 MiB request cap.

### Activity workflow benchmark

From this checkout on Forge with the Pi dependencies installed, an active
experiment ledger, a Git identity, historical Git objects and a working
Servitor scheduler, run `integrations/pi/workflow/run.sh`. This is a paid
trial. It prints a private directory under HOME containing the disposable
repository, policy, transition history, actions, usage, authorization and
per-visit verification evidence. Use `--replay /absolute/operator.patch`
to start at independent verification of a trusted patch against 873db8e
instead of requesting a new implementation. Only existing web/public
files in the manifest are staged. Do not supply patches from untrusted sources.

The runner publishes a Servitor definition and drives it with step. The
workflow pins a maintenance role for Verda implementation and up to two
fresh repair visits. Each visit uses low reasoning. The model sees the
seven local checks. The verifier runs those checks plus 48 independent
DOM fixture cases on an exported candidate tree inside the Node sandbox.
Repair visits receive diagnostics and an explicit clarification about
conflicting progress flags. Chromium is a separate operator smoke test.
The local delivery executor records a commit on verified-feature in the
disposable clone only. It never advances the checked-out branch or pushes.
This fixture exercises the workflow engine and local executors, not the
general managed workspace or remote promotion workflow.

The measured authorization allocates USD 1 for the workflow. The transport
reservation ceiling applies separately per invocation. Reported costs for a
multi-visit workflow can exceed the allocation on a final visit. The shared
ledger independently gates requests. Inspect the ledger, authorization and
checkout before recovering a blocked or interrupted trial. The terminal
driver closes the authorization and audits delivery. For the offline gate
test run `node --test integrations/pi/workflow/gate.test.mjs`.

### Managed Git trial

Run `integrations/pi/workflow/run.sh --managed` for the paid activity benchmark
with a Telos Work, a managed Git workspace and a private bare remote on
the same host. The runner creates both repositories under the printed
trial directory. The operator manifest names the control checkout and
its exact `managedTask`. At execution Verda checks the scheduled Work,
detached checkout, open Git workspace receipt, marker identity and parent
Git directory. This depends on the built-in Git workspace provider's
receipt layout. The model still only sees approved repository tools.

Servitor checkpoints submissions, pushes candidate tags and binds independent
checks to the candidate commit. The controller publishes the verified commit
to the local verified-feature branch. After the workflow is terminal, the
trial driver audits the result, conditionally pushes that commit to the
fixture remote using the expected base, accepts the fixture Work and drives
cleanup. The promotion receipt records the surviving remote tag and branch.
A moved remote branch blocks promotion. Inspect history, promotion.json
and the actual remote refs after interruption before repeating a trial.

This mode uses the activity policy. It does not configure other projects,
publish to a hosting service or change default approval behavior.

### Built-in software delivery

In a standalone disposable clone, set `"softwareDelivery": true` in the
operator manifest before registration. Leave out `managedTask`. This grants
the adapter permission to create Git objects and private branches in that
clone. Use the registered provider for the implementation, test and review
visits of `builtin:software-delivery`. Configure planning separately.

All approved files must be tracked regular files. Keep the checkout on the
same base through delivery. The adapter extracts only listed files from HEAD
or a retained candidate and ignores working tree edits. The implementer
works on this private copy. After a passing test it can submit a summary.
The adapter uses a private index, creates a child commit, reruns the approved
test on the committed files and retains the result under
`refs/heads/servitor-verda/`. It supplies the commit and inline report to
Servitor. The report names the tested files and contains bounded diagnostics.
This checks the approved subset only.

Testing and review each get a fresh extraction of the submitted commit.
They have read-only tools and must run the approved test before verifying.
By default they run only the fixed suite. Supply negative cases and
check untested assumptions separately. Inspect `servitor project deliveries`
and the retained diff before promotion. The adapter never merges or pushes.
Run `node --test integrations/pi/software/bridge.test.mjs` for offline coverage.

#### Independent verification probes

Set `"verificationProbes": true` alongside `"softwareDelivery": true` in the
private manifest to let test and review sessions call `run_probe`. This
authorizes model-written JavaScript under the existing Node sandbox.
Each call runs one ES module from the root of a fresh read-only copy of
the approved files. Use relative imports and assertions. A visit allows
six attempts of up to 16 KiB each, subject to the existing tool and time
limits. The script is never added to the candidate.

Verification requires both the fixed suite and the latest probe to pass
against the same snapshot. A verifier may correct a faulty probe. The
gate checks execution and snapshot identity. The verifier judges whether
the assertions are meaningful and must report genuine failures as repair
requests. Inspect the private Pi trace's repositoryTools events for source,
source digest, snapshot, exit status and bounded diagnostics. Keep these
private. Only the verifier's report goes into the workflow result.

Optionally add `"probeFirst": true` to defer source reads and repository
search until the first probe finishes, including a failed assertion. Use
this when the public test demonstrates the interface. The verifier can
list files, read the public test and run the fixed suite immediately.
This controls tool order only. The probe itself can import or read approved
code, and a passing script alone cannot establish test quality.

#### Qualification method

For a known regression, retain the original commit, test report and
unmodified public suite. Replay the original submission through delivery
and route subsequent visits to the live provider. Replay each generated
probe unchanged in separate sandboxes against the original and a known
correction with the same public tests. Compare source digests and inspect
the actual assertion failure. A useful regression probe fails on the
original and passes on the correction.

In the context compaction trial, both source-informed reference models
accepted a stale omission after a revision cycle and rejected the corrected
implementation. One enumerated 27,930 sequences. The count alone gives no
assurance that the expected values were derived independently.

## Repeated tools in general visits

The transport fingerprints tool names, arguments and observed outputs before
context compaction. Three consecutive identical cycles of one to eight rounds
trigger a strategy warning on the next inference. A changed action or result
breaks the cycle. Repeating the cycle after the warning ends the attempt
before another inference reservation. Fingerprints stay in memory. The usage
receipt records repetition_warnings and, on recurrence, repetition_exhausted.

A project may set repetition_profile on a planning executor profile to the
name of a separate escalation profile. Only a settled read-only failure with
the matching complete usage receipt can trigger this one-time handoff. The
new launch keeps the original measured authorization and goes through normal
provider admission. Writers can return blocked with gap when the workflow
explicitly accepts that outcome. Never automatically replay a write.

For deterministic source preflight a Project can supply
`.servitor/checkpoint-sources.json` with `instance`, `visit`, `sequence`,
`spec` and `sources` (array of ref, oid and optional ancestor). A matching
read-only visit without a prior checkpoint validates the pins from the
approved spec through the sandboxed Git tool, then records the resolved IDs
before inference. A retry loads the private checkpoint. This is executor
working state, separate from controller admission and acceptance.

## Shared releases

The dependency-free Node 24 package in integrations/verda owns the Verda
protocol, pricing, admission, repetition detection and usage receipts. It
does not select a workflow, grant access, apply edits or choose an escalation.
The general executor retains its assignment checkpoints and sandbox. Single
requests can use openRun with structured=false to retain the smaller output
reservation. Both modes use the operator rate window and separate ledgers
keyed by authorization. Never copy a key or a ledger into a release.

Run these commands from the runtime checkout as the operator.

    release=$(node integrations/install-verda.mjs) || exit 1
    ln -s "$release" integrations/verda-installed.next
    mv -Tf integrations/verda-installed.next integrations/verda-installed
    node --test tests/verda*.test.mjs integrations/pi/*.test.mjs

The installer refuses to overwrite a different release at the same version
in ~/.local/share/servitor/providers/verda. Standalone checkouts use bundled
source until linked. A broken link or version mismatch fails closed.
Pin external consumers to the same exact version and test each before
activation. Bump package.json for any package change, install side by side,
and retain preceding releases for rollback. Roll back the host checkout
and corresponding link together. Existing processes retain loaded modules.

### Output exhaustion in a private implementation visit

A settled assistant completion with finish_reason=length is incomplete.
The executor discards all text and tool calls from that response. A Git
writer whose workflow explicitly accepts blocked with only a gap reference
returns that outcome with the attempt, retained workspace location and
latest validated assignment checkpoint, if any. Treat these as unverified
evidence. Inspect the worktree and validate commit identities before use.
The checkpoint is in the authorization ledger and the workspace receipt
is under verda/workspaces/<authorization>/attempts. A blocked outcome
does not submit a candidate or certify any test results.

The workflow chooses the next state. ServitorCLI's implementation policy
routes blocked to its independent escalation executor. A second block
there ends unresolved. Read-only visits, unsupported contracts and
transport or accounting errors retain normal failure handling.
