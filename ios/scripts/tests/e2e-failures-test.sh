#!/bin/sh
set -eu
tests=$(cd "$(dirname "$0")" && pwd)
scripts=$(cd "$tests/.." && pwd)
state=$(mktemp -d)
failures=0
trap 'rm -rf "$state"' EXIT

mkdir "$state/bin" "$state/e2e.xcresult"
cat > "$state/bin/xcrun" << 'EOF'
#!/bin/sh
case "$1 $2 $3" in
    "xcresulttool get test-results")
        [ "$5" = --path ] || exit 1
        case $6 in *-again.xcresult) again=again- ;; *) again= ;; esac
        if [ "$4" = activities ]; then
            [ "$7" = --test-id ] && cat "$FAKE_STATE/activities/$(echo "$8" | tr / _)"
        else
            cat "$FAKE_STATE/$again$4.json"
        fi
        ;;
    "simctl list devices")
        echo "    RATP-Shared (11111111-2222-3333-4444-555555555555) (Booted) "
        ;;
    "simctl spawn 11111111-2222-3333-4444-555555555555")
        echo "$*" > "$FAKE_STATE/log-show-args"
        cat "$FAKE_STATE/dasd.log"
        ;;
    *) exit 1 ;;
esac
EOF
cat > "$state/bin/pmset" << 'EOF'
#!/bin/sh
[ "$*" = "-g log" ] || exit 1
[ -z "${FAKE_PMSET_FAILS:-}" ] || exit 1
cat "$FAKE_STATE/power.log"
EOF
chmod +x "$state/bin/xcrun" "$state/bin/pmset"
export FAKE_STATE="$state" PATH="$state/bin:$PATH"
unset TROME_E2E_FLAKY TROME_CHECK_RESULT RATP_SIM_SLOT RATP_SIM_SIZE || true
mkdir "$state/activities"

cat > "$state/tests.json" << 'EOF'
{"testNodes": [{"nodeType": "Test Plan", "children": [{"nodeType": "Test Case", "nodeIdentifier": "SnoozeTests/testSnooze()", "children": [
  {"nodeType": "Failure Message", "name": "The next lines did not show.", "sourceLocation": {"filePath": "/x/UITests/SnoozeTests.swift", "lineNumber": 42}}
]}]}]}
EOF

expect() {
    if [ "$2" = "$3" ]; then
        echo "ok   $1"
    else
        echo "FAIL $1: expected '$3', got '$2'"
        failures=$((failures + 1))
    fi
}

epoch() {
    date -j -f "%Y-%m-%d %H:%M:%S %z" "$1" +%s
}

tests_ran() {
    if [ -n "${2:-}" ]; then
        printf '{"startTime": %s.807, "finishTime": %s.703}\n' "$(epoch "$1")" "$(epoch "$2")" > "$state/summary.json"
    else
        printf '{"startTime": %s.807}\n' "$(epoch "$1")" > "$state/summary.json"
    fi
}

explain() {
    "$scripts/e2e-failures.py" "$state/e2e.xcresult" > "$state/out" 2>&1 && echo "exit 0" || echo "exit $?"
}

sleep_line() {
    grep "^The Mac slept" "$state/out" || echo "none"
}

real_night='2026-09-30 22:26:17 +0200 Notification        	Display is turned off
2026-09-30 22:26:22 +0200 Sleep               	Entering Sleep state due to '"'Clamshell Sleep'"':TCPKeepAlive=active Using Batt (Charge:100%) 96 secs
2026-09-30 22:26:23 +0200 Wake Requests       	[*process=dasd request=SleepService deltaSecs=971 wakeAt=2026-09-30 22:42:35 info="com.apple.dasd:501:com.apple.mediaanalysisd.background.scheduler"]
2026-09-30 22:26:23 +0200 PM Client Acks      	Delays to Sleep notifications: [com.apple.bluetooth.sleep is slow(1579 ms)]
2026-09-30 22:27:58 +0200 Notification        	Display is turned on
2026-09-30 22:27:58 +0200 Wake                	Wake from Deep Idle [CDNVA] : due to smc.sysState.Wake(0x70070000) lid MTP.DOCK.CHANNELS.AP0.IRQ RTP.multi-touch/HID Activity Using BATT (Charge:100%)
2026-09-30 22:27:58 +0200 WakeDetails         	DriverReason:smc.sysState.Wake(0x70070000) - DriverDetails:
2026-09-30 22:27:58 +0200 WakeTime            	WakeTime: 0.124 sec                                                        	          '

