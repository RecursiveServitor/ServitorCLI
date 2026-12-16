# Checks on retained delivery commits

16 December 2026 · [Configuration](../servitor.md#grant-setup-a-check-on-a-retained-commit) · [Integration tests](../../tests/retained-check.t) · [Managed workspace trial](workflow-jobs-2026-12-16.md)

The software delivery starter can submit a commit from a private branch without a managed Work workspace. Servitor can now release the provider, run a granted check on that commit and offer the original session a return visit. The executor can still finish inline.

## What ran on Forge

All 15 focused suites passed 596 top-level tests. The eight new subtests contained 111 assertions. No live model budget was used.

The fixture used real Git repositories and local processes, fresh controller processes, scripted providers and synthetic Run credits. A scripted designer exercised the bundled Setup installation and selection stages with simplified intake. The software delivery starter's inline and named routes were validated separately against its independent verification stage.

| Case | Observation |
| --- | --- |
| Contended slot | The executor ended its visit with one credit left. The check waited for the shared slot and ran once. Moving the submitting branch while a tag retained the commit preserved the exact input. |
| Return | The provider received the submitted ID, exit status 7 and captured output under the same Run. Servitor offered the original session handle. Each provider call cost one synthetic credit. |
| Lost reference | Removing the last reference while queued prevented execution. Removing it during execution or after recording the result made the receipt stale before settlement. |
| Cleanup | Completion and cancellation removed the temporary repository. The original HEAD, index, dirty file, untracked file and worktree registrations survived. A tag created by the check stayed private. |
| Setup | The installed artifact referenced only `unit`. Changing its grant after selection changed the catalog revision. The selected workflow still ran the pinned command. |
| Authority | Unknown names, another selection's grant and attempts to override the command, provider or resource failed. An existing installer could not adopt added or modified checks. |
| Inline | The provider finished in one visit while the build slot was occupied. No check started. |

## Limits and next trial

The temporary repository contains a shallow checkout without initialized submodules. Commands remain trusted local processes. The trial covered a controller restart and orderly cancellation. Abrupt loss of the machine or runner could leave temporary files.

The scripted test demonstrates routing and accounting. It cannot establish how a live designer chooses a check or how much the return visit costs. Compare matched inline and suspended deliveries under measured Sol Runs, including time to start unrelated work, incremental usage and independent delivery evidence.
