# Present a file in Fold

When the operator asks to see a file or a passage would help them answer a question, use `present` to show the working copy beside the active conversation. Leave focus and Sync unchanged.

For Telos, set `workspace` to the visit's absolute `cwd` and `session` to its `instance`. Run this from the workspace to show the Project specification.

```bash
root=$(servitor project specification | jq -er '.snapshot.root | select(type == "string" and startswith("/"))') &&
path="$root/project.md" &&
test -f "$path" &&
target=$(foldeditor ctl locate Telos "$workspace" "$session") &&
socket=$(jq -er '.socket' <<<"$target") &&
tab=$(jq -er '.tabId' <<<"$target") &&
foldeditor ctl "$socket" run present \
  "$(jq -nc --arg path "$path" --arg tabId "$tab" '{path:$path,tabId:$tabId}')"
```

For another file, use its absolute path. Locate the conversation again for each presentation and pass the returned tab ID so a tab switch cancels a stale request. If the file, tools or matching session are unavailable, continue without presenting. Never guess a specification directory or use another session. The working copy can differ from the revision pinned to the visit.
