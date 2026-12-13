# Proposing a project workflow change

Use an existing Telos Work revision to describe the improvement and its acceptance criteria. The proposal records a comparison against one configured project selection. Submitting it leaves the active workflow and Work state unchanged.

## Record a proposal

Save a request like this as `proposal.json`. Replace the Work reference with the `ref` returned by `servitor telos work show --id WORK`. Use a selection from `.servitor/workflows.json`. Supply the proposed workflow and evaluator as project-relative artifact paths or `builtin:NAME` sources. Neither needs to be registered as a project default.

```json
{
  "operation_id": "review-1",
  "work": "telos:work:12345678-1234-1234-1234-123456789abc:1",
  "selection": "delivery",
  "proposed": ".servitor/trials/delivery.json",
  "evaluator": ".servitor/trials/compare.json",
  "failure": "Repeated checks inspect the same unchanged tree.",
  "benefit": "Reduce repeated work while still detecting broken integrations.",
  "cases": {
    "broken": {
      "inputs": {"expected": "alpha", "observed": "wrong"},
      "grants": {}
    },
    "repaired": {
      "inputs": {"expected": "alpha", "observed": "alpha"},
      "grants": {}
    }
  }
}
```

```sh
servitor project propose --file proposal.json
servitor project proposals
servitor project proposals --id review-1
```

Use `--file -` to read JSON from standard input. Each named case carries an inputs object and a grants object. Their contents belong to the comparison. A declared grant confers no permissions. The CLI records the case data verbatim as JSON values, so avoid including credentials.

## What survives a restart

Submission resolves the Work and its source Spec in the current project. Servitor validates all three workflow artifacts using the static checks from `workflow check`. It validates definitions in temporary state without probing executors. The receipt includes a digest over the request, resolved Work, normalized artifacts and configured policies, including children. The list command omits the snapshot. Looking up an operation returns the full receipt.

Retry with the same operation ID and request after a lost response. Servitor returns the committed snapshot even if files or the Work have since changed. Reusing the ID with a different request fails. Use a new ID to capture new file contents at the same paths.

## Proposal scope

This command records a proposal only. It does not run the cases, modify project configuration, accept Work or grant authority to adopt a change. Static validation cannot establish whether an evaluator makes good judgments. The snapshot contains executor and effect adapter digests where the controller pins them. It does not archive external binaries, provider implementations or files mentioned in case inputs. The comparison command checks the executors and grant separately.

See the [roadmap](../ROADMAP.md) and [restart tests](../tests/workflow-proposal.t).

## Run a local comparison

The first runner supports a pair of local workflows. Each nonterminal stage uses `executor` and `outcomes`. Use a case with nonempty string values for its input refs and an empty grants object. Work handoffs, role bindings, child workflows, provider dispatch and external effect stages are outside this runner. The evaluator stays pinned for later assessment.

On Linux, supply Bubblewrap (`bwrap` with unprivileged user namespaces and `--disable-userns`), `prlimit`, `timeout` and the normal Servitor dependencies on a trusted PATH. Both environments must pass a startup check before either executor runs.

Choose a committed Git tree and create a grant file outside the checkout. Use the complete proposal digest returned by `project proposals --id review-1` and the full commit ID from `git rev-parse HEAD`. A grant identifies one case, proposal and commit. The operator authorizes execution by explicitly supplying the file. The file is local input, without a signature or separate identity check.

```json
{
  "proposal_digest": "<proposal digest>",
  "case": "broken",
  "commit": "<commit ID>"
}
```

```sh
servitor project compare --id review-1 --case broken --grant "$HOME/review-1.json"
servitor project comparison --id review-1 --case broken
```

Servitor copies each executor and verifies its digest before starting either workflow. It rereads the grant before each visit. Removing or changing the grant prevents subsequent launches. An already running visit may finish.

Each side gets a private checkout of the committed files at `/project` without Git metadata, a private `/state` for HOME and XDG state, and a separate workflow database outside the executor environment. The two sides can write identical relative paths without sharing files. Each executor runs as `/executor` in a fresh Bubblewrap invocation with an empty starting environment, isolated network, temporary `/tmp` and read-only system runtime directories. Only the side's project and state directories persist across its visits. Treat committed content as visible to both executors.

This runner allows up to 64 visits per side, 45 seconds per visit and 4 MiB per output file. These limits do not bound aggregate disk, process or memory use. Use trusted local executors. The runner records terminal states, transitions, returned refs and comparison inputs. It discards the temporary trees, so return evidence through workflow refs.

## Recover a capture

One completed comparison is retained per project, operation ID and case. Retrying that key returns the existing capture before checking execution authority or reading files. Use a new proposal ID for a fresh run or another commit. If interrupted before the combined capture commits, a retry needs the grant and runs both disposable workflows again. No evaluation, adoption or live publication occurs.

See the [comparison and interruption test](../tests/workflow-comparison.t).

## Assess the stored cases

Finish a comparison for each case in the proposal. The assessment command runs the original evaluator once over the complete set. It uses the same local executor restrictions as comparison. It needs the pinned evaluator executable and Bubblewrap. The two compared executors and their source checkout can be absent.

Create a separate local grant for this assessment. Use the proposal's `digest` and each comparison's `capture.digest`. For the example above, a grant file would contain the following fields.

```json
{
  "proposal_digest": "<proposal digest>",
  "assessment_id": "review-a",
  "captures": {
    "broken": "<broken capture digest>",
    "repaired": "<repaired capture digest>"
  }
}
```

```sh
servitor project assess --id review-1 --assessment review-a --grant "$HOME/assessment.json"
servitor project assessments --id review-1
servitor project assessments --id review-1 --assessment review-a
```

Each visit checks the grant. Missing cases, mismatched digests or a changed evaluator prevent a new judgment. Grant files are operator-supplied local inputs with the same trust boundary as comparison grants.

### Evaluator inputs and outputs

The evaluator starts with empty private project and state directories. The initial workflow refs include `evidence`, a path to a read-only JSON file, and `evidence_digest`, the SHA-256 digest of its bytes.

| JSON field | Meaning |
| --- | --- |
| `version` | Evidence format version 1 |
| `proposal_digest` | Identity of the pinned proposal |
| `request` | Original proposal including failure, benefit and cases |
| `work` | Resolved Work revision, criteria and source Spec |
| `captures` | Case names mapped to stored captures, including their digests |

For a case, inspect `runs.base.current.result` and `runs.alternatives.proposed.result` inside its capture. Each result includes the terminal state, refs and transition history. Treat workflow outputs as evidence from the compared runs. The evaluator defines how to interpret them and what to return. The engine saves the terminal state, refs and transitions under `receipt.result`. There is no built-in ranking or automatic adoption.

### Recovery and reassessment

The assessment name identifies one judgment within a project and proposal. A retry of a committed name returns its saved receipt even if the grant or executables are gone. An interruption before commit may require rerunning the evaluator. Neither path reruns the compared workflows. Use a new name and matching grant for a fresh judgment over the same evidence. The original remains available.
