#!/bin/bash
set -euo pipefail
root=$(cd "$(dirname "$0")/.." && pwd)
cli=$root/bin/servitor
scratch=$(mktemp -d)
trap 'rm -rf -- "$scratch"' EXIT
export FIXTURE=$scratch XDG_STATE_HOME="$scratch/state" REAL_SQLITE
REAL_SQLITE=$(command -v sqlite3)
mkdir "$scratch/project" "$scratch/bin" "$scratch/atq"
export PATH="$scratch/bin:$PATH"
cd "$scratch/project"

cat > "$FIXTURE/bin/at" <<'AT'
#!/bin/bash
set -euo pipefail
if [[ -f "$FIXTURE/cut-submit" ]]; then
    [[ $(ps -p "$PPID" -o args=) == *'/schedule '* ]] || exit 5
    rm "$FIXTURE/cut-submit"
    kill -KILL "$PPID"
    exit 1
fi
count=$(cat "$FIXTURE/submissions" 2>/dev/null || echo 0)
count=$((count+1))
echo "$count" > "$FIXTURE/submissions"
{
    for name in "${!SERVITOR_@}"; do printf 'export %s=%q\n' "$name" "${!name}"; done
    cat
} > "$FIXTURE/atq/$count"
echo "job $count at now" >&2
AT
cat > "$FIXTURE/bin/atq" <<'ATQ'
#!/bin/bash
test ! -f "$FIXTURE/queue-unavailable" || exit 1
for path in "$FIXTURE"/atq/*; do
    if test -f "$path"; then echo "${path##*/} now"; fi
done
ATQ
cat > "$FIXTURE/bin/fixture-provider" <<'PROVIDER'
#!/bin/sh
set -eu
cat >/dev/null
echo $$ > "$FIXTURE/adapter-pid"
echo entered >> "$FIXTURE/provider-calls"
for retry in $(seq 1 400); do
    test ! -f "$FIXTURE/release" || break
    sleep .025
done
test -f "$FIXTURE/release"
touch "$FIXTURE/completed"
printf '%s\n' '{"outcome":"ready","refs":{"intent":"Write guide","basis":"Brief","deliverables":"Guide","authority":"{\"version\":1,\"decisions\":[],\"technical\":[]}","contracts":"{\"version\":1,\"retired\":[],\"entities\":[]}"}}' > "$SERVITOR_RESULT_FILE"
printf '%s\n' '{"tokens":1}' > "$SERVITOR_USAGE_FILE"
PROVIDER
# Freeze the run-show read after it has obtained the live row. Then let
# the provider commit its receipt and exit before run show probes the PID.
cat > "$FIXTURE/bin/sqlite3" <<'SQLITE'
#!/bin/bash
set -euo pipefail
if test -f "$FIXTURE/cut" && [[ "${*: -1}" == */runs.sqlite3 ]] && [[ "$*" == *-readonly* ]]; then
    sql=$(cat)
    response=$(printf '%s\n' "$sql" | "$REAL_SQLITE" "$@")
    if [[ "$sql" == *'r.pid,r.identity,x.body,x.attempt_id,a.provider'* ]]; then
        rm "$FIXTURE/cut"
        pid=$(jq -er '.[0] | select(.state=="provider") | .pid' <<< "$response")
        touch "$FIXTURE/release"
        for retry in $(seq 1 400); do
            state=$(ps -p "$pid" -o stat= || :)
            if [[ -z "$state" || "$state" == Z* ]]; then break; fi
            sleep .025
        done
        [[ -z "$state" || "$state" == Z* ]]
        "$REAL_SQLITE" "$XDG_STATE_HOME/servitor/runs.sqlite3" \
            "SELECT state FROM runs WHERE state='finished';" | grep -qx finished
    fi
    printf '%s\n' "$response"
    exit
fi
exec "$REAL_SQLITE" "$@"
SQLITE
chmod +x "$FIXTURE/bin/"*

until_event() {
    local event=$1
    shift
    for retry in $(seq 1 48); do
        "$cli" step > "$FIXTURE/step"
        if jq -e --arg event "$event" '.event==$event' "$FIXTURE/step" >/dev/null; then return; fi
        if jq -e '.event=="blocked" or .status=="idle"' "$FIXTURE/step" >/dev/null; then break; fi
    done
    cat "$FIXTURE/step" >&2
    return 1
}

echo '1..12'
start_brief() {
"$cli" init --provider fixture --executable "$FIXTURE/bin/fixture-provider" --subscription >/dev/null
printf '{"id":"brief","title":"Durability fixture","brief":"Draft a short guide."}\n' > brief.json
authorization=$("$cli" project brief --file brief.json | jq -er .authorization_id)
}
start_brief
touch "$FIXTURE/cut-submit"
for retry in $(seq 1 48); do
    "$cli" step > "$FIXTURE/step" || break
    test -f "$FIXTURE/cut-submit" || break
done
test ! -e "$FIXTURE/cut-submit"
launch=$("$cli" run list | jq -er .run_id)
"$cli" run show "$launch" | jq -e '.state=="submitting"' >/dev/null
timeout 25 "$cli" drain > "$FIXTURE/drain"
tail -n1 "$FIXTURE/drain" | jq -e '.status=="drained"' >/dev/null
"$cli" run show "$launch" | jq -e '.state=="resubmit"' >/dev/null
test ! -f "$FIXTURE/submissions"
echo 'ok - Drain parks an interrupted submission without dispatching'
"$cli" resume >/dev/null
until_event launch_dispatched
test "$("$cli" run list | jq -er .run_id)" = "$launch"
echo 'ok - Resume recovers the original launch after losing the submitter'
"$cli" step | jq -e '.status=="waiting"' >/dev/null
test "$(cat "$FIXTURE/submissions")" = 1
echo 'ok - A job present in the queue is not resubmitted'

