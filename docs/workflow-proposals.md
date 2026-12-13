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

## Scope

This command records a proposal only. It does not run the cases, modify project configuration, accept Work or grant authority to adopt a change. Static validation cannot establish whether an evaluator makes good judgments. The snapshot contains executor and effect adapter digests where the controller pins them. It does not archive external binaries, provider implementations or files mentioned in case inputs. A future execution must independently verify its environment and current authority.

See the [roadmap](../ROADMAP.md) and [restart tests](../tests/workflow-proposal.t).
