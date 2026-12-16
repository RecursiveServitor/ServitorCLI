#!/bin/bash
set -euo pipefail
root=$(cd "$(dirname "$0")/.." && pwd)
cli=$root/bin/servitor
tmp=$(mktemp -d)
trap 'rm -rf -- "$tmp"' EXIT
cd "$tmp"
export TMPDIR="$tmp" XDG_STATE_HOME="$tmp/state" PATH="$tmp:/usr/bin:/bin"
unset SERVITOR_RUN_ID SERVITOR_CALLER_MANIFEST SERVITOR_JOB_ID
export SERVITOR_GENERATION=1 SERVITOR_COUNTDOWN=1 SERVITOR_CALLER_PROMPT="$tmp/prompt"
printf 'parent task\n' > prompt
mkdir -p .servitor/providers
cat > .servitor/providers/scripted <<'SH'
#!/bin/sh
cat > "input-$SERVITOR_RUN_ID"
echo called >> providers
test ! -e fail
SH
cat > at <<'SH'
#!/bin/sh
set -eu
if ! test -f accepted; then
    cat > accepted
    echo "$SERVITOR_JOB_ID" > original
    kill -KILL "$PPID"
    exit
fi
if ! test -f replay; then
    cat > replay
    echo "$SERVITOR_JOB_ID" > second
    # The replay wins the race. The original delivery must be fenced.
    sh replay
    if sh accepted 2>duplicate; then exit 1; fi
else
    sh || :
fi
echo 'job 1 at now' >&2
SH
chmod +x at .servitor/providers/scripted
key=bf67730c-c50a-47b6-91d2-9204e46a64e8
db=$XDG_STATE_HOME/servitor/runs.sqlite3
submit() {
    "$cli" job --command /bin/sh --arg -c --arg "echo ran >> calls; echo output; exit $1" |
        "$cli" schedule --launch-key "$key" --json --provider scripted --continue
}
echo '1..12'
if submit 7 >lost 2>log; then exit 1; fi
job=$(cat original)
test "$job" = "$(sqlite3 "$db" "SELECT id FROM jobs WHERE run='$key'")"
"$cli" run show "$key" > pending
echo 'ok 1 - command identity committed before submission'
submit 7 >receipt 2>log
cmp original second
test "$(cat calls)" = ran
test "$(cat providers)" = called
echo 'ok 2 - lost receipt preserves job identity and fences duplicate entry'
JOB="$job" RUN="$key" perl -MJSON::PP -ne '
 my $r=decode_json($_);
 die unless $r->{run_id} eq $ENV{RUN} && $r->{job_id} eq $ENV{JOB}' receipt
grep -Fxq "Job ID: $job" log
submit 7 >again 2>log
cmp receipt again
grep -Fxq "Job ID: $job" log
echo 'ok 3 - first successful receipt matches completed replay'
JOB="$job" perl -MJSON::PP -ne '
 my $r=decode_json($_); my $j=$r->{job};
 die unless $j->{id} eq $ENV{JOB} && $j->{state} eq "pending" && !defined $j->{exit_status} && !defined $j->{evidence}' pending
echo 'ok 4 - read-only lookup recovers pending job from launch key'
check_result() {
    "$cli" run show "$key" | JOB="$job" perl -MJSON::PP -ne '
        my $r=decode_json($_); my $j=$r->{job};
        die unless $r->{state} eq "finished" && $j->{id} eq $ENV{JOB} && $j->{state} eq "finished" &&
            $j->{exit_status} == 7 && $j->{evidence} eq "$ENV{XDG_STATE_HOME}/servitor/job-results/$ENV{JOB}" && -s $j->{evidence}'
}
check_result
test "$(sqlite3 "$db" "SELECT typeof(exit_status) FROM jobs WHERE run='$key'")" = integer
echo 'ok 5 - command exit 7 and durable evidence survive successful provider'
"$cli" schedule --after-job "$job" --provider scripted --prompt observe --json >subscriber 2>log
sub=$(perl -MJSON::PP -ne 'my $r=decode_json($_); die if exists $r->{job_id}; print $r->{run_id}' subscriber)
grep -Fxq 'Exit status: 7' "input-$sub"
test "$(cat calls)" = ran
echo 'ok 6 - late subscriber consumes the original result without running the job again'
if submit 8 >conflict 2>log; then exit 1; fi
grep -q launch_key_conflict log
test ! -s conflict
check_result
echo 'ok 7 - conflicting command leaves the receipt intact'
sqlite3 "$db" "UPDATE jobs SET exit_status=char(34)||'7'||char(34) WHERE run='$key'"
check_result
echo 'ok 8 - quoted historical exits remain readable'
rm "$XDG_STATE_HOME/servitor/job-results/$job"
"$cli" run show "$key" | perl -MJSON::PP -ne '
    my $j=decode_json($_)->{job}; die unless $j->{exit_status} == 7 && !defined $j->{evidence}'
echo 'ok 9 - missing output does not erase the exit status'
touch fail
"$cli" job --command /bin/true | "$cli" schedule --provider scripted --continue --json >receipt 2>log
key=$(perl -MJSON::PP -ne 'my $r=decode_json($_); die unless $r->{job_id}; print $r->{run_id}' receipt)
"$cli" run show "$key" | perl -MJSON::PP -ne '
    my $r=decode_json($_); my $j=$r->{job};
    die unless $r->{state} eq "failed" && $j->{state} eq "finished" && defined $j->{exit_status} && $j->{exit_status} == 0 && -s $j->{evidence}'
echo 'ok 10 - silent successful command stays distinct from a failed provider'
sqlite3 "$db" "UPDATE jobs SET exit_status=NULL WHERE run='$key'"
unavailable() {
    "$cli" run show "$key" | perl -MJSON::PP -ne '
        my $j=decode_json($_)->{job}; die unless $j->{state} eq "unavailable" && !defined $j->{exit_status} && !defined $j->{evidence}'
}
unavailable
echo 'ok 11 - terminal launch without a recorded job result is unavailable'
sqlite3 "$db" "UPDATE runs SET state='job' WHERE id='$key';
    UPDATE jobs SET runner=$$, identity='stale' WHERE run='$key'"
unavailable
echo 'ok 12 - a reused PID cannot keep an unpublished job pending'
