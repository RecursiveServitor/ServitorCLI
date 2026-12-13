# Executor API

A workflow executor can invoke the CLI from any language. Servitor sets `SERVITOR_CLI` to the absolute path of the launcher for controller-dispatched local executors and scheduled workflow providers. Their helpers can use it without consuming the request on stdin. Pass the environment through to tools that need it.

| Command | Input | Successful stdout |
| --- | --- | --- |
| `servitor executor context` | Current dispatch environment | The same JSON request supplied to the visit |
| `servitor executor trace INSTANCE` | Workflow instance ID | One JSON object with `instance`, `definition` and `history` |
| `servitor executor put` | Bytes on stdin | One JSON object with `ref` and `bytes` |
| `servitor executor get REF` | A ref returned by put | Exact bytes, including any original final newline |

Failures exit nonzero and report diagnostics on stderr. Only `context` requires a dispatch. A separately scheduled child job has its own inputs and does not inherit the parent's visit request. Outside dispatch, use the CLI from the project directory.

## Write a tool and hand its output to another visit

This example assumes a local stage whose project maps `ready` to a transition accepting a `report` ref. It uses Bash and jq. Only the final result goes to the executor's stdout.

```bash
set -euo pipefail
cli=$SERVITOR_CLI
visit=$("$cli" executor context)
instance=$(jq -er '.instance' <<<"$visit")
report=$("$cli" executor trace "$instance" |
  jq '{steps: [.history[].name], revision: .definition.revision}' |
  "$cli" executor put | jq -er '.ref')
jq -cn --arg ref "$report" '{outcome:"ready", refs:{report:$ref}}'
```

A later executor receiving that ref can retrieve it and run any project-supplied program on it.

```bash
set -euo pipefail
ref=$("$SERVITOR_CLI" executor context | jq -er '.refs.report')
"$SERVITOR_CLI" executor get "$ref" | ./tools/interpret-report
```

The report can equally be a patch, archive, proposed workflow, new checker or uninterpreted binary. Decide which tools to trust and run in the project. Storage never executes the content or activates a change. The [integration fixture](../tests/executor.t) uses two strategies and a separate project program that decides whether to publish a result. Its requirements are private to that program.

## Compose with existing operations

- Read the launch's `instance`, `sequence`, `visit`, `refs` and `launch_id` from context. Optional fields depend on the [dispatch contract](servitor.md#policy-and-executor-contract). A trace is a fresh read. Its instance contains the initial refs and observed head. Its definition is pinned to the instance revision. History contains applied transitions through that head, ordered by sequence. For a launch-time view of transitions, keep entries at or below the request sequence.
- Discover other runs with `servitor workflow instance list`. Inspect attempts and failures with `servitor action list --instance ID` and `servitor action history ACTION`. A trace excludes pending attempts, controller policy, and provider logs.
- Use [existing commands](cli-reference.md) for Work, queue submissions, workflow definitions, instances, transitions and decisions. Return the normal visit result for controller-managed transitions. No separate registration of an analysis method or artifact type is required.

## Storage and trust

Artifacts live in the project's local controller state under the active XDG state directory. A task checkout uses the dispatch's project scope. Identical bytes produce the same `sha256:` ref. Each project must store its own copy. A ref alone carries no permissions, author identity or verdict. The CLI checks the digest on retrieval. Publishing identical bytes is safe to retry. References in workflow history outlive temporary workspaces.

Putting bytes writes persistent state even if the visit later fails. There is no automatic garbage collection, remote replication or access isolation between processes running under the same OS account. Store only material the project permits. Environment variables route requests and do not enforce permissions. A sandboxed or remote provider needs access to the launcher, request and state to use this local API. A project that needs enforcement against untrusted executors must control who can write the target or invoke the effect.
