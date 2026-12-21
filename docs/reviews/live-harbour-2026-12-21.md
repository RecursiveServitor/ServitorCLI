# Harbour · A saved Workspace change across a new publication

21 December 2026 · Forge · ServitorCLI [4612f60](https://github.com/RecursiveServitor/ServitorCLI/commit/4612f60b73efd57aa2131d2a233051a72bc3839b) · [Operator guide](../servitor.md#submit-a-saved-change-to-the-publishing-project)

**Sol applied the saved label change and preserved the newer privacy rule.** The controller waited for approval. The reviewed Markdown, Git file and local publication matched byte for byte.

## What changed when

| Revision | Receipt amount | Payout reference |
| --- | --- | --- |
| 1 · Workspace discussion | €19.90 | Reproduce the full reference exactly. |
| 2 · Project submission | €19.90 | Mask long references. Show `HARBOUR-0073` as `…0073`. |
| 3 · Approved proposal | Settled €19.90 | Keep the masking rule, including the exception for short references. |

The trial used a disposable publishing checkout, a local bare `Harbour.Specification.git` repository and a private Workspace. All three live calls used the Codex subscription with `gpt-6.2-sol` at medium effort. The two starting revisions were synthetic fixtures.

I opened revision 1 in the Workspace and asked Telos for a short change brief. I saved the following response **before** introducing the reference rule.

```markdown
# Harbour — Receipt display change

On every receipt, prefix the settled amount with the literal label `Settled` followed by exactly one space.

**Example:** `Settled €19.90`

All other requirements remain unchanged.
```

I published revision 2 independently. It replaced the full-reference requirement with an ellipsis and the last four characters for long references. References of four characters or fewer retain every character, including leading zeroes. Neither the Workspace prompt nor the saved answer supplied this rule.

## Submission and review

1. From the publishing checkout, `servitor project submit --workspace harbour --from settlement --preview` showed both revisions. Submitting without a choice returned the identical comparison and exited with code 3. The Project had zero Runs and zero workflow instances.
2. I accepted revision 2 with `--accept-revision 2`. The interpreter received the exact saved Markdown and the exact revision 2 body. Its acceptance criteria included both `Settled €19.90` and `…0073`. The Spec writer retained the general rule, the short-reference exception, one receipt per settled payout, two decimal places and the prohibition on estimates.
3. I checked the pending review and stepped the controller again. It returned `idle`. The same decision remained open, Git still held the revision 2 text and the local publication was still revision 2.
4. I approved the synthetic proposal using the review visit and subject digest. Revision 3 was a direct child of revision 2. The workflow reached `published` with no open decisions. The SHA-256 of the review, Git’s `project.md` and the local Telos body was `70d1506190649b2ef0fca77e690001b8154d7e6a183dbb2f0ef887c89f5f4ef0`.
5. Replaying the submission returned the original Run and interview, targeting revision 2 with current revision 3. Reopening the repository in the Workspace read revision 3. The original conversation still showed its identical revision 1 snapshot, history and saved answer.

## Run accounting

| Scope | Attempts | Input tokens | Output tokens | Pending |
| --- | ---: | ---: | ---: | ---: |
| Workspace · discussion | 1 | 19,019 | 76 | 0 |
| Project · interpretation and drafting | 2 | 42,948 | 699 | 0 |

All attempts exited successfully. The individual usage reports summed to the corresponding Run balances. The Project interpreter and writer shared the Project Run. Each scope contained exactly one measured Run.

| Record | Identifier |
| --- | --- |
| Project | `d9b7e827-1dbb-49c1-9629-78f15c56a10a` |
| Specification | `8c1389ad-e019-48e5-8883-b1ede0436e06` |
| Workspace Run | `29878a29-1bdd-4b9e-976e-627179f01861` |
| Project Run | `56f66ae7-6a9d-4640-953e-8a2973574177` |
| Revision 1 commit | `fbfe32b0146caae7e3aa850fc87a50599177d17f` |
| Revision 2 commit | `cd616119bb09f911962be56132f516a259edfdf7` |
| Revision 3 commit | `ba659ef1a9722731596d90397e59ac155dbe1151` |

This trial ended at specification publication. It exercised an independent change. A newer requirement that directly conflicts with the saved brief still needs an operator decision. The [scripted regression](../../tests/project-submit.t) checks that the writer receives the newer base through the workflow, waits for approval and publishes exactly what was reviewed.
