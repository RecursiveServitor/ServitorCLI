# LastCall delivery capability check

21 December 2026 · [First-use trial](lastcall-2026-12-21.md) · [Operator guide](../servitor.md#check-delivery-capabilities)

**The read-only route stopped before implementation.** Changing the Project profile let the same approved workflow proceed. The implementation could retain a commit. Two independent verification visits could read that commit and neither could write to Git.

## What ran on Forge

I used a fresh disposable Project with a measured Run, a real approval decision, the bundled Codex adapter and a retained check named `browser-v2`. The workflow followed the [direct verification fixture](../../tests/direct-verification.t). The fixed browser command was granted before selection. I changed only the Project executor profile after the blocker.

The Codex CLI sandbox, Git operations, job runner, Chromium and controller were real. A test double supplied the structured model responses and synthetic credit reports. The approved text and scripted judgments were fixture data. The implementation committed the existing [LastCall revision 2](lastcall/LastCall-v2.html) on a private branch. This trial tests permissions and recovery. The [earlier live Sol trial](lastcall-2026-12-21.md) covers product generation and the actual six obligations.

| Step | Observation |
| --- | --- |
| Setup | One scripted visit selected the workflow. |
| First preparation | The default sandbox could not retain a scratch commit. Servitor reported `preparation_blocked` with the Project setting to change. No implementation, job or verification had run. |
| Route correction | I kept the original route first and added a second `codex` route with `git_write: true`. The check read the probe file back from Git. Only the writable alternative entered the implementation plan. |
| Implementation | The sandbox created commit `b31fee2fb2b953a05100a048e545ee8cccaafe5e` on `private/lastcall` and returned to the original branch. The disposable clone was removed at the end of the test. |
| Browser | The command ran once on the exact candidate. The HTML SHA-256 was `9fc337570b456a8fee53c767fcbe102983e168eb6031873df1a140d0c503104f`, matching the amended product. |
| Verification | Each read-only sandbox read the committed HTML and verified its digest. Both attempts to create `.git/write-test` failed with a read-only filesystem error. The final review cited the original job. |
| Accounting | Four scripted provider visits consumed four synthetic credits. The approval and Run were unchanged. No pending charge remained. |

Chromium 159.0.8154.6 ran offline in Europe/Copenhagen and America/New_York. For both 25 and 40 minutes, each zone passed all 1,440 pickup minutes, 12 invalid inputs and 12 subsequent corrections. That gives 5,760 valid cases and 48 invalid-input and recovery pairs, with zero page errors or external requests.

## Fresh installation

In a second empty checkout I ran `servitor init --preset codex` with Codex CLI 0.173.0 and registered the shipped software delivery example as `implementation`. I ran `servitor workflow check implementation` after each change.

1. The default profile failed the Git check and identified `git_write` in `.servitor/executors.json`.
2. Setting `git_write` on that route passed. The report showed the grant only on `implement`. The two verifier routes had no grant.
3. Requiring both Git and a browser on `implement` failed with a suggestion to use a named check or a browser-capable adapter.

The checkout still had no index, probe file or refs after all three checks.

## Concurrent Project lookup

I reproduced a separate failure during parallel tests. A writable Codex sandbox briefly created an empty `/tmp/.git`. Other checkouts without a repository could pick up that ancestor and lose their own Project settings. I observed creation and removal with the shared temporary directory enabled and no such marker with it excluded.

The scratch probe excludes shared temporary directories from its writable roots. The controller and provider lookup skip empty ancestor markers while recognizing real enclosing repositories and linked worktrees. A marker in the working directory still goes through the existing local validation path.

## Repeatable checks

```sh
prove tests/execution-capabilities.t
perl tests/direct-verification.t capability
```

The regression runs passed 2,175 checks across 38 distinct suites, counting the expanded capability suite once. The parallel run overlapped the real sandbox and browser trial.

These tests use local doubles for Codex and a small shell check. They cover profile validation, fallback filtering, evidence of a retained commit, Project identity, same-approval recovery and independent verification. The [browser replay](lastcall/replay.cjs) separately exercises the saved HTML with Playwright and Chromium.

The probe does not test Codex credentials, Project-specific hooks or browser availability inside a provider. Custom adapter declarations are operator assertions. The browser grant authorizes a particular command. Its result is still required on the submitted commit.
