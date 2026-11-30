#!/bin/sh
set -eu
tests=$(cd "$(dirname "$0")" && pwd)
scripts=$(cd "$tests/.." && pwd)
state=$(mktemp -d)
failures=0
trap 'rm -rf "$state"' EXIT

expect() {
    if [ "$2" = "$3" ]; then
        echo "ok   $1"
    else
        echo "FAIL $1: expected '$3', got '$2'"
        failures=$((failures + 1))
    fi
}

"$scripts/mac-load-log.sh" > "$state/usage" 2>&1 && status=0 || status=$?
expect "with no file, it prints its usage and fails" "$status $(head -c 7 "$state/usage")" "2 Usage: "

echo "a line of an older run" > "$state/load.log"
# The test drives the log one sample at a time, so no step depends on how fast the Mac is: its sleep between two samples
# is a fake that tells the test, on the log's pipe, that a sample is written, then waits until the test lets it go on.
# The pipe ends when the log ends. (A test that gave the log 20 s to see the end of its parent failed on a stalled Mac.)
mkdir "$state/bin"
mkfifo "$state/events" "$state/parent-ends" "$state/sleep-ends"
printf '#!/bin/sh\necho "sample $$" >&3\nread -r _ < "%s"\n' "$state/sleep-ends" > "$state/bin/sleep"
chmod +x "$state/bin/sleep"
# The parent, as the shell of make e2e: it starts the log next to its work, then ends without stopping it.
PATH="$state/bin:$PATH" sh -c '"$1" "$2" 3>"$3" & echo $! > "$4"; read -r _ < "$5"' parent \
    "$scripts/mac-load-log.sh" "$state/load.log" "$state/events" "$state/pid" "$state/parent-ends" &
parent=$!
exec 5< "$state/events"
read -r event <&5 || event=
echo > "$state/parent-ends"
wait "$parent"
if [ -n "$event" ]; then
    echo > "$state/sleep-ends"
    # The log now checks its parent again: it either ends (the end of its pipe), or writes one more sample.
    if read -r event <&5; then
        kill "$(cat "$state/pid")" "${event#sample }" 2>/dev/null || true
        result=running
    else
        result=stopped
    fi
else
    result="no sample"
fi
exec 5<&-
expect "it stops by itself once the process that started it ends" "$result" "stopped"
expect "it starts a new file, with no line of an older run" "$(grep -c 'older run' "$state/load.log")" "0"
expect "it writes samples while the process that started it runs" "$([ "$(wc -l < "$state/load.log")" -ge 1 ] && echo yes || echo no)" "yes"
expect "each sample has the time, the 1-minute load and the 5 busiest processes with their CPU" \
    "$(grep -cvE '^[0-9]{2}:[0-9]{2}:[0-9]{2} load [0-9.]+ \| ([^,]+ [0-9.]+%, ){4}[^,]+ [0-9.]+%$' "$state/load.log")" "0"

[ "$failures" -eq 0 ]
