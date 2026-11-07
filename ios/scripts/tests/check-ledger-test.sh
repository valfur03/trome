#!/bin/sh
# The check ledger: each check that runs as a Simulator job, and each check that check-record.sh runs (make server-check),
# adds one JSON line to <git common dir>/factory-checks.jsonl, with the highest load and the lowest idle CPU of the Mac
# during the check, and a write that fails never changes the end of the job.
# No Simulator: a fake xcrun, a fake iostat, a lock and a repo of the test.
set -eu
tests=$(cd "$(dirname "$0")" && pwd)
scripts=$(cd "$tests/.." && pwd)
state=$(mktemp -d)
failures=0
export FAKE_SIM_STATE="$state" PATH="$tests/bin:$PATH" RATP_SIM_LOCK="$state/lock" TROME_LOGS="$state/logs" \
    GIT_CONFIG_NOSYSTEM=1 GIT_CONFIG_GLOBAL=/dev/null
unset RATP_SIM_SIZE RATP_SIM_SLOTS RATP_SIM_HELD_LOCK RATP_SIM_HELD_PID RATP_SIM_MERGE RATP_SIM_KIND \
    FACTORY_CHECK_WHERE TROME_CHECK_LEDGER TROME_CHECK_RESULT TROME_LOAD_SAMPLE_SECONDS CI || true

# A fake iostat, first on PATH: its first call gives the interval load 12.50 and 70% idle, its second 40.25 and 5% idle,
# and each later call 3.00 and 90% idle, so the highest load and the lowest idle of a check that saw two samples are known.
# It waits the interval (-w) before its line, as iostat does, and marks its third call: by then, the first two lines are in.
mkdir "$state/bin"
cat > "$state/bin/iostat" << 'IOSTAT'
#!/bin/sh
wait_seconds=1
while [ $# -gt 0 ]; do
    [ "$1" != -w ] || wait_seconds=$2
    shift
done
calls=$(($(cat "$FAKE_SIM_STATE/iostat-calls" 2> /dev/null || echo 0) + 1))
echo "$calls" > "$FAKE_SIM_STATE/iostat-calls"
[ "$calls" -lt 3 ] || touch "$FAKE_SIM_STATE/sampled-twice"
printf '      cpu    load average\n us sy id   1m   5m   15m\n 20 10 70  9.00 8.00 7.00\n'
trap 'kill $! 2> /dev/null; exit 0' TERM
sleep "$wait_seconds" &
wait $!
case "$calls" in
    1) echo " 20 10 70  12.50 8.00 7.00" ;;
    2) echo " 60 35  5  40.25 9.00 7.00" ;;
    *) echo "  5  5 90  3.00 8.00 7.00" ;;
esac
IOSTAT
chmod +x "$state/bin/iostat"
PATH="$state/bin:$PATH"

# A watcher that does nothing, so that no job starts the real one.
mkdir "$state/idle-watcher"
printf 'trap "kill \\$!; exit" TERM\nsleep 600 &\nwait\n' > "$state/idle-watcher/sim-lock.sh"
(/bin/sh "$state/idle-watcher/sim-lock.sh" watch "$(sed -n 's/^watcher_version=//p' "$scripts/sim-lock.sh")" > /dev/null 2>&1 &
    echo $! > "$state/idle-watcher/pid")
echo "$(cat "$state/idle-watcher/pid")" > "$RATP_SIM_LOCK.slots-watcher"

cleanup() {
    kill "$(cat "$state/idle-watcher/pid")" ${background:-} 2> /dev/null || true
    chmod -R u+w "$state" 2> /dev/null || true
    rm -rf "$state"
}
trap cleanup EXIT

expect() {
    if [ "$2" = "$3" ]; then
        echo "ok   $1"
    else
        echo "FAIL $1: expected '$3', got '$2'"
        failures=$((failures + 1))
    fi
}

wait_for() {
    tries=0
    until "$@" || [ "$tries" -ge 20 ]; do
        sleep 1
        tries=$((tries + 1))
    done
}

# A repo with its main folder and a worktree named as the worktree of a task, each with the lock script.
repo="$state/repo"
git init -q -b main "$repo"
git -C "$repo" -c user.name=t -c user.email=t@example.com commit -q --allow-empty -m one
git -C "$repo" worktree add -q -b task/77 "$state/worktrees/task-77"
task="$state/worktrees/task-77"
git -C "$task" -c user.name=t -c user.email=t@example.com commit -q --allow-empty -m two
for folder in "$repo" "$task"; do
    mkdir -p "$folder/ios/scripts"
    cp "$scripts/sim-lock.sh" "$scripts/simulator.sh" "$scripts/check-ledger.sh" "$scripts/check-record.sh" "$folder/ios/scripts/"