echo "$real_night" > "$state/power.log"
tests_ran "2026-09-30 22:24:40 +0200" "2026-09-30 22:28:30 +0200"
expect "the explanation of a failed run with a sleep succeeds" "$(explain)" "exit 0"
expect "it still prints the failing tests" "$(head -1 "$state/out")" "SnoozeTests.swift:42: SnoozeTests/testSnooze(): The next lines did not show."
expect "it says when the Mac slept during the tests, from the sleep to the wake, as in a real night when the lid closed" "$(sleep_line)" "The Mac slept during the E2E tests, from 2026-09-30 22:26:22 to 2026-09-30 22:27:58 (96 s), says 'pmset -g log'."
expect "it says that the failures may come from the sleep" "$(grep -c "may come from the sleep, not from the code" "$state/out")" "1"
expect "it says to run the command again" "$(grep -c "^Run the same command again (make e2e or make docs-screenshots) before you look for a bug: make merge and make full-run already ran each failed test a second time." "$state/out")" "1"
expect "the sleep comes after the failing tests" "$(sed -n 2p "$state/out" | cut -c1-14)" "The Mac slept "

TZ=America/New_York
export TZ
explain > /dev/null
unset TZ
expect "it reads the time zone of each line of the power log, not the one of the shell" "$(sleep_line)" "The Mac slept during the E2E tests, from 2026-09-30 22:26:22 to 2026-09-30 22:27:58 (96 s), says 'pmset -g log'."

tests_ran "2026-09-30 22:26:30 +0200" "2026-09-30 22:30:00 +0200"
explain > /dev/null
expect "a sleep that started before the tests is not named" "$(sleep_line)" "none"

tests_ran "2026-09-30 22:20:00 +0200" "2026-09-30 22:26:21 +0200"
explain > /dev/null
expect "a sleep that started after the tests is not named" "$(sleep_line)" "none"
expect "a run with no sleep prints only the failing tests" "$(wc -l < "$state/out" | tr -d ' ')" "1"

tests_ran "2026-09-30 22:26:22 +0200" "2026-09-30 22:26:22 +0200"
explain > /dev/null
expect "a sleep in the same second as the start of the tests is named" "$(sleep_line | cut -c1-14)" "The Mac slept "

cat > "$state/power.log" << 'EOF'
2026-10-01 06:44:31 +0200 Sleep               	Entering Sleep state due to 'Clamshell Sleep':TCPKeepAlive=active Using Batt (Charge:100%) 1018 secs
2026-10-01 06:44:34 +0200 Wake Requests       	[*process=dasd request=SleepService deltaSecs=1014 wakeAt=2026-10-01 07:01:28]
2026-10-01 07:01:29 +0200 DarkWake            	DarkWake from Deep Idle [CDNP] : due to NUB.SPMI0.SW3 nub-spmi0.0x02 rtc/SleepService Using BATT (Charge:100%) 2 secs
2026-10-01 07:01:31 +0200 Sleep               	Entering Sleep state due to 'Sleep Service Back to Sleep':TCPKeepAlive=active Using Batt (Charge:100%) 1001 secs
2026-10-01 07:18:49 +0200 Wake                	Wake from Deep Idle [CDNVA] : due to smc.sysState.Wake(0x70070000) lid Using BATT (Charge:100%)
2026-10-01 07:20:00 +0200 Sleep               	Entering Sleep state due to 'Clamshell Sleep':TCPKeepAlive=active Using Batt (Charge:100%) 30 secs
2026-10-01 07:20:30 +0200 Wake                	DarkWake to FullWake from Deep Idle [CDNVA] : due to UserActivity Assertion
EOF
tests_ran "2026-10-01 06:44:00 +0200" "2026-10-01 07:21:00 +0200"
explain > /dev/null
expect "a dark wake does not end the sleep, and two sleeps are both named" "$(sleep_line)" "The Mac slept during the E2E tests, from 2026-10-01 06:44:31 to 2026-10-01 07:18:49 (2058 s), then from 2026-10-01 07:20:00 to 2026-10-01 07:20:30 (30 s), says 'pmset -g log'."

