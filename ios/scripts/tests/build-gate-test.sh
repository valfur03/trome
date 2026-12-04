#!/bin/sh
set -eu
tests=$(cd "$(dirname "$0")" && pwd)
script="$tests/../build-gate.py"
state=$(mktemp -d)
export RATP_BUILD_GATE="$state/gate" TROME_LOGS="$state/logs"
unset RATP_BUILD_GATE_HELD
failures=0
trap 'kill $(jobs -p) 2> /dev/null || true; rm -rf "$state"' EXIT

# A step with no end fails the test with its name, and the watchdog stops the test and its processes, so a hang never
# holds make check (a scan of two scripts that run each other once ran for 2 h). It counts from the last step or check:
# each wait of the test stops at 10 s, so a step that goes on for 120 s with no check is stuck, even on a busy Mac.
step_limit=${BUILD_GATE_TEST_STEP_LIMIT:-120}
steps=0
step() {   # step <name>: names the commands that follow, up to the next step; each check calls it again, with the same name
    step_name=$1
    steps=$((steps + 1))
    echo "$steps $1" > "$state/step"
}
step "the start"
sh -c '
    trap "kill \$! 2> /dev/null; exit 0" TERM   # the end of the test stops it, with no message of the shell
    main=$1 file=$2 limit=$3 last= seconds=0
    while kill -0 "$main" 2> /dev/null; do
        now=$(cat "$file" 2> /dev/null || true)
        if [ "$now" != "$last" ]; then last=$now seconds=0; else seconds=$((seconds + 1)); fi
        if [ "$seconds" -ge "$limit" ]; then
            echo "FAIL ${now#* }: no end after $limit s with no check, so the test stops"
            kill -STOP "$main"
            pids=$main level=$main
            while [ -n "$level" ]; do
                level=$(pgrep -P "$(echo $level | tr " " ,)" | grep -vx "$$" || true)
                pids="$pids $level"
            done
            kill -TERM $pids 2> /dev/null
            kill -CONT "$main"
            exit 1
        fi
        sleep 1 < /dev/null > /dev/null 2>&1 &
        wait $!
    done' watchdog "$$" "$state/step" "$step_limit" &

expect() {
    if [ "$2" = "$3" ]; then
        echo "ok   $1"
    else
        echo "FAIL $1: expected '$3', got '$2'"
        failures=$((failures + 1))
    fi
    step "$step_name"
}

wait_for() {
    tries=0
    until eval "$1"; do
        tries=$((tries + 1))
        [ "$tries" -lt 100 ] || return 1
        sleep 0.1
    done
}

# Runs a job (build or tests) whose command marks <name>.started, then waits for <name>.go, then marks <name>.done.
# The bare wait would also wait for the watchdog, which lives as long as the test: wait for $turns instead.
turns=
job() {
    "$script" "$1" sh -c 'touch "$0.started"; until [ -e "$0.go" ]; do sleep 0.05; done; touch "$0.done"' "$state/$2" \
        2> "$state/$2.err" &
    turns="$turns $!"
}

started() { [ -e "$state/$1.started" ] && echo started || echo waiting; }

step "a build passes the exit status of its command"
expect "a build passes the exit status of its command" \
    "$("$script" build sh -c 'exit 3' && echo 0 || echo $?)" "3"

step "two builds and a test run take turns"
job build a
job build b
wait_for '[ -e "$state/a.started" ] && [ -e "$state/b.started" ]' || true
expect "two builds run at once" "$(started a) $(started b)" "started started"

job tests t
wait_for 'grep -q "Waiting for the builds" "$state/t.err"' || true
expect "a test run waits for the builds that run" "$(started t)" "waiting"
expect "the test run names the builds that it waits for" \
    "$(grep -c "(process [0-9]*).*(process [0-9]*)" "$state/t.err")" "1"

job build c
wait_for 'grep -q "needs a quiet Mac" "$state/c.err"' || true
expect "a new build waits for a test run that waits, so a stream of builds never keeps it waiting" "$(started c)" "waiting"

touch "$state/a.go"
wait_for '[ -e "$state/a.done" ]' || true
sleep 0.3
expect "the test run still waits while one build runs" "$(started t)" "waiting"
touch "$state/b.go"
wait_for '[ -e "$state/t.started" ]' || true
expect "the test run starts when the last build ends" "$(started t)" "started"
sleep 0.3
expect "the new build still waits while the test run runs" "$(started c)" "waiting"
expect "it names the folder of the test run" "$(grep -c "test run ($(pwd))" "$state/c.err")" "1"

expect "a build inside a test run runs at once" \
    "$(RATP_BUILD_GATE_HELD=tests "$script" build echo built)" "built"