done
ledger="$repo/.git/factory-checks.jsonl"

# Prints the fields of line $1 of the ledger, or "invalid" when it is not a JSON object with every field.
field() {
    python3 -I - "$ledger" "$1" "$2" << 'PYTHON'
import json, re, sys
lines = open(sys.argv[1]).read().splitlines()
entry = json.loads(lines[int(sys.argv[2]) - 1])
keys = ["at", "check", "result", "seconds", "waited", "where", "commit", "task", "load_max", "idle_min"]
if sorted(entry) != sorted(keys) or not re.fullmatch(r"\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d[+-]\d\d:\d\d", entry["at"]):
    print("invalid")
elif not isinstance(entry["seconds"], int) or not isinstance(entry["waited"], int):
    print("invalid")
elif not all(entry[k] is None or isinstance(entry[k], (int, float)) for k in ("load_max", "idle_min")):
    print("invalid")
else:
    print(entry[sys.argv[3]])
PYTHON
}

lines() {
    if [ -f "$ledger" ]; then wc -l < "$ledger" | tr -d ' '; else echo 0; fi
}

status=0
RATP_SIM_KIND=e2e "$task/ios/scripts/sim-lock.sh" job true || status=$?
expect "a green job ends with its own exit status" "$status" "0"
expect "a job in a worktree writes the ledger of the common git folder" "$(lines)" "1"
expect "the line names the check" "$(field 1 check)" "e2e"
expect "a job that exits 0 is green" "$(field 1 result)" "green"
expect "with no FACTORY_CHECK_WHERE, the place is branch" "$(field 1 where)" "branch"
expect "the line has the commit of the worktree" "$(field 1 commit)" "$(git -C "$task" rev-parse HEAD)"
expect "the task comes from the folder name" "$(field 1 task)" "TASK-77"
expect "a job that ended before the first sample of the load has no load" "$(field 1 load_max) $(field 1 idle_min)" "None None"

status=0
FACTORY_CHECK_WHERE=main RATP_SIM_KIND=release-run "$task/ios/scripts/sim-lock.sh" job sh -c 'exit 3' || status=$?
expect "a red job ends with its own exit status" "$status" "3"
expect "a job that fails is red" "$(field 2 result)" "red"
expect "the place comes from FACTORY_CHECK_WHERE" "$(field 2 where)" "main"

RATP_SIM_KIND=e2e "$task/ios/scripts/sim-lock.sh" job sh -c 'echo flaky > "$TROME_CHECK_RESULT"'
expect "a job that passed on a retry, and says so, is flaky" "$(field 3 result)" "flaky"

RATP_SIM_KIND=e2e "$task/ios/scripts/sim-lock.sh" job sh -c 'echo flaky > "$TROME_CHECK_RESULT"; exit 1' || true
expect "a job that says flaky but fails is red" "$(field 4 result)" "red"

# The main folder: git gives the common folder as a relative path there.
(cd "$repo/ios" && RATP_SIM_KIND=e2e ./scripts/sim-lock.sh job true)
expect "a job in the main folder writes the same ledger" "$(lines)" "5"
expect "a folder that is not a task's has no task" "$(field 5 task)" "None"
expect "the line has the commit of the main folder" "$(field 5 commit)" "$(git -C "$repo" rev-parse HEAD)"

# The checks of a merge run inside its job: one line each, and none for the merge itself.
FACTORY_CHECK_WHERE=merge RATP_SIM_MERGE=1 "$task/ios/scripts/sim-lock.sh" job sh -c \
    'RATP_SIM_KIND=e2e "$0" job true && RATP_SIM_KIND=release-run "$0" job sh -c "exit 4"; exit 0' "$task/ios/scripts/sim-lock.sh"
expect "each check inside a held job writes its line, and the held job none" "$(lines)" "7"
expect "the first check inside names its kind" "$(field 6 check)-$(field 6 where)" "e2e-merge"
expect "the second check inside has its own result" "$(field 7 check)-$(field 7 result)" "release-run-red"

RATP_SIM_MERGE=1 "$task/ios/scripts/sim-lock.sh" job true
expect "a merge with no check inside writes its own line" "$(field 8 check)" "merge"

RATP_SIM_KIND=simulator-wallpaper "$task/ios/scripts/sim-lock.sh" job true
RATP_SIM_KIND=simulator-delete-old "$task/ios/scripts/sim-lock.sh" job true
expect "a job that checks nothing writes no line" "$(lines)" "8"

