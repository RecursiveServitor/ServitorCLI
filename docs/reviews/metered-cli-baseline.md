# Metered Run CLI Contract — Baseline & Consumer Risk Audit

The [acceptance suite](../../tests/metered-cli-contract.t) exercises ordinary CLI calls and web API compatibility for `servitor authorization` and `servitor resource`.

## Verification on 22 December 2026

At `77bb85e`, all 1,457 checks across 13 Perl suites passed, along with eight web authorization tests. All seven acceptance groups passed. A valid provider name without a resource mapping returns 44. Invalid provider syntax returns 2.

Independent review of `bbeaa7b` identified a race between reading usage entries and computing totals. In a separate replay, reconciliation supplied three credits between those reads. Both `resource list` and `resource usage --run` reported missing usage alongside the three credits. After the [snapshot fix](../../tests/resource-snapshot.t), each command reported the earlier state consistently and the next invocation showed the three credits.

The findings below describe the original baseline.

## Baseline Acceptance Run (`a930c57`)

The baseline run used isolated `HOME`/`XDG_*` under `TMPDIR`, stubbed `at`/`agy`/`codex`, closed stdin by default, no live providers or jobs. Existing unit tests (`tests/authorization.t` and `tests/resources.t`) pass (187/187 checks, 9s).

`tests/metered-cli-contract.t` ran in 23s with **2/7 subtests passing** and **5/7 failing** on expected baseline contract gaps:

| Subtest | Baseline Result | Observed Baseline Behavior |
|---|---|---|
| 1. `help succeeds without touching state` | FAIL (113/123 failed) | `authorization -h/--help` and `resource --help` pass; `resource -h` exits 255; all `authorization` and `resource` subcommand `-h/--help` calls fail; `resource resume -h/--help` treats the flag as an entry ID and crashes with `no such table: admission_checkpoints`; `resource` help fallthrough initializes `runs.sqlite3` and the state directory. |
| 2. `empty queries succeed with intact JSON/JSONL shapes` | PASS (31/31) | `authorization list`, `resource catalog`, `resource defaults`, `resource quota` succeed with empty/intact JSON(L) and do not create `runs.sqlite3`; `resource list`, `resource usage`, and `resource usage --run UUID` return intact empty collections. |
| 3. `valid missing targets exit 44` | FAIL (11/33 failed) | Stdout is empty and stderr is non-empty, but all 11 missing-target calls exit 255 or 1 instead of 44 (`authorization show/history/launches/balance/pause/resume/close/increase`, `authorization create` with missing `telos:spec`, `resource reconcile`, `resource resume`). |
| 4. `bad syntax and invalid requests exit 2` | FAIL (38/120 failed) | Private `resource _policy`/`_begin` already exit 2 via `bin/servitor`, stdout stays empty, and no unintended authorizations are written; all 38 ordinary bad-syntax/invalid-request calls exit 255 instead of 2. |
| 5. `combined authorization and resource lifecycle` | FAIL (12/166 failed) | All 154 positive JSON/JSONL purity, replay, reconciliation, balance, and no-double-debit assertions pass; only the 12 ordinary-CLI failure exit codes fail (exit 1 or 255 instead of 2, 49, or 73). |
| 6. `bounded SQLite lock contention exits 75` | FAIL (1/20 failed) | `authorization list` exits 75 in ~10s (`<30s`) with empty stdout and useful stderr via `StateDB::query`; `resource usage` exits 5 (`database is locked`) via `Runs::query` instead of 75. Both recover cleanly after unlock. |
| 7. `SERVITOR_API_ERRORS=1 compatibility preserved` | PASS (12/12) | Existing API exit codes (`64`, `44`, `49`, `73`, `76`, `79`) and empty stdout are preserved. |

## Consumer Compatibility Audit & Risks

### 1. `web/server.mjs` (`SERVITOR_API_ERRORS=1`)
- `web/server.mjs` invokes `bin/servitor` with `SERVITOR_API_ERRORS=1` (and `SERVITOR_API_PROJECT` for `authorization`) for:
  - `authorization list`, `create --file -`, `show|balance|history|launches --id UUID`, `pause|resume|increase|close`
  - `resource defaults`, `resource catalog`
