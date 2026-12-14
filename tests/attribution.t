#!/bin/bash
set -euo pipefail
cli=$(realpath "$(dirname "$0")/../bin/servitor")
tmp=$(mktemp -d)
trap 'rm -rf -- "$tmp"' EXIT
cd "$tmp"
export PATH="$tmp:$PATH" XDG_STATE_HOME="$tmp/state" CLI="$cli"
unset SERVITOR_RUN_ID SERVITOR_COUNTDOWN SERVITOR_GENERATION SERVITOR_CONTROL_PROJECT
mkdir -p .servitor/providers
printf '#!/bin/sh\nexec /bin/sh\n' > at
printf '#!/bin/sh\ncat >/dev/null\nexit 17\n' > .servitor/providers/alpha
cat > .servitor/providers/beta <<'SH'
#!/bin/sh
set -eu
cat >/dev/null
"$CLI" schedule --provider child --prompt child --countdown 0 >&2
SH
cat > .servitor/providers/child <<'SH'
#!/bin/sh
cat >/dev/null
echo "${SERVITOR_SHADOW_AUTHORIZATION_ID:-none}" >> "$XDG_STATE_HOME/observed"
SH
chmod +x at .servitor/providers/*
export SERVITOR_ALPHA_FALLBACK=beta
field() { perl -MJSON::PP -e 'my $k=shift; while (<STDIN>) {print decode_json($_)->{$k}, "\n"}' "$1"; }
create_trial() {
  printf '{"objective":"Trial","operation_id":"%s"}' "$1" | "$cli" authorization create --file - | field authorization_id
}
a=$(create_trial a)
b=$(create_trial b)
read -r key < /proc/sys/kernel/random/uuid
launch=(schedule --generation 1 --json --provider alpha --prompt task --countdown 2 --launch-key "$key" --shadow-authorization-id)
echo '1..7'
"$cli" "${launch[@]}" "$a" >/dev/null
"$cli" "${launch[@]}" "$a" >/dev/null
"$cli" authorization launches --id "$a" > trace
[[ $(field provider <trace) = $'alpha\nbeta\nchild' ]]
[[ $(cat "$XDG_STATE_HOME/observed") = "$a" ]]
echo 'ok 1 - fallback, delegation and replay share one Run'
if "$cli" "${launch[@]}" "$b"; then exit 1; fi
echo 'ok 2 - launch replay rejects a changed Run'
child=$(field launch_id <trace | tail -1)
[[ $("$cli" run show "$child" | field shadow_authorization_id) = "$a" ]]
[[ $("$cli" run sessions "$key" | field shadow_authorization_id) = "$a"$'\n'"$a" ]]
echo 'ok 3 - inspect launch and both provider attempts'
attempt=$(field attempt_id <trace | tail -1)
resume=(schedule --generation 1 --prompt resume --resume-attempt "$attempt")
if "$cli" "${resume[@]}" --shadow-authorization-id "$b"; then exit 1; fi
[[ -z $("$cli" authorization launches --id "$b") ]]
echo 'ok 4 - conflicting resume creates no launch'
"$cli" "${resume[@]}"
[[ $("$cli" authorization launches --id "$a" | wc -l) = 4 ]]
echo 'ok 5 - resume inherits the source attempt Run'
SERVITOR_SHADOW_AUTHORIZATION_ID="$a" "$cli" schedule --generation 1 --provider child --prompt ordinary
[[ $(tail -1 "$XDG_STATE_HOME/observed") = none ]]
echo 'ok 6 - ambient metadata cannot bind an independent launch'
mkdir -p other/.servitor/providers
cp .servitor/providers/child other/.servitor/providers/
cd other
if "$cli" authorization launches --id "$a"; then exit 1; fi
if "$cli" schedule --generation 1 --provider child --prompt foreign --shadow-authorization-id "$a"; then exit 1; fi
echo 'ok 7 - another project cannot inspect or bind the Run'