mv "$FIXTURE/atq/1" "$FIXTURE/old-job"
touch "$FIXTURE/queue-unavailable"
"$cli" step | jq -e '.status=="waiting"' >/dev/null
rm "$FIXTURE/queue-unavailable"
echo 'ok - An unavailable queue cannot establish that its job disappeared'

mkdir "$FIXTURE/cut-sqlite"
ln -s "$root/tests/servitor-test-sqlite" "$FIXTURE/cut-sqlite/sqlite3"
cut_status=0
PATH="$FIXTURE/cut-sqlite:$PATH" SERVITOR_TEST_SQLITE="$REAL_SQLITE" \
    SERVITOR_TEST_CUT=scheduler_queue_entry_lost SERVITOR_TEST_CUT_MARKER="$FIXTURE/receipt-cut" \
    "$cli" step >/dev/null || cut_status=$?
test "$cut_status" -eq 137
test -s "$FIXTURE/receipt-cut"
"$cli" run show "$launch" | jq -e '.state=="resubmit"' >/dev/null
"$cli" action list --instance brief | jq -se '[.[]|select(.state=="running")] | length==1' >/dev/null
echo 'ok - Scheduler parking survives a cut before the controller acknowledges it'

timeout 10 "$cli" drain > "$FIXTURE/drain"
tail -n1 "$FIXTURE/drain" | jq -e '.status=="drained"' >/dev/null
"$cli" run show "$launch" | jq -e '.state=="resubmit"' >/dev/null
test "$(cat "$FIXTURE/submissions")" = 1
echo 'ok - Drain parks a lost queue entry without dispatching'

if bash "$FIXTURE/old-job" > "$FIXTURE/late-log" 2>&1; then exit 1; fi
test ! -e "$FIXTURE/provider-calls"
echo 'ok - Late scheduler scripts cannot enter while parked'

"$cli" resume >/dev/null
until_event launch_dispatched
test "$(cat "$FIXTURE/submissions")" = 2
test "$("$cli" run list | jq -er .run_id)" = "$launch"
"$cli" run show "$launch" | jq -e '.state=="queued" and (.detail|startswith("fixture @ "))' >/dev/null
echo 'ok - Resume submits the same launch key and leaves no new Run'

mv "$FIXTURE/atq/2" "$FIXTURE/replacement-job"
bash "$FIXTURE/replacement-job" > "$FIXTURE/worker-log" 2>&1 &
worker=$!
for retry in $(seq 1 400); do
    test ! -f "$FIXTURE/provider-calls" || break
    sleep .025
done
test -f "$FIXTURE/provider-calls"
if bash "$FIXTURE/old-job" > "$FIXTURE/late-log" 2>&1; then exit 1; fi
test "$(wc -l < "$FIXTURE/provider-calls")" = 1
echo 'ok - A late duplicate cannot enter the replacement launch'

touch "$FIXTURE/cut"
"$cli" step | jq -e '.event=="executor_result"' >/dev/null
wait "$worker"
test ! -e "$FIXTURE/cut"
"$cli" run show "$launch" | jq -e '.state=="finished" and .result.outcome=="ready"' >/dev/null
echo 'ok - Re-read a successful receipt when the runner exits during inspection'

until_event transition_receipt
"$cli" workflow transition history --id brief | jq -e '.name=="ready"' >/dev/null
"$cli" authorization launches --id "$authorization" |
    jq -se 'length==1 and .[0].exit_status==0 and .[0].usage_state=="reported"' >/dev/null
echo 'ok - The original workflow advances with one accounted attempt'

# Lose the runner after the adapter starts, without terminating its child.
rm "$FIXTURE"/{provider-calls,release,completed,submissions,adapter-pid}
export XDG_STATE_HOME="$scratch/orphan-state"
mkdir "$scratch/orphan"
cd "$scratch/orphan"
start_brief
until_event launch_dispatched
launch=$("$cli" run list | jq -er .run_id)
bash "$FIXTURE/atq/1" > "$FIXTURE/orphan-log" 2>&1 &
worker=$!
for retry in $(seq 1 400); do
    test ! -f "$FIXTURE/provider-calls" || break
    sleep .025
done
adapter=$(cat "$FIXTURE/adapter-pid")
test "$("$cli" run show "$launch" | jq -er .pid)" = "$worker"
kill -KILL "$worker"
wait "$worker" 2>/dev/null || :
"$cli" run show "$launch" | jq -e '.runner_lost' >/dev/null
"$cli" stop "$launch" >/dev/null
"$cli" run show "$launch" | jq -e '.state=="stopped"' >/dev/null
perl -I"$root/lib" -MRuns -e 'die "adapter survived stop" if Runs::identity($ARGV[0])' "$adapter"
touch "$FIXTURE/release"
test ! -e "$FIXTURE/completed"
"$cli" authorization launches --id "$authorization" |
    jq -se 'length==1 and .[0].exit_status==null and .[0].usage_state=="missing"' >/dev/null
echo 'ok - Stop terminates an orphaned adapter without inventing usage or exit status'