cat > "$state/power.log" << 'EOF'
2026-10-01 08:00:10 +0200 Sleep               	Entering Sleep state due to 'Clamshell Sleep':TCPKeepAlive=active Using Batt (Charge:100%) 30 secs
EOF
tests_ran "2026-10-01 08:00:00 +0200"
explain > /dev/null
expect "a run with no end time looks up to now, and a sleep with no wake yet is named" "$(sleep_line)" "The Mac slept during the E2E tests, from 2026-10-01 08:00:10 (no wake in the log yet), says 'pmset -g log'."

FAKE_PMSET_FAILS=1
export FAKE_PMSET_FAILS
expect "the explanation succeeds when the power log cannot be read" "$(explain)" "exit 0"
unset FAKE_PMSET_FAILS
expect "it then prints only the failing tests" "$(cat "$state/out")" "SnoozeTests.swift:42: SnoozeTests/testSnooze(): The next lines did not show."

printf '{"result": "Failed", "totalTestCount": 7, "passedTests": 6, "failedTests": 1, "skippedTests": 0, "startTime": %s.807, "finishTime": %s.703}\n' \
    "$(epoch "2026-09-30 22:24:40 +0200")" "$(epoch "2026-09-30 22:28:30 +0200")" > "$state/summary.json"
echo "$real_night" > "$state/power.log"
explain > /dev/null
expect "it first counts the tests of a real run, with its time" "$(head -1 "$state/out")" "E2E tests: 6 passed, 1 failed, 0 skipped (of 7) in 230 s"
expect "then the failing tests, then the sleep" "$(sed -n 2p "$state/out" | cut -c1-17) $(sed -n 3p "$state/out" | cut -c1-14)" "SnoozeTests.swift The Mac slept "

printf '{"result": "Passed", "totalTestCount": 7, "passedTests": 7, "failedTests": 0, "skippedTests": 0, "startTime": %s.807, "finishTime": %s.703}\n' \
    "$(epoch "2026-09-30 22:24:40 +0200")" "$(epoch "2026-09-30 22:28:30 +0200")" > "$state/summary.json"
echo '{"testNodes": []}' > "$state/tests.json"
explain > /dev/null
expect "a passing run prints only its counts, with no sleep note" "$(cat "$state/out")" "E2E tests: 7 passed, 0 failed, 0 skipped (of 7) in 230 s"

# The retry of make merge and make full-run (make e2e E2E_RETRY=1, xcodebuild -retry-tests-on-failure -test-iterations 2).
# The nodes have the shape that xcresulttool gives for a real run with retries: a test case holds one "Repetition"
# per run, "First Run" then "Retry 1", and its own result is the one of its last run.
export TROME_E2E_FLAKY="$state/flaky" TROME_CHECK_RESULT="$state/check-result"
retried() {
    rm -f "$TROME_E2E_FLAKY" "$TROME_CHECK_RESULT"
    printf '{"result": "%s", "totalTestCount": 2, "passedTests": %s, "failedTests": %s, "skippedTests": 0}\n' "$1" "$2" "$3" > "$state/summary.json"
    cat > "$state/tests.json"
}
noted() {
    printf '%s|%s' "$(cat "$TROME_E2E_FLAKY" 2> /dev/null | tr '\n' ' ')" "$(cat "$TROME_CHECK_RESULT" 2> /dev/null)"
}

