# A live Telos interview before Project creation

20 December 2026 · Forge · Codex subscription · `gpt-6.2-sol` with medium effort

## Setup and outcome

I used isolated XDG configuration and state directories for the trial. I ran `servitor workspace init --model gpt-6.2-sol --effort medium` and started a conversation in an empty directory.

```sh
servitor workspace telos --id payout \
  'I want a small payout receipt tool for market vendors. Each row has an estimate and a settled amount, sometimes different. Before drafting, ask me which amount to display and why.'
```

At sequence 1, Telos asked which amount the receipt should display and why. I switched to a Git checkout with its own `.servitor/providers/codex` adapter. That adapter would have written a marker if invoked.

```sh
servitor workspace telos --id payout --expected 1 \
  'Display only the settled amount. It is the amount the vendor actually received. One receipt per row. Format 1990 cents as EUR 19.90 even if the estimate is 1989. Make a brief now.'
servitor workspace telos --id payout --expected 3 --save
```

The draft required one receipt per input row, only the settled amount and two decimal places. Its example correctly displayed **EUR 19.90**. The caller's marker was absent. The initial directory was empty. Sequence 4 retained the exact draft and original Run. The Workspace had no Git repository, Specs or Work.

## Accounting

Run `fc38ebd8-abc1-4649-9939-c27ea51068e0` had two successful launches, two usage reports and no pending attempts after save.

| Turn | Launch | Input tokens | Output tokens |
| --- | --- | ---: | ---: |
| Question | `81075825-feef-4d08-91f3-e2e880bc76da` | 18,620 | 44 |
| Draft | `fb8f705d-25b9-4612-ae74-412ddcc12be7` | 17,624 | 150 |

The [scripted suite](../../tests/workspace-telos.t) also covers revision, replay, failure and retry. The saved brief ends this trial. Selecting it for a new Project and granting that Project execution authority remain separate steps.