touch "$state/t.go"
wait_for '[ -e "$state/c.started" ]' || true
expect "the new build starts when the test run ends" "$(started c)" "started"
touch "$state/c.go"
step "the builds and the test run end"
wait $turns

step "a killed build"
"$script" build sh -c 'echo $$ > "$0"; exec sleep 30' "$state/killed.pid" 2> /dev/null &
killed=$!
wait_for '[ -e "$state/gate.builds/$killed" ] && [ -s "$state/killed.pid" ]' || true
kill -9 "$killed"
kill "$(cat "$state/killed.pid")"
wait "$killed" 2> /dev/null || true
expect "a test run does not wait for a killed build" "$("$script" tests echo ran 2> "$state/killed.err")" "ran"
expect "the killed build left no wait" "$(cat "$state/killed.err")" ""

step "a stopped test run"
"$script" tests sleep 30 &
stopped=$!
wait_for '[ -s "$state/gate.turn" ]' || true
kill -TERM "$stopped"
status=0
wait "$stopped" || status=$?
expect "a stopped test run stops its command and passes its status" "$status" "143"
expect "a build does not wait for a stopped test run" "$("$script" build echo built 2> "$state/stopped.err")" "built"
expect "the stopped test run left no wait" "$(cat "$state/stopped.err")" ""

step "a hung build"
"$script" build sh -c 'touch "$0"; exec sleep 30' "$state/hung-build.started" 2> /dev/null &
hung=$!
wait_for '[ -e "$state/hung-build.started" ]' || true
expect "a test run waits for a hung build only up to its limit, then runs" \
    "$(RATP_BUILD_GATE_TESTS_WAIT=1 "$script" tests echo ran 2> "$state/hung-build.err")" "ran"
expect "it says that it runs next to the build" "$(grep -c "the tests run next to them" "$state/hung-build.err")" "1"
kill "$hung" 2> /dev/null || true
wait "$hung" 2> /dev/null || true

step "a hung test run"
"$script" tests sh -c 'touch "$0"; exec sleep 30' "$state/hung-tests.started" 2> /dev/null &
hung=$!
wait_for '[ -e "$state/hung-tests.started" ]' || true
expect "a build waits for a hung test run only up to its limit, then runs" \
    "$(RATP_BUILD_GATE_BUILD_WAIT=1 "$script" build echo built 2> "$state/hung-tests.err")" "built"
expect "it says that it runs next to the test run" "$(grep -c "this build runs next to it" "$state/hung-tests.err")" "1"
kill "$hung" 2> /dev/null || true
wait "$hung" 2> /dev/null || true

