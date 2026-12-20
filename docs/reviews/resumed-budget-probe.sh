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
cat > "$FIXTURE/$SERVITOR_RUN_ID.prompt"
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
route=${1:-direct}
case "$route" in
    profile)
        jq 'del(.policy.states.assess.provider) | .policy.states.assess.executor_profile="assessor"' \
            .servitor/workflows/review.json > review
        mv review .servitor/workflows/review.json
        echo '{"version":1,"executors":{"assessor":{"providers":[{"provider":"local-meter"}]}}}' > .servitor/executors.json
        ;;
    direct) ;;
    *) exit 2 ;;
esac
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
    jq -n --arg run "$run" --arg id "$1" '{id:$id,title:$id,brief:($id+" · Ændring €19.90"),authorization_id:$run}' > brief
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
jq -e '.data.workflow_catalog | select(.run.revision==1 and .run.resources.pool.units.credits.remaining==0)' action > pinned
# Keep the controller's published inputs byte-for-byte, even when the
# admission changes. The scheduler renders the updated visit per attempt.
saved=("$XDG_STATE_HOME"/servitor/servitor/*/launches/"$launch"/request.json)
if [[ $route == profile ]]; then saved+=("$(dirname "${saved[0]}")/visit.json"); fi
sha256sum "${saved[@]}" > checksums
test "$(wc -l <calls)" = 1
"$cli" authorization increase --id "$run" --expected 1 --operation-id replenish \
    --resource pool --unit credits --amount 1 >/dev/null
"$cli" authorization balance --id "$run" > expected
await_state second applied
jq -e --slurpfile pinned pinned '.data.workflow_catalog==$pinned[0]' action >/dev/null
test "$(jq -er '.data.launch_id' action)" = "$launch"
sha256sum -c --status checksums
test "$(wc -l <calls)" = 2
"$cli" resource usage --run "$launch" > usage
jq -e '.entries|length==1 and .[0].authorization_revision==2' usage >/dev/null
jq -Rc --arg id "$launch" 'fromjson? | select(type=="object" and .launch_id==$id and .workflow_catalog)' \
    "$launch.prompt" > visit
jq -n --slurpfile prompt visit --slurpfile ctx "$launch.context" --slurpfile req "$launch.request" --slurpfile usage usage '
  {admitted:$usage[0].entries[0].authorization_revision,
   prompt:$prompt[0].workflow_catalog.run.revision,
   request:$req[0].workflow_catalog.run.revision,
   context:$ctx[0].workflow_catalog.run.revision,
   seen_balance:$ctx[0].workflow_catalog.run.resources.pool.units.credits}
' > comparison
cat comparison
jq -ne --arg route "$route" --arg id "$launch" --slurpfile expected expected --slurpfile pinned pinned \
    --slurpfile prompt visit --slurpfile ctx "$launch.context" --slurpfile req "$launch.request" \
    --slurpfile original "${saved[-1]}" '
    ($pinned[0] | .run=$expected[0]) as $catalog |
    $expected[0].revision==2 and $expected[0].resources.pool.units.credits.remaining==1 and
    $expected[0].resources.pool.pending==0 and
    ([$prompt,$ctx,$req] | all(length==1 and .[0].launch_id==$id and .[0].workflow_catalog==$catalog)) and
    $prompt[0]==($original[0] | .workflow_catalog=$catalog) and $ctx[0]==$req[0] and
    (if $route=="profile" then
        $prompt[0].executor_profile=="assessor" and $prompt[0].executor_route==null and
        $prompt[0].executor_plan==null and $ctx[0].executor_route.provider=="local-meter" and
        ($prompt[0] | del(.executor_profile))==($ctx[0] | del(.executor_route))
     else $prompt[0]==$ctx[0] end)
' >/dev/null
