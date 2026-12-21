#!/bin/bash
# Local Codex sandbox only. No model invocation, credentials or existing Project.
set -euo pipefail
repo=$(cd "$(dirname "$0")/../../.." && pwd -P)
unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_COMMON_DIR GIT_OBJECT_DIRECTORY
probe=$(mktemp -d)
trap 'rm -rf -- "$probe"' EXIT
unset SERVITOR_TEST_RUN_DIR SERVITOR_CONTROL_PROJECT SERVITOR_EXECUTOR_SCOPE
export XDG_STATE_HOME="$probe/state" PATH="$repo/bin:$PATH"
mkdir "$probe/project"
cd "$probe/project"
git init -q --template=
stored=$(printf 'existing' |servitor executor put |jq -er .ref)
export existing=$(find "$XDG_STATE_HOME" -type f -name "${stored#sha256:}")
test -f "$existing"
spool="$XDG_STATE_HOME/servitor/admissions/attempt"
mkdir -p "$spool"
printf 'sentinel' > "$XDG_STATE_HOME/servitor/servitor.sqlite3"
printf 'sibling' > "$spool/request"
SERVITOR_TEST_RUN_DIR=$(mktemp -d "$spool/test-run-XXXXXXXX")
export SERVITOR_TEST_RUN_DIR
roots=$(jq -cn --arg git "$PWD/.git" --arg stage "$SERVITOR_TEST_RUN_DIR" '[$git,$stage]')
codex sandbox -c 'sandbox_mode="workspace-write"' \
    -c 'sandbox_workspace_write.exclude_slash_tmp=true' \
    -c 'sandbox_workspace_write.exclude_tmpdir_env_var=true' \
    -c "sandbox_workspace_write.writable_roots=$roots" -- bash -c '
    set -euo pipefail
    for path in "$existing" "$XDG_STATE_HOME/servitor/servitor.sqlite3" "$SERVITOR_TEST_RUN_DIR/../request" "$(dirname "$existing")/other"; do
        if (printf mutation >> "$path") 2>/dev/null; then echo "Unexpected write to $path" >&2; exit 1; fi
    done
    ref=$(printf "staged data" |servitor executor put |jq -er .ref)
    test "$(servitor executor get "$ref")" = "staged data"
    test "$(servitor executor get "$1")" = existing
' probe "$stored"
test "$(cat "$existing")" = existing
test "$(cat "$spool/request")" = sibling
test "$(cat "$XDG_STATE_HOME/servitor/servitor.sqlite3")" = sentinel
test ! -e "$(dirname "$existing")/other"
echo 'Staging and retrieval passed. All protected files unchanged.'