# A job stopped by a signal says nothing about its check.
RATP_SIM_KIND=e2e "$task/ios/scripts/sim-lock.sh" job sh -c 'touch "$FAKE_SIM_STATE/started"; exec sleep 600' 2> /dev/null &
background=$!
wait_for test -e "$state/started"
kill -TERM "$background"
status=0
wait "$background" || status=$?
background=
expect "a stopped job ends as stopped" "$status" "143"
expect "a stopped job writes no line" "$(lines)" "8"

# A ledger that cannot be written: the job still ends with its own exit status, and says nothing of the ledger.
chmod a-w "$ledger"
status=0
RATP_SIM_KIND=e2e "$task/ios/scripts/sim-lock.sh" job sh -c 'exit 5' > "$state/out" 2>&1 || status=$?
expect "a read-only ledger keeps the exit status of a red job" "$status" "5"
status=0
RATP_SIM_KIND=e2e "$task/ios/scripts/sim-lock.sh" job true > "$state/out" 2>&1 || status=$?
expect "a read-only ledger keeps the exit status of a green job" "$status" "0"
expect "a read-only ledger prints nothing" "$(cat "$state/out")" ""
expect "a read-only ledger is left as it was" "$(lines)" "8"
status=0
TROME_CHECK_LEDGER="$state/no-folder/factory-checks.jsonl" RATP_SIM_KIND=e2e "$task/ios/scripts/sim-lock.sh" job sh -c 'exit 6' 2> /dev/null ||
    status=$?
expect "a ledger in a missing folder keeps the exit status of the job" "$status" "6"
expect "the lock is free after each job" "$([ -e "$RATP_SIM_LOCK" ] && echo held || echo free)" "free"

# The load of the Mac during a check: the highest load and the lowest idle of its samples.
chmod u+w "$ledger"
ledger="$state/load.jsonl"
export TROME_CHECK_LEDGER="$ledger" TROME_LOAD_SAMPLE_SECONDS=0.2
# The check runs until the fake iostat gave its first two lines (at most 20 s, if the sampler never starts).
until_sampled_twice='tries=0; until [ -e "$FAKE_SIM_STATE/sampled-twice" ] || [ "$tries" -ge 200 ]; do sleep 0.1; tries=$((tries + 1)); done'

rm -f "$state/iostat-calls" "$state/sampled-twice"
RATP_SIM_KIND=e2e "$task/ios/scripts/sim-lock.sh" job sh -c "$until_sampled_twice"
expect "a Simulator job writes the highest load of its samples" "$(field 1 load_max)" "40.25"
expect "a Simulator job writes the lowest idle CPU of its samples" "$(field 1 idle_min)" "5"

rm -f "$state/iostat-calls" "$state/sampled-twice"
output=$(FACTORY_CHECK_WHERE=merge "$task/ios/scripts/check-record.sh" server-check sh -c "$until_sampled_twice; echo the output of the check")
expect "a check with no Simulator keeps its output" "$output" "the output of the check"
expect "a check with no Simulator writes its line" "$(field 2 check)-$(field 2 result)-$(field 2 where)" "server-check-green-merge"
expect "its line has the commit and the task of its folder" "$(field 2 commit) $(field 2 task)" "$(git -C "$task" rev-parse HEAD) TASK-77"
expect "its line has the load of the Mac during the check" "$(field 2 load_max) $(field 2 idle_min)" "40.25 5"
expect "a check with no Simulator waited for no lane" "$(field 2 waited)" "0"

status=0
"$task/ios/scripts/check-record.sh" server-check sh -c 'exit 3' || status=$?
expect "a red check with no Simulator keeps its exit status" "$status" "3"
expect "a red check with no Simulator is red in the ledger" "$(field 3 result)" "red"

status=0
CI=true "$task/ios/scripts/check-record.sh" server-check sh -c 'exit 4' || status=$?
expect "on a CI runner, the check keeps its exit status" "$status" "4"
expect "on a CI runner, the check writes no line" "$(lines)" "3"

status=0
"$task/ios/scripts/check-record.sh" server-check > "$state/out" 2>&1 || status=$?
expect "a check with no command is refused" "$status" "2"

# No sampler outlives its check: the fake iostat of this test runs no more.
no_iostat_left() { ! pgrep -f "$state/bin/iostat" > /dev/null; }
wait_for no_iostat_left
expect "no sampler of the load is left running" "$(no_iostat_left && echo none || echo running)" "none"

if [ "$failures" -ne 0 ]; then
    echo "$failures check(s) failed"
    exit 1
fi
echo "check-ledger-test: all checks passed"