- **Exit-code mapping risk:** `web/server.mjs` maps `64 -> 400 invalid_input`, `44 -> 404 not_found`, `49 -> 409 authorization_conflict`, `73 -> 409 operation_conflict`, `75 -> 503 busy`, `76 -> 422 invalid_resources`, `77 -> 409 project_changed`, `79 -> 422 invalid_defaults`.
  - Switching ordinary CLI invalid-input exits to `2` must **not** replace `64`, `76`, or `79` when `SERVITOR_API_ERRORS=1` is set; otherwise `web/server.mjs` will treat those failures as unhandled `500` errors.
- **Read-only discovery risk:** `tests/web/authorizations.mjs` asserts that `resource catalog`, `resource defaults`, and `authorization list` do not create `runs.sqlite3`. Help and discovery paths must remain strictly read-only.

### 2. Controller (`servitor`), Scheduler (`schedule`), and Provider Loop (`lib/provider-loop`)
- `servitor` calls `lib/resource` directly (bypassing `bin/servitor`) for internal subcommands `_policy` and `_probe` via `meter_query`, expecting pure JSON on stdout and exit 0 on success.
- `lib/provider-loop` calls `lib/resource` directly for `_begin` and `_finish`, parsing stdout tokens (`:waiting`, `<resource>:<base64>:<route_json>`, `quota_retry`, `quota_uncertain`).
- `bin/servitor` blocks `resource _*` on the public CLI with exit 2 (`case ${1:-} in _*) exit 2 ;; esac`).
- **Risk:** Refactors to `lib/resource` argument parsing or help handling must preserve the exact private `_prepare`, `_policy`, `_probe`, `_begin`, and `_finish` wire protocol and must not emit diagnostics onto stdout or break `servitor` / `lib/provider-loop`.

### 3. `lib/executor`
- `lib/executor` uses `RunAccounting::usage_lock()` (for `recheck`) and `ProviderQuota::snapshot` (for `quota`) and `StateDB::query` / `Runs::query`.
- **Risk:** Any change to `RunAccounting::usage_lock()` or `Runs::query` error handling (such as exiting 75 on SQLite busy) must keep `lib/executor` and `ProviderQuota::snapshot` compatible and avoid printing non-JSON text to stdout.

### 4. `lib/Authorization.pm` -> `telos spec show` Subprocess
- `Authorization::create` invokes `telos spec show --id UUID --revision REV` to validate pinned `telos:spec:UUID:REV` references.
- On baseline `a930c57`, `telos` only exits `44` for missing records when `SERVITOR_API_ERRORS` is set; without it, `telos` dies with exit `255`.
- **Risk:** In ordinary CLI mode (no `SERVITOR_API_ERRORS`), `Authorization::create` cannot distinguish a missing spec revision (`44`) from an unexpected `telos` failure unless it passes `SERVITOR_API_ERRORS=1` (or an explicit typed classification) to the child `telos` invocation rather than parsing English stderr.

### 5. `lib/StateDB.pm` vs `lib/Runs.pm` Busy & Guard Classification
- `StateDB::query` already classifies SQLite busy locks as exit `75`, whereas `Runs::query` (used throughout `lib/resource`, `lib/ProviderQuota.pm`, and `lib/AdmissionWait.pm`) currently lets `sqlite3` fail with raw exit code (`5`) and `die "sqlite3 failed\n"`.
- `StateDB::query` currently only maps `CHECK constraint failed: authorization_(missing|operation_conflict|revision_conflict)` to `44`/`73`/`49` when `SERVITOR_API_ERRORS` is set.
- **Risk:** Extending `StateDB::query` and `Runs::query` for ordinary CLI mode must keep `stderr` useful in ordinary mode (unlike silent `exit 49` / `exit 73` in API mode) and must avoid masking unexpected internal SQLite errors as user errors.

### 6. `lib/resource` Validation Order & Table Existence
- On baseline, `lib/resource` acquires `usage_lock()` and runs `CREATE TABLE IF NOT EXISTS ...` before dispatching `list`, `usage`, `reconcile`, or rejecting unknown subcommands/flags.
- `resource resume` runs before table initialization and queries `admission_checkpoints` directly, crashing with `no such table: admission_checkpoints` when `runs.sqlite3` has no checkpoints table (including on `resource resume -h` or `resource resume <missing-uuid>`).
- **Risk:** Subcommand help and argument validation must run before `usage_lock()` and schema initialization, and missing-table reads for `resume` / `reconcile` must classify missing targets as `44` cleanly without touching state or crashing.
