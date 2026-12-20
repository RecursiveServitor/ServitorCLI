# Workspace Telos across a specification change

21 December 2026 · Forge · Codex subscription · `gpt-6.2-sol` with medium effort · [Operator guide](../servitor.md#discuss-the-opened-revision-with-telos)

## Trial

I published a synthetic Market receipt specification to a local bare repository. Revision 1 required one receipt per row and used €19.90 as its example settlement. I opened it in an isolated Workspace with the `analyst` profile and started a conversation. Sol asked whether to explain the rule or the example.

While that question was open, I published revision 2 with €21.35 as the settlement. I removed the `analyst` profile from the configuration and reopened the Project with the `telos` profile. Both profiles used the same Sol model. I asked the original conversation and a fresh conversation to explain the example in one sentence, including its amount and revision.

| Conversation | Profile | Revision | Sol's reported amount | Workspace attempts |
| --- | --- | ---: | ---: | ---: |
| Resumed | analyst | 1 | €19.90 | 2 |
| Fresh | telos | 2 | €21.35 | 1 |

The original question mentioned €19.90, so the answers alone cannot establish what context reached the model. After saving, `--show` returned the complete revision 1 document and its original digest. The [scripted regression](../../tests/workspace-discussion.t) separately inspects each provider request, including a failed visit and retry, after the source has gone offline. It verifies the pinned route, document, original message and answer history.

## Receipts

| Record | Identifier |
| --- | --- |
| Project | `58933804-d962-4b85-9240-f25a7622c6e8` |
| Specification | `cb900852-02ce-4f73-a031-34fce5c25814` |
| Revision 1 commit | `eaaa985814c9b0b7dd3c8494aad618789d960553` |
| Revision 2 commit | `cc601a4dd82408483383a104d2081d4e656e61f5` |
| Resumed Run | `bc6d23ec-e0d2-4418-ada1-f81cf30f941a` |
| Fresh Run | `25618542-ca9a-4bea-a32c-f02ffb093ccb` |

All three launches exited successfully and reported usage. The original Run reported 85 output tokens, the fresh Run 52. Both had zero pending attempts. The publisher had zero Runs and zero Work records. Its published revision remained 2.

These conversations treated the document as unverified. Saving an answer preserved it in the Workspace. Submission of a change to an existing Project is a separate step still to be implemented.
