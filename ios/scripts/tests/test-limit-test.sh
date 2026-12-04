#!/bin/sh
# A script test with no end fails make test-scripts with its name after the limit, and leaves no process behind
# (test-limit.py), so a hung test never holds make check for hours.
set -eu
tests=$(cd "$(dirname "$0")" && pwd)
ios=$(cd "$tests/../.." && pwd)
limit="$ios/scripts/test-limit.py"
state=$(mktemp -d)
failures=0
# A red run stops what the hung test left, by the pids that it wrote, so that no loop outlives this test.
trap 'kill -KILL $(cat "$state"/pids/*/* 2> /dev/null) 2> /dev/null || true; rm -rf "$state"' EXIT
export TEST_LIMIT_GRACE=1

expect() {
    if [ "$2" = "$3" ]; then
        echo "ok   $1"
    else
        echo "FAIL $1: expected '$3', got '$2'"
        failures=$((failures + 1))
    fi
}

wait_for() {   # wait_for <condition>: waits for it, at most 30 s
    tries=0
    until eval "$1"; do
        tries=$((tries + 1))
        [ "$tries" -lt 300 ] || return 1
        sleep 0.1
    done
}

# A test with no end, with each kind of process that a stop must reach: a child, a grandchild, a child in a session of
# its own, and a child that ignores SIGTERM. Each writes its pid in the folder <pids>; the test itself writes its pid last.
cat > "$state/hang-test.sh" << 'EOF'
#!/bin/sh
pids=$1
mkdir -p "$pids"
sh -c 'echo $$ > "$1/child"; sh -c "echo \$\$ > \"$1/grandchild\"; while :; do sleep 1; done" & while :; do sleep 1; done' - "$pids" &
perl -MPOSIX -e 'setsid(); exec @ARGV' sh -c 'echo $$ > "$1/session"; while :; do sleep 1; done' - "$pids" &
sh -c 'trap "" TERM; echo $$ > "$1/deaf"; while :; do sleep 1; done' - "$pids" &
until [ -s "$pids/child" ] && [ -s "$pids/grandchild" ] && [ -s "$pids/session" ] && [ -s "$pids/deaf" ]; do sleep 0.1; done
echo $$ > "$pids/test"
while :; do sleep 1; done
EOF
chmod +x "$state/hang-test.sh"

# left <pids>: the names of the processes of the folder that still live, or "none".
left() {
    alive=
    for file in "$1"/*; do
        [ -s "$file" ] || continue
        ! kill -0 "$(cat "$file")" 2> /dev/null || alive="$alive $(basename "$file")"
    done
    echo "${alive# }" | sed 's/^$/none/'
}

expect "a test that ends passes its output and its exit status" \
    "$("$limit" 5 sh -c 'echo out; exit 3' 2>&1 && echo "exit 0" || echo "exit $?")" "out
exit 3"

status=0
"$limit" 1 "$state/hang-test.sh" "$state/pids/a" > "$state/a.out" 2>&1 || status=$?
expect "a test with no end fails after the limit, with the exit status of timeout(1)" "$status" "124"
expect "and says why" "$(grep -c '^test-limit: no end after 1 s, so it stopped the test ([0-9]* processes)$' "$state/a.out")" "1"
expect "and no process of the test lives" "$(left "$state/pids/a")" "none"

# A Ctrl-C or a stop of make reaches the test, which is not in the process group of the terminal.
"$limit" 600 "$state/hang-test.sh" "$state/pids/b" > "$state/b.out" 2>&1 &
runner=$!
wait_for '[ -s "$state/pids/b/test" ]'
expect "every kind of process started" "$(ls "$state/pids/b" | tr '\n' ' ')" "child deaf grandchild session test "
kill -INT "$runner"
# A bound on the wait, so that a limit that misses the Ctrl-C fails this test instead of holding it: the runner has
# ended when ps shows it as a zombie (this shell has not reaped it yet) or not at all.
wait_for '! ps -o stat= -p "$runner" | grep -qv Z' || kill -KILL "$runner"
status=0
wait "$runner" || status=$?
expect "a Ctrl-C to the limit stops the test" "$status" "130"
expect "with each kind of process: a child, a grandchild, one in its own session, and one that ignores SIGTERM" \
    "$(left "$state/pids/b")" "none"

# make test-scripts, as make check runs it, on a copy of its rule, with a short limit.
mkdir -p "$state/ios/checks" "$state/ios/scripts/tests"
cp "$ios/checks/150-test-scripts.mk" "$state/ios/checks/"
cp "$limit" "$state/ios/scripts/"
cp -R "$ios/scripts/tests/gate-guard" "$state/ios/scripts/tests/"
printf '#!/bin/sh\nexec "%s" "%s"\n' "$state/hang-test.sh" "$state/pids/c" > "$state/ios/scripts/tests/hang-test.sh"
printf '#!/bin/sh\necho fine\n' > "$state/ios/scripts/tests/fine-test.sh"
chmod +x "$state/ios/scripts/tests/"*-test.sh
# The outer limit only keeps this test finite when the rule runs the test with no limit.
status=0
"$limit" 120 make --no-print-directory -C "$state/ios" -f checks/150-test-scripts.mk test-scripts LOGS=logs SCRIPT_TEST_LIMIT=1 \
    SCRIPT_TESTS="./scripts/tests/fine-test.sh ./scripts/tests/hang-test.sh" > "$state/c.out" 2>&1 || status=$?
expect "make test-scripts fails on a test with no end" "$status" "2"
expect "with its name" "$(grep -c '^test-scripts: FAILED: ./scripts/tests/hang-test.sh ' "$state/c.out")" "1"
expect "after the line of the limit" "$(grep -c '^test-limit: no end after 1 s' "$state/c.out")" "1"
expect "and leaves no process of the test" "$(left "$state/pids/c")" "none"
expect "make check runs each script test with a limit of 45 min" \
    "$(make --no-print-directory -C "$ios" -f checks/150-test-scripts.mk -p -n -q test-scripts 2> /dev/null | sed -n 's/^SCRIPT_TEST_LIMIT = //p')" "2700"

[ "$failures" -eq 0 ]