step "the builds and test runs of ios/Makefile"
# ios/Makefile with the checks of make check, which it includes from ios/checks/.
makefile="$state/ios-makefile"
cat "$tests/../../Makefile" "$tests"/../../checks/*.mk > "$makefile"
expect "every Simulator test run of ios/Makefile goes through the gate" \
    "$(grep -F '$(SIM_LOCK) job' "$makefile" | grep -F ' reset ' | grep -cvF '$(SIM_LOCK) job $(TEST_RUN_GATE) ')" "0"
expect "every build of ios/Makefile goes through the gate" \
    "$(grep -E '^XCODEBUILD :=|swift test|build-for-testing|\$\(QUIET\) \$\(LOGS\)/build\.log|EXPORT_STRINGS\)$' "$makefile" \
        | grep -cvE '^XCODEBUILD := \$\(BUILD_GATE\) |^	@\$\(BUILD_GATE\) |^[A-Z0-9_]+_BUILD = \$\(BUILD_GATE\) ')" "0"

step "the scripts of ios/Makefile that compile Swift"
# A script that runs 'swift <file>' or 'swiftc' compiles, itself or through a script of its folder that it runs, so it
# loads the Mac as a build does. Call it with seen empty: it reads each script once, since two scripts can run each other.
compiles_swift() {
    case $seen in *"|$1|"*) return 1 ;; esac
    seen="$seen|$1|"
    grep -qE '(^|[[:space:]|(;&])(xcrun )?swiftc? ' "$1" && return 0
    for called in $(grep -oE '"\$scripts/[A-Za-z0-9_.-]+"' "$1" | tr -d '"' | sed 's|^\$scripts/||' | sort -u); do
        [ -f "${1%/*}/$called" ] && compiles_swift "${1%/*}/$called" && return 0
    done
    return 1
}
ungated=""
# Each command of a recipe, with its continuation lines joined, that runs such a script outside both gates.
for name in $(awk '/\\$/ { sub(/\\$/, ""); line = line $0; next } { print line $0; line = "" }' "$makefile" \
    | grep -E '^	' | grep -vF '$(BUILD_GATE)' | grep -vF '$(TEST_RUN_GATE)' \
    | grep -oE '\./scripts/[A-Za-z0-9_.-]+' | sed 's|^\./scripts/||' | sort -u); do
    seen=
    [ -f "$tests/../$name" ] && compiles_swift "$tests/../$name" && ungated="$ungated $name"
done
expect "every script of ios/Makefile that compiles Swift goes through a gate" "$ungated" ""
mkdir "$state/loop"
printf '"$scripts/b.sh"\n' > "$state/loop/a.sh"
printf '"$scripts/a.sh"\n"$scripts/c.sh"\n' > "$state/loop/b.sh"
printf '"$scripts/a.sh"\n' > "$state/loop/c.sh"
expect "two scripts that run each other are each read once" "$(seen=; compiles_swift "$state/loop/a.sh" && echo compiles || echo none)" "none"
echo 'swiftc -o d d.swift' >> "$state/loop/c.sh"
expect "and a compile behind them is found" "$(seen=; compiles_swift "$state/loop/a.sh" && echo compiles || echo none)" "compiles"

step "the guard of make test-scripts"
# The guard of make test-scripts: a swift or swiftc of a script test runs only inside the gate.
guard="$tests/gate-guard"
mkdir -p "$state/real"
printf '#!/bin/sh\necho "real $(basename "$0") $*"\n' > "$state/real/swift"
chmod +x "$state/real/swift"
for tool in swiftc xcrun xcodebuild; do ln -s swift "$state/real/$tool"; done
guarded() {   # guarded <command...>: runs it with the guard first on PATH and the real tools after it
    PATH="$guard:$state/real:$PATH" RATP_SWIFT_GUARD_LOG="$state/guard.log" "$@"
}
expect "outside the gate, swift fails" "$(guarded swift a.swift 2> /dev/null && echo passes || echo $?)" "97"
expect "outside the gate, swiftc fails" "$(guarded swiftc -o b b.swift 2> /dev/null && echo passes || echo $?)" "97"
expect "it writes each call to the log that make test-scripts reads" "$(cat "$state/guard.log")" "swift a.swift
swiftc -o b b.swift"
expect "it says to run the test through the gate" \
    "$(guarded swift a.swift 2>&1 | grep -c 'outside the build gate: run the test through ios/scripts/build-gate.py build')" "1"
: > "$state/guard.log"
expect "inside the gate, swift runs the real tool" "$(guarded "$script" build swift a.swift)" "real swift a.swift"
expect "inside the gate, swiftc runs the real tool" "$(guarded "$script" build swiftc -o b b.swift)" "real swiftc -o b b.swift"
expect "inside the gate, it writes nothing to the log" "$(cat "$state/guard.log")" ""
expect "outside the gate, xcrun swiftc and xcodebuild fail" \
    "$(for call in 'xcrun swiftc b.swift' 'xcrun --sdk macosx swift a.swift' 'xcrun xcodebuild build' 'xcodebuild build'; do
        guarded $call 2> /dev/null && echo passes || echo $?; done | tr '\n' ' ')" "97 97 97 97 "
expect "an xcrun of another tool or a lookup runs the real xcrun" \
    "$(guarded xcrun clang -o c c.m; guarded xcrun --sdk macosx --find swiftc)" "real xcrun clang -o c c.m
real xcrun --sdk macosx --find swiftc"
expect "inside the gate, xcrun swiftc runs the real xcrun" "$(guarded "$script" build xcrun swiftc b.swift)" "real xcrun swiftc b.swift"
expect "no script calls swift, swiftc or xcodebuild by an absolute path, which skips the guard" \
    "$(grep -rlE '/usr/bin/(swift|swiftc|xcodebuild)([^a-z-]|$)' "$tests/.." | grep -v -e '/tests/build-gate-test.sh$' -e '/tests/gate-guard/' || true)" ""
recipe=$(awk '/^test-scripts:/ { on = 1; next } on && /^[^\t]/ { exit } on' "$makefile")
expect "make test-scripts runs each test with the guard first on PATH" \
    "$(echo "$recipe" | grep -cF 'PATH="$(CURDIR)/scripts/tests/gate-guard:$$PATH" RATP_SWIFT_GUARD_LOG=$$guard_log ./scripts/test-limit.py $(SCRIPT_TEST_LIMIT) $$test ')" "1"
expect "and fails when the guard wrote a call" "$(echo "$recipe" | grep -cF '[ ! -s $$guard_log ] || {')" "1"

[ "$failures" -eq 0 ]
