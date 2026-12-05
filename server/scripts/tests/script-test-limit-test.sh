#!/bin/sh
# A server script test with no end fails make server-check with its name after the limit, and leaves no process behind,
# so a hung test never holds make check for hours.
# The runner itself, with each kind of process that a stop must reach, is checked by ios/scripts/tests/test-limit-test.sh.
set -eu
server=$(cd "$(dirname "$0")/../.." && pwd)
limit="$server/../ios/scripts/test-limit.py"
state=$(mktemp -d)
failures=0
# A red run stops what the hung test left, by the pids that it wrote, so that no loop outlives this test.
trap 'kill -KILL $(cat "$state"/pids/* 2> /dev/null) 2> /dev/null || true; rm -rf "$state"' EXIT
export TEST_LIMIT_GRACE=1

expect() {
    if [ "$2" = "$3" ]; then
        echo "ok   $1"
    else
        echo "FAIL $1: expected '$3', got '$2'"
        failures=$((failures + 1))
    fi
}

# A test with no end, with a child and a grandchild; each writes its pid in the folder of pids, the test itself last.
mkdir -p "$state/pids" "$state/tests"
cat > "$state/tests/hang-test.sh" << EOF
#!/bin/sh
pids="$state/pids"
EOF
cat >> "$state/tests/hang-test.sh" << 'EOF'
sh -c 'echo $$ > "$1/child"; sh -c "echo \$\$ > \"$1/grandchild\"; while :; do sleep 1; done" & while :; do sleep 1; done' - "$pids" &
until [ -s "$pids/child" ] && [ -s "$pids/grandchild" ]; do sleep 0.1; done
echo $$ > "$pids/test"
while :; do sleep 1; done
EOF
printf '#!/bin/sh\necho fine\n' > "$state/tests/fine-test.sh"
chmod +x "$state/tests/"*-test.sh

# The outer limit only keeps this test finite when the rule runs the test with no limit.
status=0
"$limit" 60 make --no-print-directory -C "$server" server-test-scripts LOGS="$state/logs" SCRIPT_TEST_LIMIT=1 \
    SERVER_SCRIPT_TESTS="$state/tests/fine-test.sh $state/tests/hang-test.sh" > "$state/out" 2>&1 || status=$?
expect "make server-check fails on a test with no end" "$status" "2"
expect "with its name" "$(grep -c "^server-test-scripts: FAILED: $state/tests/hang-test.sh " "$state/out")" "1"
expect "after the line of the limit" "$(grep -c '^test-limit: no end after 1 s' "$state/out")" "1"
alive=
for name in test child grandchild; do
    [ -s "$state/pids/$name" ] || alive="$alive $name(never started)"
    ! kill -0 "$(cat "$state/pids/$name" 2> /dev/null || echo 0)" 2> /dev/null || alive="$alive $name"
done
expect "and leaves no process of the test" "${alive:- none}" " none"
expect "make server-check runs each script test with a limit of 10 min" \
    "$(make --no-print-directory -C "$server" -p -n -q server-test-scripts 2> /dev/null | sed -n 's/^SCRIPT_TEST_LIMIT = //p')" "600"

[ "$failures" -eq 0 ]