retried Passed 2 0 << 'EOF'
{"testNodes": [{"nodeType": "Test Plan", "result": "Passed", "children": [
  {"nodeType": "Test Case", "nodeIdentifier": "SnoozeTests/testSnooze()", "result": "Passed"},
  {"nodeType": "Test Case", "nodeIdentifier": "LiveActivityTests/testStart()", "result": "Passed"}
]}]}
EOF
expect "a pass with no retry exits 0" "$(explain)" "exit 0"
expect "it prints only its counts" "$(cat "$state/out")" "E2E tests: 2 passed, 0 failed, 0 skipped (of 2)"
expect "it writes no flaky test and no result for the ledger" "$(noted)" "|"

retried Passed 2 0 << 'EOF'
{"testNodes": [{"nodeType": "Test Plan", "result": "Passed", "children": [
  {"nodeType": "Test Case", "nodeIdentifier": "SnoozeTests/testSnooze()", "result": "Passed", "children": [
    {"nodeType": "Repetition", "name": "First Run", "result": "Failed", "children": [
      {"nodeType": "Failure Message", "name": "The next lines did not show.", "sourceLocation": {"filePath": "/x/UITests/SnoozeTests.swift", "lineNumber": 42}}
    ]},
    {"nodeType": "Repetition", "name": "Retry 1", "result": "Passed"}
  ]},
  {"nodeType": "Test Case", "nodeIdentifier": "LiveActivityTests/testStart()", "result": "Passed"}
]}]}
EOF
expect "a pass on the retry exits 3, so that make e2e keeps the evidence of the run" "$(explain)" "exit 3"
expect "it names the test as flaky, with its first failure, and prints no failure" "$(sed 1d "$state/out")" \
    "E2E flaky: SnoozeTests/testSnooze() failed, then passed on its retry. Its first failure: The next lines did not show."
expect "it writes the name for make merge and make full-run, and 'flaky' for the ledger line" "$(noted)" "SnoozeTests/testSnooze() |flaky"

retried Failed 1 1 << 'EOF'
{"testNodes": [{"nodeType": "Test Plan", "result": "Failed", "children": [
  {"nodeType": "Test Case", "nodeIdentifier": "SnoozeTests/testSnooze()", "result": "Failed", "children": [
    {"nodeType": "Repetition", "name": "First Run", "result": "Failed", "children": [
      {"nodeType": "Failure Message", "name": "The next lines did not show.", "sourceLocation": {"filePath": "/x/UITests/SnoozeTests.swift", "lineNumber": 42}}
    ]},
    {"nodeType": "Repetition", "name": "Retry 1", "result": "Failed", "children": [
      {"nodeType": "Failure Message", "name": "The Live Activity did not show.", "sourceLocation": {"filePath": "/x/UITests/SnoozeTests.swift", "lineNumber": 50}}
    ]}
  ]},
  {"nodeType": "Test Case", "nodeIdentifier": "LiveActivityTests/testStart()", "result": "Passed"}
]}]}
EOF
FAKE_PMSET_FAILS=1 explain > /dev/null
expect "a test that fails twice is a failure: both runs are printed, and it is not flaky" "$(sed 1d "$state/out")" \
    "SnoozeTests.swift:42: SnoozeTests/testSnooze(): The next lines did not show.
SnoozeTests.swift:50: SnoozeTests/testSnooze(): The Live Activity did not show."
expect "it writes no flaky test" "$(noted)" "|"
unset TROME_E2E_FLAKY TROME_CHECK_RESULT

