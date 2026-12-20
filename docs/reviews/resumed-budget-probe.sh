#!/bin/bash
# Compare a resumed adapter's actual context with the scheduler's admission
# revision. Only a temporary scheduler, project and provider are used.
set -euo pipefail
umask 077
cli=$(realpath "$(dirname "$0")/../../bin/servitor")
scratch=$(mktemp -d)
trap 'rm -rf -- "$scratch"' EXIT
cd "$scratch"
export XDG_STATE_HOME="$scratch/state" PATH="$scratch:$PATH" FIXTURE="$scratch"
mkdir -p .servitor/{providers,workflows}
cat > at <<'SH'
#!/bin/sh
sh || :
echo 'job 1 at now' >&2
SH
cat > .servitor/providers/local-meter <<'SH'
#!/bin/sh
set -eu
cat >/dev/null
cp "$SERVITOR_EXECUTOR_REQUEST" "$FIXTURE/$SERVITOR_RUN_ID.request"
"$SERVITOR_CLI" executor context > "$FIXTURE/$SERVITOR_RUN_ID.context"
echo "$SERVITOR_RUN_ID" >> "$FIXTURE/calls"
echo '{"credits":1}' > "$SERVITOR_USAGE_FILE"
echo '{"outcome":"ok","refs":{}}' > "$SERVITOR_RESULT_FILE"
SH
chmod +x at .servitor/providers/local-meter
cat > .servitor/workflows/review.json <<'JSON'
{
  "version":1,"id":"review",
  "definition":{"initial":"assess","states":["assess","done"],"terminal":["done"],
    "transitions":[{"name":"finish","from":"assess","to":"done","requires":[]}]},
  "policy":{"states":{"assess":{"provider":"local-meter","workflow_catalog":true,
    "recovery":{"read_only":true},"outcomes":{"ok":"finish"}}}}
}
JSON
cat > .servitor/workflows.json <<'JSON'
{"version":1,"entry_points":{"brief":"review"},"workflows":{"review":".servitor/workflows/review.json"}}
JSON
cat > .servitor/resources.json <<'JSON'
{"version":1,"providers":{"local-meter":"pool"},"resources":{"pool":{}},"reports":{"local-meter":["credits"]}}
JSON
cat > grant <<'JSON'
{"mode":"measured","objective":"Meter probe","operation_id":"meter-probe","allocations":[{"resource":"pool","unit":"credits","amount":1}]}
JSON
run=$("$cli" authorization create --file grant | jq -er .authorization_id)
start() {
    jq -n --arg run "$run" --arg id "$1" '{id:$id,title:$id,brief:$id,authorization_id:$run}' > brief
    "$cli" project brief --file brief >/dev/null
}
await_state() {
    local i
    for i in {1..80}; do
        "$cli" action list --instance "$1" > action
        if jq -e --arg state "$2" '.state==$state' action >/dev/null; then return; fi
        "$cli" step > last
        sleep .03
    done
    cat last >&2
    return 1
}
start first
await_state first applied
start second
await_state second admission_wait
launch=$(jq -er '.data.launch_id' action)
test "$(wc -l <calls)" = 1
"$cli" authorization increase --id "$run" --expected 1 --operation-id replenish \
    --resource pool --unit credits --amount 1 >/dev/null
await_state second applied
test "$(jq -er '.data.launch_id' action)" = "$launch"
test "$(wc -l <calls)" = 2
"$cli" resource usage --run "$launch" > usage
jq -e '.entries|length==1 and .[0].authorization_revision==2' usage >/dev/null
jq -n --slurpfile ctx "$launch.context" --slurpfile req "$launch.request" --slurpfile usage usage '
  {admitted:$usage[0].entries[0].authorization_revision,
   request:$req[0].workflow_catalog.run.revision,
   context:$ctx[0].workflow_catalog.run.revision,
   seen_balance:$ctx[0].workflow_catalog.run.resources.pool.units.credits}
' > comparison
cat comparison
jq -e '.context == .admitted and .request == .admitted' comparison >/dev/null