# A test that failed during an update of the wallpapers of iOS. The lines of the scheduler of iOS are those of
# 2026-11-29: after a cold boot, it held the prewarm back past the wait before the tests (submitted at 16:01:19), then
# ran it during the test of the launch of a tap (16:12:45 to 16:12:59).
cat > "$state/bin/fake-wait" << 'EOF'
#!/bin/sh
echo "wait $*" >> "$FAKE_STATE/calls"
EOF
cat > "$state/bin/fake-xcodebuild" << 'EOF'
#!/bin/sh
echo "test $*" >> "$FAKE_STATE/calls"
EOF
chmod +x "$state/bin/fake-wait" "$state/bin/fake-xcodebuild"
cat > "$state/dasd.log" << 'EOF'
Timestamp               Ty Process[PID:TID]
2026-11-29 16:01:19.568 Df dasd[55846:30a7a9] [com.apple.duetactivityscheduler:lifecycle] SUBMITTED com.apple.springboard.posterboardupdate.prewarm:845F2D at priority 30 (Sun Nov 29 16:01:19 2026 - Sun Nov 29 16:06:19 2026)
2026-11-29 16:12:52.586 Df dasd[55846:4c7dd1] [com.apple.duetactivityscheduler:lifecycle] STARTED <_DASActivity: "com.apple.springboard.posterboardupdate.prewarm:845F2D", Utility, 60s, [11/29/26, 4:01:19 PM - 11/29/26, 4:06:19 PM], Started at 11/29/26, 4:12:52 PM, Group: com.apple.dasd.defaultIntensive
2026-11-29 16:12:53.684 Df dasd[55846:4c8265] [com.apple.duetactivityscheduler:lifecycle] COMPLETED <_DASActivity: "com.apple.springboard.posterboardupdate.prewarm:845F2D", Utility, 60s, [11/29/26, 4:01:19 PM - 11/29/26, 4:06:19 PM], Started at 11/29/26, 4:12:52 PM, Group: com.apple.dasd.defaultIntensive
EOF
local_epoch() {
    date -j -f "%Y-%m-%d %H:%M:%S" "$1" +%s
}
# A test that ran from $2 to $3 (local times), with one step in its middle.
test_ran() {
    printf '{"testRuns": [{"activities": [{"title": "Start Test", "startTime": %s.187, "childActivities": [{"startTime": %s.5}]}, {"startTime": %s.9}]}]}\n' \
        "$(local_epoch "$2")" "$(($(local_epoch "$2") + 3))" "$(local_epoch "$3")" > "$state/activities/$(echo "$1" | tr / _)"
}
failed_case() {
    printf '{"nodeType": "Test Case", "nodeIdentifier": "%s()", "nodeIdentifierURL": "test://com.apple.xcode/TROME/TROMEUITests/%s", "result": "Failed", "children": [{"nodeType": "Failure Message", "name": "%s", "sourceLocation": {"filePath": "/x/UITests/%s.swift", "lineNumber": 42}}]}' \
        "$1" "$1" "$2" "${1%%/*}"
}
run_failed() {
    rm -f "$state/calls" "$state/log-show-args" "$TROME_E2E_FLAKY" "$TROME_CHECK_RESULT" "$state/again-summary.json"
    printf '{"result": "Failed", "totalTestCount": %s, "passedTests": 0, "failedTests": %s, "skippedTests": 0}\n' "$#" "$#" > "$state/summary.json"
    cases=
    for test in "$@"; do
        cases="$cases${cases:+, }$(failed_case "$test" "The screen did not show.")"
    done
    printf '{"testNodes": [{"nodeType": "Test Plan", "result": "Failed", "children": [%s]}]}\n' "$cases" > "$state/tests.json"
}
again_result() {
    printf '{"result": "%s"}\n' "$1" > "$state/again-summary.json"
    if [ "$1" = Passed ]; then
        echo '{"testNodes": []}' > "$state/again-tests.json"
    else
        printf '{"testNodes": [{"nodeType": "Test Plan", "children": [%s]}]}\n' "$(failed_case "$2" "The screen did not show again.")" > "$state/again-tests.json"
    fi
}
explain_again() {
    FAKE_PMSET_FAILS=1 "$scripts/e2e-failures.py" "$state/e2e.xcresult" --wait fake-wait wait-for-wallpaper-update \
        --rerun fake-xcodebuild -scheme UITests -only-testing:TROMEUITests/WakeLogClearTests -resultBundlePath "$state/e2e.xcresult" test-without-building \
        > "$state/out" 2>&1 && echo "exit 0" || echo "exit $?"
}
export TROME_E2E_FLAKY="$state/flaky" TROME_CHECK_RESULT="$state/check-result"
tap=WakeLogClearTests/testTheLaunchOfATap
trash=WakeLogClearTests/testTheTrash
prewarm="the wallpaper prewarm of iOS from 16:12:52 to 16:12:53"

run_failed "$tap"
test_ran "$tap()" "2026-11-29 16:12:45" "2026-11-29 16:12:58"
again_result Passed
expect "a run whose only failed test ran during a wallpaper update, then passed after its end, exits 4: the run passes, and its evidence is kept" "$(explain_again)" "exit 4"
expect "the first line of the failure report of the test says which update ran during it, and that it runs once more" "$(sed -n 2p "$state/out")" \
    "E2E next to an iOS update: $tap() ran during $prewarm; it runs once more after its end"
expect "its failure still follows" "$(sed -n 3p "$state/out")" "WakeLogClearTests.swift:42: $tap(): The screen did not show."
expect "it reads the log of the scheduler of iOS from 15 minutes before the test, for an update that started before it" "$(grep -c -- "--start 2026-11-29 15:57:45 " "$state/log-show-args")" "1"
expect "it waits for the updates of the wallpapers, then runs only that test again, into its own result bundle" "$(cat "$state/calls")" \
    "wait wait-for-wallpaper-update
test -scheme UITests test-without-building -only-testing:TROMEUITests/$tap -resultBundlePath $state/e2e-again.xcresult"
expect "it names the test as flaky, with the update" "$(tail -1 "$state/out")" \
    "E2E flaky: $tap() failed during $prewarm, then passed when run again after its end"
expect "it writes the name for make merge and make full-run, and 'flaky' for the ledger line" "$(noted)" "$tap() |flaky"

run_failed "$tap"
again_result Failed "$tap"
expect "when the test fails again after the end of the update, the run stays red (the status of the test command)" "$(explain_again)" "exit 0"
expect "it says so, with the new failure" "$(tail -2 "$state/out")" \
    "E2E next to an iOS update: run again after its end, $tap() failed again:
WakeLogClearTests.swift:42: $tap(): The screen did not show again."
expect "it writes no flaky test" "$(noted)" "|"

run_failed "$tap"
FAKE_PMSET_FAILS=1 explain > /dev/null
expect "with no test command (the run of the Release app), the update is named, with no new run" "$(sed -n 2p "$state/out")" "E2E next to an iOS update: $tap() ran during $prewarm"
expect "and nothing runs again" "$(cat "$state/calls" 2> /dev/null || echo none)" "none"

run_failed "$trash"
test_ran "$trash()" "2026-11-29 16:12:59" "2026-11-29 16:13:13"
expect "a test that started 6 s after the end of the update is not next to it: the run stays red" "$(explain_again)" "exit 0"
expect "it prints only its failure, and runs nothing again" "$(sed 1d "$state/out") $(cat "$state/calls" 2> /dev/null || echo none)" \
    "WakeLogClearTests.swift:42: $trash(): The screen did not show. none"

run_failed "$tap" "$trash"
again_result Passed
expect "a run where another test failed too stays red" "$(explain_again)" "exit 0"
expect "it names the test next to the update, with no new run" "$(grep -c "^E2E next to an iOS update: $tap() ran during $prewarm\$" "$state/out") $(cat "$state/calls" 2> /dev/null || echo none)" "1 none"

grep -v COMPLETED "$state/dasd.log" > "$state/dasd-running.log" && mv "$state/dasd-running.log" "$state/dasd.log"
run_failed "$tap"
again_result Passed
explain_again > /dev/null
expect "an update that still runs is named up to now" "$(sed -n 2p "$state/out")" \
    "E2E next to an iOS update: $tap() ran during the wallpaper prewarm of iOS from 16:12:52 to now; it runs once more after its end"
unset TROME_E2E_FLAKY TROME_CHECK_RESULT

rm -r "$state/e2e.xcresult"
expect "the explanation prints nothing when the run left no results" "$(explain) $(wc -c < "$state/out" | tr -d ' ')" "exit 0 0"

[ "$failures" -eq 0 ]
