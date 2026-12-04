#!/bin/sh
set -eu
tests=$(cd "$(dirname "$0")" && pwd)
scripts=$(cd "$tests/.." && pwd)
state=$(mktemp -d)
default=11111111-1111-1111-1111-111111111111
old=22222222-2222-2222-2222-222222222222
failures=0
export FAKE_SIM_STATE="$state" PATH="$tests/bin:$PATH" RATP_SIM_LOCK="$state/lock" TROME_LOGS="$state/logs" TROME_CHECK_LEDGER="$state/factory-checks.jsonl"
unset RATP_SIM_SIZE RATP_SIM_SLOTS RATP_SIM_HELD_LOCK RATP_SIM_HELD_PID RATP_SIM_MERGE RATP_MERGE_QUEUE || true

version=$(sed -n 's/^watcher_version=//p' "$scripts/sim-lock.sh")

fake_watcher() {
    name=$1
    shift
    mkdir "$state/$name"
    printf 'trap "kill \\$!; exit" TERM\nsleep 600 &\nwait\n' > "$state/$name/sim-lock.sh"
    (/bin/sh "$state/$name/sim-lock.sh" watch "$@" > /dev/null 2>&1 & echo $! > "$state/$name/pid")
    cat "$state/$name/pid"
}

idle_watcher=$(fake_watcher idle-watcher "$version")

cleanup() {
    kill ${watcher:-} ${started:-} 2> /dev/null || true
    for fake in "$state"/*/pid "$state"/line.*.pid; do
        kill "$(cat "$fake")" 2> /dev/null || true
    done
    kill "$(cat "$RATP_SIM_LOCK.slots-watcher" 2> /dev/null)" 2> /dev/null || true
    rm -rf "$state"
}
trap cleanup EXIT

pretend_a_watcher_runs() {
    echo "$idle_watcher" > "$RATP_SIM_LOCK.slots-watcher"
}
pretend_a_watcher_runs

booted() {
    xcrun simctl list devices booted | sed -n -E 's/^    ([^ ]+) .*/\1/p' | sort | tr '\n' ' '
}

hold() {
    mkdir "$1"
    echo "$idle_watcher" > "$1/pid"
    echo /another/worktree > "$1/worktree"
}

wait_for() {
    tries=0
    until "$@" || [ "$tries" -ge 20 ]; do
        sleep 1
        tries=$((tries + 1))
    done
}

wait_for_two_watcher_passes() {
    for pass in 1 2; do
        rm -f "$RATP_SIM_LOCK.last"
        wait_for test -e "$RATP_SIM_LOCK.last"
    done
}

logged() {
    grep -qF "$1" "$state/background.log" 2> /dev/null
}

# The log is emptied before the job starts: the job opens it only after the fork, and a check that reads it first
# would find the wait line of the job before.
in_background() {
    : > "$state/background.log"
    RATP_SIM_POLL_SECONDS=1 "$@" > "$state/background.log" 2>&1 &
    background=$!
    wait_for logged "Waiting for the Simulator lock"
}

finish_background() {
    tries=0
    while kill -0 "$background" 2> /dev/null && [ "$tries" -lt 20 ]; do
        sleep 1
        tries=$((tries + 1))
    done
    kill "$background" 2> /dev/null || true
    wait "$background" 2> /dev/null || true
}

ran() {
    cat "$state/$1" 2> /dev/null || echo waiting
}

expect() {
    if [ "$2" = "$3" ]; then
        echo "ok   $1"
    else
        echo "FAIL $1: expected '$3', got '$2'"
        failures=$((failures + 1))
    fi
}

watch_in_background() {
    RATP_SIM_WATCH_SECONDS=1 "$scripts/sim-lock.sh" watch > /dev/null 2>&1 &
    watcher=$!
}

stop_watcher() {
    kill "$watcher" 2> /dev/null || true
    wait "$watcher" 2> /dev/null || true
    watcher=
    pretend_a_watcher_runs
}

is_running() {
    if kill -0 "$1" 2> /dev/null; then echo running; else echo stopped; fi
}

wait_until_stopped() {
    tries=0
    while kill -0 "$1" 2> /dev/null && [ "$tries" -lt 20 ]; do
        sleep 1
        tries=$((tries + 1))
    done
}

is_the_watcher_itself() {
    case $1 in
        *setsid*) return 1 ;;
        *"sim-lock.sh watch"*) return 0 ;;
        *) return 1 ;;
    esac
}

command_of_started_watcher() {
    started=$(cat "$RATP_SIM_LOCK.slots-watcher")
    tries=0
    command=$(ps -p "$started" -o command= 2> /dev/null)
    until is_the_watcher_itself "$command" || [ "$tries" -ge 20 ]; do
        sleep 1
        tries=$((tries + 1))
        command=$(ps -p "$started" -o command= 2> /dev/null)
    done
    echo "$command" | sed 's/^[^ ]* //'
}

stop_started_watcher() {
    started=$(cat "$RATP_SIM_LOCK.slots-watcher")
    kill "$started" 2> /dev/null || true
    wait_until_stopped "$started"
    started=
    pretend_a_watcher_runs
}

wait_until_booted() {
    tries=0
    while [ "$(booted)" != "$1" ] && [ "$tries" -lt 20 ]; do
        sleep 1
        tries=$((tries + 1))
    done
}

small_open() {
    RATP_SIM_SIZE=small "$scripts/sim-lock.sh" open "$scripts/simulator.sh" boot > /dev/null
}

echo "RATP-Shared Booted" > "$state/device.$default"

small_open
small=$("$scripts/simulator.sh" booted | grep -vxF "$default")
expect "make run SMALL=1 shuts down RATP-Shared and boots only the small Simulator" "$(booted)" "RATP-Shared-Small "
expect "the small Simulator is an iPhone SE" "$(cat "$state/type.$small")" "com.apple.CoreSimulator.SimDeviceType.iPhone-SE-3rd-generation"
expect "the lock keeps the small Simulator" "$(cat "$RATP_SIM_LOCK/udid")" "$small"
mkdir -p "$state/TROME.app"
/usr/libexec/PlistBuddy -c 'Add CFBundleIdentifier string com.example.trome.dev' "$state/TROME.app/Info.plist" > /dev/null
echo com.example.trome.dev > "$state/apps.$small"
RATP_SIM_LANGUAGE=en "$scripts/sim-lock.sh" reopen "$scripts/simulator.sh" switch-language "$state/TROME.app" > /dev/null
expect "switch-language after make run SMALL=1 keeps only the small Simulator booted" "$(booted)" "RATP-Shared-Small "
expect "switch-language after make run SMALL=1 opens the app again on the small Simulator" "$(cat "$state/launched.$small" 2> /dev/null || true)" "com.example.trome.dev"
expect "switch-language after make run SMALL=1 does not open the app on RATP-Shared" "$(cat "$state/launched.$default" 2> /dev/null || true)" ""
expect "the lock keeps the small Simulator after switch-language" "$(cat "$RATP_SIM_LOCK/udid") $(cat "$RATP_SIM_LOCK/size")" "$small small"
"$scripts/sim-lock.sh" reopen false > /dev/null 2>&1 && reopened=passes || reopened=fails
expect "a reopen whose command fails fails, and this folder keeps its Simulator, with no job running" \
    "$reopened $(cat "$RATP_SIM_LOCK/udid") $(cat "$RATP_SIM_LOCK/pid" 2> /dev/null || echo idle)" "fails $small idle"

"$scripts/sim-lock.sh" open sh -c '"$1" boot && kill -0 "$(cat "$RATP_SIM_LOCK/pid")" && echo held > "$FAKE_SIM_STATE/switch"' \
    sh "$scripts/simulator.sh" > /dev/null
expect "make run after make run SMALL=1 in the same folder shuts down the small Simulator and boots RATP-Shared again" "$(booted)" "RATP-Shared "
expect "a live job holds the lock while the session switches Simulator" "$(cat "$state/switch" 2> /dev/null || true)" "held"
expect "the session keeps the lock with no job after the switch" "$(test -e "$RATP_SIM_LOCK/pid" && echo job || true)" ""
expect "the lock follows the Simulator of the session" "$(cat "$RATP_SIM_LOCK/udid")" "$default"

small_open
echo com.example.trome.dev > "$state/apps.$small"
"$scripts/sim-lock.sh" free
expect "make simulator-shutdown after make run SMALL=1 keeps only the small Simulator booted" "$(booted)" "RATP-Shared-Small "
expect "make simulator-shutdown after make run SMALL=1 removes the app from the small Simulator" "$(cat "$state/apps.$small")" ""
expect "make simulator-shutdown frees the lock" "$(test -e "$RATP_SIM_LOCK" && echo held || true)" ""

echo com.example.trome.dev > "$state/apps.$small"
echo com.example.trome.dev > "$state/apps.$default"
RATP_SIM_SIZE=small "$scripts/sim-lock.sh" job "$scripts/simulator.sh" reset > /dev/null
expect "a job on the small Simulator removes the app that an earlier job left on it" "$(cat "$state/apps.$small")" ""
"$scripts/sim-lock.sh" job "$scripts/simulator.sh" reset > /dev/null
expect "a job on RATP-Shared removes the app that an earlier job left on it" "$(cat "$state/apps.$default")" ""
printf '%s\n' com.example.trome.dev.render-check-host io.github.valfur03.trome com.example.trome.dev.uitests.xctrunner com.other.App io.github.valfur03.tromeother > "$state/apps.$default"
"$scripts/sim-lock.sh" job "$scripts/simulator.sh" reset > /dev/null
expect "a job removes the host app of the render check and the Release app, and keeps the test runners and the other apps" \
    "$(tr '\n' ' ' < "$state/apps.$default")" "com.example.trome.dev.uitests.xctrunner com.other.App io.github.valfur03.tromeother "
printf '%s\n' com.example.RATPActivity com.example.RATPActivityRenderCheckHost com.example.RATPActivityUITests.xctrunner \
    com.example.RATPActivityDocsScreenshots.xctrunner com.example.RATPActivityOtherHost com.example.trome.dev.docs-screenshots.xctrunner \
    > "$state/apps.$default"
"$scripts/sim-lock.sh" job "$scripts/simulator.sh" reset > /dev/null
expect "a job removes every app and test runner of a build with the old bundle IDs" \
    "$(tr '\n' ' ' < "$state/apps.$default")" "com.example.trome.dev.docs-screenshots.xctrunner "

echo "RATP-Shared Booted" > "$state/device.$default"
echo "RATP-Shared-Small Booted" > "$state/device.$small"
RATP_SIM_SIZE=small "$scripts/sim-lock.sh" open true
watch_in_background
wait_until_booted "RATP-Shared-Small "
expect "while make run SMALL=1 keeps the lock, the watcher shuts down RATP-Shared even when it was booted before the job" "$(booted)" "RATP-Shared-Small "
"$scripts/sim-lock.sh" free
small_open
echo "RATP-Shared Booted" > "$state/device.$default"
wait_until_booted "RATP-Shared-Small "
expect "while make run SMALL=1 keeps the lock, the watcher shuts down RATP-Shared that another tool boots" "$(booted)" "RATP-Shared-Small "
cat > "$state/e2e-after-small.sh" << 'EOF'
"$1" boot > /dev/null
for pass in 1 2; do
    rm -f "$RATP_SIM_LOCK.last"
    tries=0
    until [ -e "$RATP_SIM_LOCK.last" ] || [ "$tries" -ge 20 ]; do
        sleep 1
        tries=$((tries + 1))
    done
done
"$1" booted | tr '\n' ' ' > "$FAKE_SIM_STATE/joined"
EOF
"$scripts/sim-lock.sh" job sh "$state/e2e-after-small.sh" "$scripts/simulator.sh" > /dev/null
expect "make e2e after make run SMALL=1 in the same folder shuts down the small Simulator and keeps RATP-Shared booted" "$(ran joined)" "$default "
echo "RATP-Shared-Small Shutdown" > "$state/device.$small"
cat > "$state/boot-small-during-job.sh" << 'EOF'
"$1" boot > /dev/null
echo "RATP-Shared-Small Booted" > "$FAKE_SIM_STATE/device.$2"
tries=0
while [ "$("$1" booted)" != "$3" ] && [ "$tries" -lt 20 ]; do
    sleep 1
    tries=$((tries + 1))
done
"$1" booted > "$FAKE_SIM_STATE/job-others"
EOF
"$scripts/sim-lock.sh" job sh "$state/boot-small-during-job.sh" "$scripts/simulator.sh" "$small" "$default" > /dev/null
stop_watcher
expect "while a job uses RATP-Shared, the watcher shuts down the small Simulator that another tool boots" "$(ran job-others)" "$default"

"$scripts/sim-lock.sh" job true
expect "a job keeps a watcher of its own version" "$(is_running "$idle_watcher") $(cat "$RATP_SIM_LOCK.slots-watcher")" "running $idle_watcher"

newer_watcher=$(fake_watcher newer-watcher $((version + 1)))
echo "$newer_watcher" > "$RATP_SIM_LOCK.slots-watcher"
"$scripts/sim-lock.sh" job true
expect "a job keeps a watcher of newer scripts" "$(is_running "$newer_watcher") $(cat "$RATP_SIM_LOCK.slots-watcher")" "running $newer_watcher"
kill "$newer_watcher"
pretend_a_watcher_runs

old_watcher=$(fake_watcher old-watcher)
older_watcher=$(fake_watcher older-watcher)
echo "$old_watcher" > "$RATP_SIM_LOCK.slots-watcher"
echo "$older_watcher" > "$RATP_SIM_LOCK.watcher"
echo "RATP-Shared Shutdown" > "$state/device.$default"
RATP_SIM_WATCH_SECONDS=1 RATP_SIM_SIZE=small "$scripts/sim-lock.sh" open "$scripts/simulator.sh" boot > /dev/null
wait_until_stopped "$old_watcher"
wait_until_stopped "$older_watcher"
expect "make run stops the watchers of old scripts" "$(is_running "$old_watcher") $(is_running "$older_watcher")" "stopped stopped"
expect "make run starts a watcher of its own scripts in their place" "$(command_of_started_watcher)" "$scripts/sim-lock.sh watch $version"
echo "RATP-Shared Booted" > "$state/device.$default"
wait_until_booted "RATP-Shared-Small "
expect "after an old watcher ran, the watcher shuts down RATP-Shared that another tool boots while make run SMALL=1 keeps the lock" "$(booted)" "RATP-Shared-Small "
"$scripts/sim-lock.sh" free
stop_started_watcher
echo "RATP-Shared-Small Shutdown" > "$state/device.$small"

mkdir -p "$state/removed/ios"
cp -R "$scripts" "$state/removed/ios/scripts"
hold "$RATP_SIM_LOCK"
RATP_SIM_WATCH_SECONDS=1 "$state/removed/ios/scripts/sim-lock.sh" watch > /dev/null 2>&1 &
watcher=$!
wait_for grep -qx "$watcher" "$RATP_SIM_LOCK.slots-watcher"
rm -rf "$state/removed"
wait_until_stopped "$watcher"
expect "a watcher stops when its worktree is removed" "$(is_running "$watcher")" "stopped"
stop_watcher
rm -rf "$RATP_SIM_LOCK"

"$scripts/sim-lock.sh" job "$scripts/simulator.sh" boot > /dev/null
expect "a job keeps RATP-Shared booted after it ends" "$(booted)" "RATP-Shared "

echo "RATP-Shared-Small Booted" > "$state/device.$small"
"$scripts/sim-lock.sh" job "$scripts/simulator.sh" boot > /dev/null
expect "a job shuts down a small Simulator left booted" "$(booted)" "RATP-Shared "

echo "RATP-Shared Shutdown" > "$state/device.$default"
echo "RATP-Shared-Small Booted" > "$state/device.$small"
no_shutdown=$(FAKE_SHUTDOWN_FAILS=1 "$scripts/sim-lock.sh" job "$scripts/simulator.sh" reset sh -c 'echo ran > "$FAKE_SIM_STATE/no-shutdown"' > /dev/null 2>&1 && echo passes || echo fails)
expect "a job does not boot RATP-Shared when it cannot shut down the small Simulator" "$(booted)" "RATP-Shared-Small "
expect "a job fails and does not run its command when it cannot shut down the small Simulator" "$no_shutdown $(cat "$state/no-shutdown" 2> /dev/null || true)" "fails "
expect "a job that cannot shut down the small Simulator frees the lock" "$(test -e "$RATP_SIM_LOCK" && echo held || true)" ""

"$scripts/sim-lock.sh" job false > /dev/null 2>&1 || true
expect "a failed job frees the lock" "$(test -e "$RATP_SIM_LOCK" && echo held || true)" ""

touch -t 202001010000 "$RATP_SIM_LOCK.last"
RATP_SIM_IDLE_MINUTES=1 "$scripts/sim-lock.sh" watch
pretend_a_watcher_runs
expect "the idle watcher shuts down every shared Simulator" "$(booted)" ""

"$scripts/sim-lock.sh" job "$scripts/simulator.sh" boot > /dev/null
printf '%s\n' com.apple.Maps com.example.trome.dev com.example.trome.dev.uitests.xctrunner com.other.App io.github.valfur03.trome > "$state/prefs.$default"
"$scripts/sim-lock.sh" job "$scripts/simulator.sh" reset > /dev/null
expect "a job deletes the saved settings that the app of an earlier job left on the Simulator" "$(tr '\n' ' ' < "$state/prefs.$default")" "com.apple.Maps com.other.App "
echo com.example.trome.dev >> "$state/prefs.$default"
expect "a job goes on when the Simulator lists settings of the app that it cannot delete" "$(FAKE_DEFAULTS_DELETE_FAILS=1 "$scripts/sim-lock.sh" job "$scripts/simulator.sh" reset > /dev/null 2>&1 && echo reset || true)" "reset"

echo com.example.trome.dev > "$state/apps.$default"
echo "Allow TROME to also use your location even when you are not using the app?" > "$state/popup.$default"
"$scripts/sim-lock.sh" job "$scripts/simulator.sh" reset > /dev/null
expect "a job closes a system popup that an earlier job left on the Simulator" "$(test -e "$state/popup.$default" && echo shown || true)" ""
expect "a job restarts SpringBoard only after it removed the app of the earlier job" "$(cat "$state/apps-at-springboard-restart.$default" 2> /dev/null || echo "no restart")" ""
expect "a job goes on when SpringBoard does not say it is ready" "$(FAKE_SPRINGBOARD_NOT_READY=1 TROME_SPRINGBOARD_WAIT_SECONDS=1 "$scripts/sim-lock.sh" job "$scripts/simulator.sh" reset > /dev/null 2>&1 && echo reset || true)" "reset"

notification_settings() {
    python3 -c 'import plistlib, sys; print(" ".join(sorted(plistlib.load(open(sys.argv[1], "rb"))["sectionInfo"])))' "$1"
}
notifications="$state/data.$default/Library/BulletinBoard/VersionedSectionInfo.plist"
mkdir -p "${notifications%/*}"
# The settings of the app as iOS archives them: allowed by a tap on 2026-11-07 at 09:40:12 UTC.
python3 -c 'import plistlib, sys
allowed = plistlib.dumps({"$archiver": "NSKeyedArchiver", "$top": {"root": plistlib.UID(1)}, "$objects": ["$null",
    {"authorizationStatus": 2, "lastUserGrantedAuthorizationDate": plistlib.UID(2)}, {"NS.time": 815737212.0}]}, fmt=plistlib.FMT_BINARY)
sections = {name: allowed if name == "com.example.trome.dev" else b"settings" for name in sys.argv[2:]}
plistlib.dump({"sectionInfo": sections, "sectionInfoVersionNumber": 2}, open(sys.argv[1], "wb"))' \
    "$notifications" com.apple.Maps com.example.trome.dev com.example.trome.dev.render-check-host com.other.App io.github.valfur03.trome
cp "$notifications" "$state/notifications-of-the-app"
"$scripts/sim-lock.sh" job "$scripts/simulator.sh" reset > /dev/null
expect "a job removes the notification setting that the app of an earlier job left on the Simulator" "$(notification_settings "$notifications")" "com.apple.Maps com.other.App"
expect "a job removes the notification setting before SpringBoard restarts and reads it" "$(notification_settings "$state/notifications-at-springboard-restart.$default")" "com.apple.Maps com.other.App"

# What a stop of the reset says, one word per kind of evidence, so that one failure is enough to name its cause.
notification_evidence_kinds() {
    printf '%s\n' "$1" | sed -n -E \
        -e 's/^  com\.example\.trome\.dev: allowed, granted at 2026-11-07 09:40:12$/setting/p' \
        -e 's/^  The file was written again [0-9.]+ s ago, [0-9.]+ s after the reset removed the settings of the app, [0-9.]+ s before the new SpringBoard started$/written-by-the-old-springboard/p' \
        -e 's/^  SpringBoard: pid [0-9]+, [0-9]+ s old at the removal; pid [0-9]+ after the restart$/springboard/p' \
        -e 's/^  The new SpringBoard started from a file with the setting of com\.example\.trome\.dev [a-z0-9. -]+: a write put it back before the restart$/read-at-restart/p' \
        -e 's/^  The new SpringBoard started from a file without it: it took the setting from somewhere else$/not-read-at-restart/p' \
        -e 's/^  The Simulator had been booted for (an unknown time|[0-9]+ s)$/booted/p' \
        -e 's/^  Load of the Mac: [0-9.]+ [0-9.]+ [0-9.]+ \(1, 5 and 15 min averages\) on [0-9]+ cores$/load/p' \
        | paste -s -d ' ' -
}
reset_log="$TROME_LOGS/notification-reset.log"

# Just after a cold boot, the SpringBoard of the boot still holds the setting of the app, and writes it to the file
# about 4 s after its start (here 3 s, from the start that the test gives it): the reset waits for that write before it
# removes the setting, so that the write cannot put it back.
cp "$state/notifications-of-the-app" "$notifications"
touch -t 202611070900 "$notifications"
echo 500 > "$state/springboard-pid.$default"
date +%s > "$state/springboard-started.500"
(sleep 3 && cp "$state/notifications-of-the-app" "$notifications") &
boot_springboard_write=$!
output=$("$scripts/sim-lock.sh" job "$scripts/simulator.sh" reset sh -c 'echo ran' 2>&1 || true)
wait "$boot_springboard_write"
expect "a job right after a cold boot ends with no notification setting of the app, though the SpringBoard of the boot writes it after the job started" \
    "$output $(notification_settings "$notifications")" "ran com.apple.Maps com.other.App"

output=$(TZ=UTC FAKE_SPRINGBOARD_SAVES_NOTIFICATIONS="$state/notifications-of-the-app" "$scripts/sim-lock.sh" job "$scripts/simulator.sh" reset sh -c 'echo ran' 2>&1 || true)
expect "a job stops when SpringBoard keeps the notification setting of the app" "$(printf '%s\n' "$output" | head -n 1)" "The Simulator still keeps the notification setting of com.example.trome.dev com.example.trome.dev.render-check-host io.github.valfur03.trome after the reset, so the app would get no notification question."
expect "a job that stops on the notification setting says what iOS kept, when it was written, how long the Simulator was booted and the load of the Mac" \
    "$(notification_evidence_kinds "$output")" "setting written-by-the-old-springboard springboard read-at-restart booted load"
expect "a job that stops on the notification setting keeps its evidence in a log" \
    "$(sed -n -E 's/^[0-9-]+ [0-9:]+ Simulator [0-9A-F-]+: (The Simulator still keeps the notification setting of [a-z.]+) .*/\1/p' "$reset_log") $(notification_evidence_kinds "$(cat "$reset_log")")" \
    "The Simulator still keeps the notification setting of com.example.trome.dev setting written-by-the-old-springboard springboard read-at-restart booted load"
expect "a job that stops on the notification setting names its log" "$(printf '%s\n' "$output" | tail -n 1)" "  (kept in $reset_log)"

# A new SpringBoard that holds the setting from somewhere else writes it about 4 s after it starts (here 2 s): the job
# waits for that write, and stops with its evidence, rather than check too early and let the app get no question.
rm -f "$reset_log"
cp "$state/notifications-of-the-app" "$notifications"
output=$(TZ=UTC FAKE_NEW_SPRINGBOARD_WRITES="$state/notifications-of-the-app" "$scripts/sim-lock.sh" job "$scripts/simulator.sh" reset sh -c 'echo ran' 2>&1 || true)
expect "a job stops when the new SpringBoard writes the notification setting of the app after its start, and says so" \
    "$(printf '%s\n' "$output" | head -n 1) $(printf '%s\n' "$output" | sed -n -E 's/^  The file was written again [0-9.]+ s ago, [0-9.]+ s after the reset removed the settings of the app, [0-9.]+ s (after) the new SpringBoard started$/written-\1-the-new-springboard-started/p') $(notification_evidence_kinds "$output" | sed 's/.* \([a-z-]*-at-restart\) .*/\1/')" \
    "The Simulator still keeps the notification setting of com.example.trome.dev com.example.trome.dev.render-check-host io.github.valfur03.trome after the reset, so the app would get no notification question. written-after-the-new-springboard-started not-read-at-restart"

# ps counts the age of a process in the whole seconds that began since its start, so a SpringBoard 0.4 s old can show
# 1 s: the reset's own removal, written in the second just before, is not the new SpringBoard's write, and the reset
# keeps waiting rather than check before the new SpringBoard wrote what it holds.
python3 -c 'import os, sys, time; written = int(time.time()) - 0.001; os.utime(sys.argv[1], (written, written))' "$notifications"
expect "a job keeps waiting for the new SpringBoard's write when the removal falls in the second before the age that ps shows" \
    "$("$scripts/simulator-notifications.py" saved-since "$state/data.$default" 1 && echo saved || echo waiting)" "waiting"

chronod_line() {
    echo "2026-10-01 15:31:19.389 Df chronod[28175:eb6459] [com.apple.chrono:taskservice] $1"
}
chronod_busy() {
    chronod_line "Add pending task: descriptor<com.example.trome.dev::com.example.trome.dev.widget>.84AB4E5B"
    chronod_line "No available queue to process pending tasks"
}
chronod_idle() {
    chronod_line "[84AB4E5B]: task session completed in 0.070800s. time since creation: 0.070854s"
    chronod_line "No tasks pending"
}
wait_for_widget_host() {
    "$scripts/sim-lock.sh" job "$scripts/simulator.sh" wait-for-widget-host sh -c 'echo ran > "$FAKE_SIM_STATE/after-widget-host"' 2> "$state/widget-host.err" > /dev/null
    cat "$state/after-widget-host" 2> /dev/null || echo "did not run"
    rm -f "$state/after-widget-host" "$state/chronod-log.$default" "$state/chronod-log.$default.next"
}
widget_host_message() {
    sed -n -E 's/.*(Waiting for the widget host|still had work queued).*/\1/p' "$state/widget-host.err" | paste -s -d ' ' -
}
expect "a job runs at once when the widget host of the Simulator logs no work" "$(wait_for_widget_host) $(widget_host_message)" "ran "
{ chronod_busy; chronod_idle; } > "$state/chronod-log.$default"
expect "a job runs at once when the widget host has emptied its queue" "$(wait_for_widget_host) $(widget_host_message)" "ran "
{ chronod_idle; chronod_line "[84AB4E5B]: starting pended task descriptor<com.example.trome.dev::com.example.trome.dev.widget>.84AB4E5B; pendingTasks.count = 12"; } > "$state/chronod-log.$default"
chronod_line "[84AB4E5B]: starting pended task descriptor<com.example.trome.dev::com.example.trome.dev.widget>.84AB4E5B; pendingTasks.count = 0" > "$state/chronod-log.$default.next"
expect "a job waits while the widget host has tasks queued, then runs" "$(wait_for_widget_host) $(widget_host_message)" "ran Waiting for the widget host"
{ chronod_line "[84AB4E5B]: task session started. created 0.000127s ago."; chronod_line "[84AB4E5B]: starting pended task descriptor<com.apple.news::com.apple.news.tag>.84AB4E5B; pendingTasks.count = 0"; } > "$state/chronod-log.$default"
{ cat "$state/chronod-log.$default"; chronod_idle; } > "$state/chronod-log.$default.next"
expect "a job waits while the widget host runs a task with none queued, as before it queues the rest of its work at boot, then runs" "$(wait_for_widget_host) $(widget_host_message)" "ran Waiting for the widget host"
echo "2026-10-01 15:31:19.389 Df chronod[28175:eb6459] [com.apple.chrono:keepalive] Added: com.apple.chrono.startup" > "$state/chronod-log.$default"
{ cat "$state/chronod-log.$default"; echo "2026-10-01 15:31:39.389 Df chronod[28175:eb6459] [com.apple.chrono:keepalive] Removed: com.apple.chrono.startup"; } > "$state/chronod-log.$default.next"
expect "a job waits while the widget host starts, before it queues its first task, then runs" "$(wait_for_widget_host) $(widget_host_message)" "ran Waiting for the widget host"
chronod_line "Would pop task, but all extensions are busy, namely [com.example.trome.dev::com.example.trome.dev.widget]" > "$state/chronod-log.$default"
expect "a job says that it waits for the widget host before it goes on at the limit, also when the limit is reached at the first check" "$(TROME_WIDGET_HOST_WAIT_SECONDS=0 wait_for_widget_host) $(widget_host_message)" "ran Waiting for the widget host still had work queued"

dasd_line() {
    echo "${dasd_time:-2026-10-17 10:23:18}.911 Df dasd[93643:2e482f] [com.apple.duetactivityscheduler:lifecycle] $1"
}
wallpaper_update_submitted() {
    dasd_line "SUBMITTED com.apple.springboard.posterboardupdate.overnight:6471FC at priority 30 with interval 86400 ($1 - Sat Oct 17 10:23:18 2026)"
}
wallpaper_update_started() {
    dasd_line 'STARTED <_DASActivity: "com.apple.springboard.posterboardupdate.overnight:6471FC", Utility, 60s, [10/17/26, 5:35:18 AM - 10/17/26, 10:23:18 AM], Started at 10/17/26, 10:26:47 AM, Group: com.apple.dasd.defaultIntensive, Intensive: CPU Memory Disk GPU, PID: 94841>'
}
wallpaper_update_completed() {
    dasd_line 'COMPLETED <_DASActivity: "com.apple.springboard.posterboardupdate.overnight:6471FC", Utility, 60s, [10/17/26, 5:35:18 AM - 10/17/26, 10:23:18 AM], Started at 10/17/26, 10:26:47 AM, Group: com.apple.dasd.defaultIntensive, InternalGroups: {('
    wallpaper_update_submitted "Sun Oct 18 05:38:47 2099"
}
# One job on the Simulator as it is; wait_for_wallpaper_update is one job on a new Simulator, whose log each case writes.
wallpaper_update_job() {
    rm -f "$state/dasd-reads.$default"
    "$scripts/sim-lock.sh" job "$scripts/simulator.sh" wait-for-wallpaper-update sh -c 'echo ran > "$FAKE_SIM_STATE/after-wallpaper-update"' 2> "$state/wallpaper-update.err" > /dev/null
    cat "$state/after-wallpaper-update" 2> /dev/null || echo "did not run"
    rm -f "$state/after-wallpaper-update"
}
wait_for_wallpaper_update() {
    wallpaper_update_job
    rm -f "$state/dasd-log.$default" "$state/dasd-log.$default.next" "$TROME_LOGS/wallpaper-update-read.$default".*
}
# Which part of the log the job read for the daily update: whole, or since its last read.
daily_update_reads() {
    sed -n 's/^overnight //p' "$state/dasd-reads.$default" 2> /dev/null | paste -s -d ' ' -
}
wallpaper_update_message() {
    sed -n -E 's/.*(Waiting for the daily update|Waiting for the wallpaper prewarm|still [a-z]+|has ended|already waited|holds back).*/\1/p' "$state/wallpaper-update.err" | paste -s -d ' ' -
}
expect "a job runs at once when the scheduler of iOS logs nothing of the daily wallpaper update" "$(wait_for_wallpaper_update) $(wallpaper_update_message)" "ran "
wallpaper_update_submitted "Sun Oct 18 05:38:47 2099" > "$state/dasd-log.$default"
expect "a job runs at once when the daily wallpaper update is not due yet" "$(wait_for_wallpaper_update) $(wallpaper_update_message)" "ran "
{ wallpaper_update_submitted "Sat Oct 17 05:35:18 2026"; wallpaper_update_started; wallpaper_update_completed; } > "$state/dasd-log.$default"
expect "a job runs at once when the daily wallpaper update has run" "$(wait_for_wallpaper_update) $(wallpaper_update_message)" "ran "
wallpaper_update_submitted "Sat Oct  3 05:35:18 2026" > "$state/dasd-log.$default"
{ wallpaper_update_submitted "Sat Oct  3 05:35:18 2026"; (dasd_time=$(date '+%Y-%m-%d %H:%M:%S'); wallpaper_update_started; wallpaper_update_completed); } > "$state/dasd-log.$default.next"
expect "a job waits while the daily wallpaper update is due, until iOS has run it, then runs" "$(wait_for_wallpaper_update) $(wallpaper_update_message)" "ran Waiting for the daily update has ended"
{ wallpaper_update_submitted "Sat Oct 17 05:35:18 2026"; wallpaper_update_started; } > "$state/dasd-log.$default"
expect "a job runs at once when the daily wallpaper update started more than 10 minutes ago and its end was not logged" "$(wait_for_wallpaper_update) $(wallpaper_update_message)" "ran "
{ wallpaper_update_submitted "Sat Oct 17 05:35:18 2026"; (dasd_time=$(date '+%Y-%m-%d %H:%M:%S'); wallpaper_update_started); } > "$state/dasd-log.$default"
{ cat "$state/dasd-log.$default"; (dasd_time=$(date '+%Y-%m-%d %H:%M:%S'); wallpaper_update_completed); } > "$state/dasd-log.$default.next"
expect "a job that reaches the limit while the daily wallpaper update runs waits for its end" "$(TROME_WALLPAPER_UPDATE_WAIT_SECONDS=0 wait_for_wallpaper_update) $(wallpaper_update_message)" "ran Waiting for the daily update still running has ended"
wallpaper_update_submitted "Sat Oct  3 05:35:18 2026" > "$state/dasd-log.$default"
expect "a job goes on at the limit when the daily wallpaper update stays due" "$(TROME_WALLPAPER_UPDATE_WAIT_SECONDS=0 wait_for_wallpaper_update) $(wallpaper_update_message)" "ran Waiting for the daily update still due"
wallpaper_update_submitted "Sat Oct  3 05:35:18 2026" > "$state/dasd-log.$default"
expect "the next job does not wait again for the same due update" "$(TROME_WALLPAPER_UPDATE_WAIT_SECONDS=0 wait_for_wallpaper_update) $(wallpaper_update_message)" "ran already waited"
wallpaper_update_submitted "Sun Oct  4 05:35:18 2026" > "$state/dasd-log.$default"
expect "a job waits again for the next due update" "$(TROME_WALLPAPER_UPDATE_WAIT_SECONDS=0 wait_for_wallpaper_update) $(wallpaper_update_message)" "ran Waiting for the daily update still due"
rm -f "$TROME_LOGS/wallpaper-update-gave-up"
# The whole log grows each day, and its read took 78 s at each job on a busy Mac: only the first job reads it all.
wallpaper_update_submitted "Sat Oct  3 05:35:18 2026" > "$state/dasd-log.$default"
expect "the first job on a Simulator reads its whole log for the daily wallpaper update" "$(TROME_WALLPAPER_UPDATE_WAIT_SECONDS=0 wallpaper_update_job) $(wallpaper_update_message) $(daily_update_reads)" "ran Waiting for the daily update still due whole"
rm -f "$TROME_LOGS/wallpaper-update-gave-up"
expect "the next job reads only the log since the last read, and still sees the due update that the older log holds" "$(TROME_WALLPAPER_UPDATE_WAIT_SECONDS=0 wallpaper_update_job) $(wallpaper_update_message) $(daily_update_reads)" "ran Waiting for the daily update still due since"
rm -f "$TROME_LOGS/wallpaper-update-gave-up"
{ cat "$state/dasd-log.$default"; (dasd_time=$(date '+%Y-%m-%d %H:%M:%S'); wallpaper_update_started; wallpaper_update_completed); } > "$state/dasd-log.$default.next"
mv "$state/dasd-log.$default.next" "$state/dasd-log.$default"
expect "a job sees the run of the daily wallpaper update logged since the last read, and runs at once" "$(wait_for_wallpaper_update) $(wallpaper_update_message) $(daily_update_reads)" "ran  since"
# The prewarm, as SpringBoard submits it at each of its starts (the lines of a real run, 2026-11-01).
wallpaper_prewarm_submitted() {
    dasd_line "SUBMITTED com.apple.springboard.posterboardupdate.prewarm:AC4ACC at priority 30 ($1 - Sun Nov  1 20:47:45 2026)"
}
wallpaper_prewarm_started() {
    dasd_line 'STARTED <_DASActivity: "com.apple.springboard.posterboardupdate.prewarm:AC4ACC", Utility, 60s, [11/1/26, 8:42:45 PM - 11/1/26, 8:47:45 PM], Started at 11/1/26, 8:48:34 PM, Group: com.apple.dasd.defaultIntensive, Intensive: CPU Memory Disk GPU, PID: 17251>'
}
wallpaper_prewarm_completed() {
    dasd_line 'COMPLETED <_DASActivity: "com.apple.springboard.posterboardupdate.prewarm:AC4ACC", Utility, 60s, [11/1/26, 8:42:45 PM - 11/1/26, 8:47:45 PM], Started at 11/1/26, 8:48:34 PM, Group: com.apple.dasd.defaultIntensive, InternalGroups: {('
}
{ wallpaper_prewarm_submitted "Sun Nov  1 20:42:45 2026"; wallpaper_prewarm_started; wallpaper_prewarm_completed; } > "$state/dasd-log.$default"
expect "a job runs at once when the wallpaper prewarm has run" "$(wait_for_wallpaper_update) $(wallpaper_update_message)" "ran "
wallpaper_prewarm_submitted "Sun Nov  1 20:42:45 2026" > "$state/dasd-log.$default"
{ wallpaper_prewarm_submitted "Sun Nov  1 20:42:45 2026"; wallpaper_prewarm_started; wallpaper_prewarm_completed; } > "$state/dasd-log.$default.next"
expect "a job waits while the wallpaper prewarm is due, until iOS has run it, then runs" "$(wait_for_wallpaper_update) $(wallpaper_update_message)" "ran Waiting for the wallpaper prewarm has ended"
{ wallpaper_prewarm_submitted "Sun Nov  1 20:42:45 2026"; (dasd_time=$(date '+%Y-%m-%d %H:%M:%S'); wallpaper_prewarm_started); } > "$state/dasd-log.$default"
{ cat "$state/dasd-log.$default"; (dasd_time=$(date '+%Y-%m-%d %H:%M:%S'); wallpaper_prewarm_completed); } > "$state/dasd-log.$default.next"
expect "a job that reaches the limit while the wallpaper prewarm runs waits for its end, as a test next to it fails" "$(TROME_WALLPAPER_UPDATE_WAIT_SECONDS=0 wait_for_wallpaper_update) $(wallpaper_update_message)" "ran Waiting for the wallpaper prewarm still running has ended"
{ wallpaper_prewarm_submitted "Sun Nov  1 20:42:45 2026"; wallpaper_prewarm_started; wallpaper_prewarm_completed; wallpaper_update_submitted "Sat Oct  3 05:35:18 2026"; } > "$state/dasd-log.$default"
expect "a job also waits for a due daily wallpaper update after the wallpaper prewarm has run" "$(TROME_WALLPAPER_UPDATE_WAIT_SECONDS=0 wait_for_wallpaper_update) $(wallpaper_update_message)" "ran Waiting for the daily update still due"
rm -f "$TROME_LOGS/wallpaper-update-gave-up"
springboard_started() {
    echo "${dasd_time:-2026-11-01 20:42:44}.322 Df SpringBoard[8751:240b63a] [com.apple.FrontBoard:Process] Bootstrapping osservice<com.apple.SpringBoard>"
}
# After a cold boot, SpringBoard submits the prewarm up to minutes after its start (68 s on 2026-11-02).
{ wallpaper_prewarm_submitted "Sun Nov  1 20:42:45 2026"; wallpaper_prewarm_started; wallpaper_prewarm_completed; (dasd_time=$(date '+%Y-%m-%d %H:%M:%S'); springboard_started); } > "$state/dasd-log.$default"
{ cat "$state/dasd-log.$default"; wallpaper_prewarm_submitted "Sun Nov  1 20:42:45 2026"; wallpaper_prewarm_started; wallpaper_prewarm_completed; } > "$state/dasd-log.$default.next"
expect "a job waits after a start of SpringBoard until the wallpaper prewarm that it submits late has run, then runs" "$(wait_for_wallpaper_update) $(wallpaper_update_message)" "ran Waiting for the wallpaper prewarm has ended"
{ wallpaper_prewarm_submitted "Sun Nov  1 20:42:45 2026"; wallpaper_prewarm_started; wallpaper_prewarm_completed; (dasd_time=$(date '+%Y-%m-%d %H:%M:%S'); springboard_started); } > "$state/dasd-log.$default"
expect "a job goes on at the limit when SpringBoard has not submitted the wallpaper prewarm yet" "$(TROME_WALLPAPER_UPDATE_WAIT_SECONDS=0 wait_for_wallpaper_update) $(wallpaper_update_message)" "ran Waiting for the wallpaper prewarm still not"
{ wallpaper_prewarm_submitted "Sun Nov  1 20:42:45 2026"; wallpaper_prewarm_started; wallpaper_prewarm_completed; springboard_started; } > "$state/dasd-log.$default"
expect "a job runs at once when SpringBoard started more than 5 minutes ago and never submitted the wallpaper prewarm" "$(wait_for_wallpaper_update) $(wallpaper_update_message)" "ran "
rm -f "$TROME_LOGS/wallpaper-update-gave-up"
# The lines of the run of 2026-11-07 (shortened): after a cold boot, SpringBoard submitted the prewarm late, the reset
# of the job started SpringBoard again 19 s later, and its new submission failed as dasd still held the first one, so
# dasd logged no submission after that start. iOS held the prewarm back until 14:01:06, in the middle of the tests.
prewarm_of_2026_11_07() {
    echo '2026-11-07 13:51:53.802 Df SpringBoard[38840:26a7079] [com.apple.FrontBoard:Process] Bootstrapping osservice<com.apple.SpringBoard>'
    echo '2026-11-07 13:53:01.829 Df dasd[38868:26a8693] [com.apple.duetactivityscheduler:lifecycle] SUBMITTED com.apple.springboard.posterboardupdate.prewarm:738C4C at priority 30 (Sat Nov  7 13:53:01 2026 - Sat Nov  7 13:58:01 2026)'
    echo '2026-11-07 13:53:20.173 Df SpringBoard[40001:26a8b28] [com.apple.FrontBoard:Process] Bootstrapping osservice<com.apple.SpringBoard>'
    echo '2026-11-07 13:53:55.213 Df dasd[38868:26a9cfa] [com.apple.duetactivityscheduler:scoring] com.apple.springboard.posterboardupdate.prewarm:738C4C:['
    [ "${1:-}" = run ] || return 0
    echo '2026-11-07 14:01:06.148 Df dasd[38868:26b84f5] [com.apple.duetactivityscheduler:lifecycle] STARTED <_DASActivity: "com.apple.springboard.posterboardupdate.prewarm:738C4C", Utility, 60s, [11/7/26, 1:53:01 PM - 11/7/26, 1:58:01 PM], Started at 11/7/26, 2:01:06 PM, Group: com.apple.dasd.defaultIntensive, Intensive: CPU Memory Disk GPU, PID: 40001>'
    echo '2026-11-07 14:03:17.696 Df dasd[38868:26bb0ca] [com.apple.duetactivityscheduler:lifecycle] COMPLETED <_DASActivity: "com.apple.springboard.posterboardupdate.prewarm:738C4C", Utility, 60s, [11/7/26, 1:53:01 PM - 11/7/26, 1:58:01 PM], Started at 11/7/26, 2:01:06 PM, Group: com.apple.dasd.defaultIntensive, InternalGroups: {('
}
prewarm_of_2026_11_07 > "$state/dasd-log.$default"
prewarm_of_2026_11_07 run > "$state/dasd-log.$default.next"
expect "a job waits for the wallpaper prewarm that dasd still holds after a start of SpringBoard (the run of 2026-11-07), until iOS has run it" "$(wait_for_wallpaper_update) $(wallpaper_update_message)" "ran Waiting for the wallpaper prewarm has ended"
{ springboard_started; (dasd_time=$(date '+%Y-%m-%d %H:%M:%S'); wallpaper_prewarm_submitted "Sun Nov  1 20:42:45 2026"; springboard_started); } > "$state/dasd-log.$default"
expect "a job goes on at the limit with the prewarm still due, not still expected, when SpringBoard started again after its submission" "$(TROME_WALLPAPER_UPDATE_WAIT_SECONDS=0 wait_for_wallpaper_update) $(wallpaper_update_message)" "ran Waiting for the wallpaper prewarm still due"
rm -f "$TROME_LOGS/wallpaper-update-gave-up"
# The last read before the tests: the step waits for a prewarm submitted during the other waits of the job, then runs.
prewarm_of_2026_11_07 > "$state/dasd-log.$default"
prewarm_of_2026_11_07 run > "$state/dasd-log.$default.next"
"$scripts/sim-lock.sh" job "$scripts/simulator.sh" wait-for-wallpaper-prewarm sh -c 'echo ran > "$FAKE_SIM_STATE/after-wallpaper-update"' 2> "$state/wallpaper-update.err" > /dev/null
expect "the last read before the tests waits for a due wallpaper prewarm, then runs the tests" "$(cat "$state/after-wallpaper-update" 2> /dev/null || echo "did not run") $(wallpaper_update_message)" "ran Waiting for the wallpaper prewarm has ended"
rm -f "$state/after-wallpaper-update" "$state/dasd-log.$default" "$state/dasd-log.$default.next"
# A make e2e runs a test that fails next to a wallpaper update once more (TROME_WALLPAPER_PREWARM_HELD_SECONDS), so it
# does not wait for a prewarm that iOS holds back. The lines of the run of 2026-11-29 (shortened): after a cold boot,
# dasd held the prewarm from 16:01:19 to 16:12:52, as Spotlight had both of its slots for heavy tasks, and the job
# waited its whole limit of 600 s for it.
prewarm_of_2026_11_29() {
    echo '2026-11-29 16:00:22.781 Df SpringBoard[55819:30721e] [com.apple.FrontBoard:Process] Bootstrapping osservice<com.apple.SpringBoard>'
    echo '2026-11-29 16:00:54.346 Df SpringBoard[61599:30c3df] [com.apple.FrontBoard:Process] Bootstrapping osservice<com.apple.SpringBoard>'
    echo '2026-11-29 16:01:19.568 Df dasd[55846:30a7a9] [com.apple.duetactivityscheduler:lifecycle] SUBMITTED com.apple.springboard.posterboardupdate.prewarm:845F2D at priority 30 (Sun Nov 29 16:01:19 2026 - Sun Nov 29 16:06:19 2026)'
}
prewarm_of_2026_11_29 > "$state/dasd-log.$default"
expect "a job of make e2e goes on at once when iOS holds the wallpaper prewarm back (the run of 2026-11-29)" "$(TROME_WALLPAPER_PREWARM_HELD_SECONDS=30 TROME_WALLPAPER_UPDATE_WAIT_SECONDS=0 wait_for_wallpaper_update) $(wallpaper_update_message)" "ran holds back"
rm -f "$TROME_LOGS/wallpaper-update-gave-up"
prewarm_of_2026_11_29 > "$state/dasd-log.$default"
"$scripts/sim-lock.sh" job env TROME_WALLPAPER_PREWARM_HELD_SECONDS=30 TROME_WALLPAPER_UPDATE_WAIT_SECONDS=0 "$scripts/simulator.sh" wait-for-wallpaper-prewarm sh -c 'echo ran > "$FAKE_SIM_STATE/after-wallpaper-update"' 2> "$state/wallpaper-update.err" > /dev/null
expect "the last read of make e2e before the tests goes on at once when iOS holds the wallpaper prewarm back" "$(cat "$state/after-wallpaper-update" 2> /dev/null || echo "did not run") $(wallpaper_update_message)" "ran holds back"
rm -f "$state/after-wallpaper-update" "$state/dasd-log.$default" "$TROME_LOGS/wallpaper-update-gave-up" "$TROME_LOGS/wallpaper-update-read.$default".*
prewarm_of_2026_11_29 > "$state/dasd-log.$default"
expect "a job with no rerun (the pictures, the film) still waits up to its limit for a wallpaper prewarm that iOS holds back" "$(TROME_WALLPAPER_UPDATE_WAIT_SECONDS=0 wait_for_wallpaper_update) $(wallpaper_update_message)" "ran Waiting for the wallpaper prewarm still due"
rm -f "$TROME_LOGS/wallpaper-update-gave-up"
# iOS starts a prewarm that it does not hold within 3 s of its due time: a make e2e still waits for it.
(dasd_time=$(date '+%Y-%m-%d %H:%M:%S'); wallpaper_prewarm_submitted "$(date '+%a %b %e %H:%M:%S %Y')") > "$state/dasd-log.$default"
{ cat "$state/dasd-log.$default"; wallpaper_prewarm_started; wallpaper_prewarm_completed; } > "$state/dasd-log.$default.next"
expect "a job of make e2e waits for a wallpaper prewarm that has just become due, until iOS has run it, then runs" "$(TROME_WALLPAPER_PREWARM_HELD_SECONDS=30 wait_for_wallpaper_update) $(wallpaper_update_message)" "ran Waiting for the wallpaper prewarm has ended"
wallpaper_update_submitted "Sat Oct  3 05:35:18 2026" > "$state/dasd-log.$default"
expect "a job of make e2e still waits up to its limit for a due daily wallpaper update, which runs for minutes" "$(TROME_WALLPAPER_PREWARM_HELD_SECONDS=30 TROME_WALLPAPER_UPDATE_WAIT_SECONDS=0 wait_for_wallpaper_update) $(wallpaper_update_message)" "ran Waiting for the daily update still due"
rm -f "$TROME_LOGS/wallpaper-update-gave-up" "$state/dasd-log.$default" "$state/dasd-log.$default.next"

language_at_restart() {
    cat "$state/language-at-springboard-restart.$default" 2> /dev/null || echo "no restart"
}
RATP_SIM_LANGUAGE=fr "$scripts/sim-lock.sh" job "$scripts/simulator.sh" reset > /dev/null
expect "RATP_SIM_LANGUAGE=fr sets the Simulator to French before SpringBoard restarts" "$(language_at_restart)" "fr fr_FR"
"$scripts/sim-lock.sh" job "$scripts/simulator.sh" reset > /dev/null
expect "a job sets the Simulator back to English by default" "$(language_at_restart)" "en en_US"
expect "an unknown language fails" "$(RATP_SIM_LANGUAGE=de "$scripts/simulator.sh" reset > /dev/null 2>&1 && echo reset || echo fails)" "fails"
: > "$state/apps.$default"
expect "sim-lock.sh reopen fails when this folder keeps no Simulator" "$("$scripts/sim-lock.sh" reopen true > /dev/null 2>&1 && echo reopened || echo fails)" "fails"
expect "switch-language fails when the app is not in the Simulator" "$(RATP_SIM_LANGUAGE=en "$scripts/simulator.sh" switch-language "$state/TROME.app" > /dev/null 2>&1 && echo switched || echo fails)" "fails"
echo com.example.trome.dev > "$state/apps.$default"
RATP_SIM_LANGUAGE=fr "$scripts/simulator.sh" switch-language "$state/TROME.app" > /dev/null
expect "switch-language keeps the app, sets the language and opens the app again" "$(cat "$state/apps.$default") $(language_at_restart) $(cat "$state/launched.$default")" "com.example.trome.dev fr fr_FR com.example.trome.dev"
rm -f "$state/launched.$default"
RATP_SIM_LANGUAGE=en "$scripts/simulator.sh" language > /dev/null
expect "language keeps the app and restarts SpringBoard in the language, with no app opened" "$(cat "$state/apps.$default") $(language_at_restart) $(cat "$state/launched.$default" 2> /dev/null || echo "not opened")" "com.example.trome.dev en en_US not opened"
# A Live Activity renderer that outlives a restart of SpringBoard cannot be read by XCTest; one stopped after the
# restart makes a Live Activity that shows disappear. So the renderer stops just before SpringBoard restarts.
renderer_stopped_before_springboard() {
    : > "$state/calls"
    "$@" > /dev/null
    awk '/kickstart -k user\/foreground\/com\.apple\.SpringBoard/ { springboard = NR }
        / terminate [^ ]+ com\.apple\.chrono\.WidgetRenderer-Activities$/ { if (springboard) after = NR; else renderer = NR }
        END { print (renderer && springboard == renderer + 1 && !after) ? "just before SpringBoard" : "not just before SpringBoard" }' "$state/calls"
}
expect "a job reset stops the Live Activity renderer just before it restarts SpringBoard" \
    "$(renderer_stopped_before_springboard "$scripts/sim-lock.sh" job "$scripts/simulator.sh" reset)" "just before SpringBoard"
expect "language stops the Live Activity renderer just before it restarts SpringBoard" \
    "$(RATP_SIM_LANGUAGE=en renderer_stopped_before_springboard "$scripts/simulator.sh" language)" "just before SpringBoard"
echo com.example.trome.dev > "$state/apps.$default"
expect "switch-language stops the Live Activity renderer just before it restarts SpringBoard" \
    "$(RATP_SIM_LANGUAGE=en renderer_stopped_before_springboard "$scripts/simulator.sh" switch-language "$state/TROME.app")" "just before SpringBoard"
echo 1 > "$state/global.$default.AppleICUForce24HourTime"
echo 1 > "$state/global.$default.AppleICUForce12HourTime"
echo false > "$state/global.$default.AppleMetricUnits"
echo Inches > "$state/global.$default.AppleMeasurementUnits"
"$scripts/sim-lock.sh" job "$scripts/simulator.sh" reset > /dev/null
expect "a job sets metres and the clock of its language, whatever an earlier job left" "$(cat "$state/global.$default.AppleMetricUnits" "$state/global.$default.AppleMeasurementUnits" | paste -s -d ' ' -) $(ls "$state" | grep -c "^global\.$default\.AppleICUForce" || true)" "true Centimeters 0"
TROME_SIM_CLOCK=12 RATP_SIM_LANGUAGE=fr "$scripts/simulator.sh" language > /dev/null
expect "language with TROME_SIM_CLOCK=12 forces a 12-hour clock, so that the lock screen shows the override time" "$(language_at_restart) $(cat "$state/global.$default.AppleICUForce12HourTime" 2> /dev/null || echo none)" "fr fr_FR true"
RATP_SIM_LANGUAGE=en "$scripts/simulator.sh" language > /dev/null
expect "language with no TROME_SIM_CLOCK removes the forced clock" "$(ls "$state" | grep -c "^global\.$default\.AppleICUForce" || true)" "0"
echo accessibility-extra-extra-extra-large > "$state/ui.$default.content_size"
echo dark > "$state/ui.$default.appearance"
"$scripts/sim-lock.sh" job "$scripts/simulator.sh" reset > /dev/null
expect "a job sets back the default text size and the light appearance that an earlier job changed" "$(cat "$state/ui.$default.content_size" "$state/ui.$default.appearance" | paste -s -d ' ' -)" "large light"

hold "$RATP_SIM_LOCK"
in_background "$scripts/sim-lock.sh" job sh -c 'echo "$RATP_SIM_SLOT" > "$FAKE_SIM_STATE/one-slot"'
expect "by default (one slot), a job waits for the other job even when the CPU is idle" "$(ran one-slot)" "waiting"
rm -rf "$RATP_SIM_LOCK"
finish_background
expect "by default, the job runs on slot 1 once the other job ends" "$(ran one-slot)" "1"

cat > "$state/nested-job.sh" << 'EOF'
"$1" job sh -c 'echo "$RATP_SIM_SLOT" > "$FAKE_SIM_STATE/nested"' &
inner=$!
tries=0
while [ ! -e "$FAKE_SIM_STATE/nested" ] && [ "$tries" -lt 20 ]; do
    sleep 1
    tries=$((tries + 1))
done
kill "$inner" 2> /dev/null || true
wait "$inner" 2> /dev/null || true
test -e "$RATP_SIM_LOCK/pid" && echo held > "$FAKE_SIM_STATE/after-nested"
EOF
"$scripts/sim-lock.sh" job sh "$state/nested-job.sh" "$scripts/sim-lock.sh" > /dev/null 2>&1 || true
expect "a job inside a job that holds the lock (make e2e inside make merge) runs at once" "$(ran nested)" "1"
expect "a job inside a job leaves the lock to the outer job" "$(ran after-nested)" "held"
expect "the outer job frees the lock when it ends" "$(test -e "$RATP_SIM_LOCK" && echo held || true)" ""

hold "$RATP_SIM_LOCK"
in_background env RATP_SIM_HELD_LOCK="$RATP_SIM_LOCK" RATP_SIM_HELD_PID=1 "$scripts/sim-lock.sh" job sh -c 'echo ran > "$FAKE_SIM_STATE/not-nested"'
expect "a job whose parent does not hold the lock waits for it" "$(ran not-nested)" "waiting"
rm -rf "$RATP_SIM_LOCK"
finish_background
expect "that job runs once the lock is free" "$(ran not-nested)" "ran"

mkdir -p "$state/other/ios" "$state/slow-bin"
cp -R "$scripts" "$state/other/ios/scripts"
other_scripts="$state/other/ios/scripts"
cat > "$state/slow-bin/cat" << 'EOF'
#!/bin/sh
case "${1:-}" in
    */udid)
        if mkdir "$FAKE_SIM_STATE/slow-read" 2> /dev/null; then
            tries=0
            until [ -e "$FAKE_SIM_STATE/session-kept" ] || [ "$tries" -ge 20 ]; do
                sleep 1
                tries=$((tries + 1))
            done
        fi
        ;;
esac
exec /bin/cat "$@"
EOF
chmod +x "$state/slow-bin/cat"
echo com.example.trome.dev > "$state/apps.$default"
cat > "$state/open-until-told.sh" << 'EOF'
"$1" boot > /dev/null
tries=0
until [ -e "$FAKE_SIM_STATE/session-may-end" ] || [ "$tries" -ge 20 ]; do
    sleep 1
    tries=$((tries + 1))
done
EOF
"$other_scripts/sim-lock.sh" open sh "$state/open-until-told.sh" "$other_scripts/simulator.sh" &
other_open=$!
wait_for test -e "$RATP_SIM_LOCK/pid"
RATP_SIM_POLL_SECONDS=1 PATH="$state/slow-bin:$PATH" "$scripts/sim-lock.sh" job sh -c '"$1" reset > /dev/null && echo ran > "$FAKE_SIM_STATE/after-session"' sh "$scripts/simulator.sh" > "$state/background.log" 2>&1 &
background=$!
wait_for test -e "$state/slow-read"
touch "$state/session-may-end"
wait "$other_open"
touch "$state/session-kept"
tries=0
until logged "the open Simulator of $state/other" || [ -e "$state/after-session" ] || [ "$tries" -ge 20 ]; do
    sleep 1
    tries=$((tries + 1))
done
expect "a job of another folder that checks the lock while make run ends keeps waiting" "$(ran after-session)" "waiting"
expect "make run keeps its lock after it ends, while a job of another folder waits" "$(cat "$RATP_SIM_LOCK/worktree") $(cat "$RATP_SIM_LOCK/udid")" "$state/other $default"
expect "the waiting job says that make run of the other folder keeps the Simulator" "$(grep -c "the open Simulator of $state/other" "$state/background.log" || true)" "1"
watch_in_background
wait_for_two_watcher_passes
stop_watcher
expect "the watcher of another folder keeps the lock of make run" "$(cat "$RATP_SIM_LOCK/worktree" 2> /dev/null || true)" "$state/other"
expect "the waiting job does not remove the app of make run of the other folder" "$(cat "$state/apps.$default")" "com.example.trome.dev"
"$other_scripts/sim-lock.sh" free
finish_background
expect "the waiting job runs once the other folder runs make simulator-shutdown" "$(ran after-session)" "ran"

hold "$RATP_SIM_LOCK"
echo "$state/other" > "$RATP_SIM_LOCK/worktree"
in_background "$scripts/sim-lock.sh" job true
echo "$default" > "$RATP_SIM_LOCK/udid"
rm "$RATP_SIM_LOCK/pid"
wait_for logged "the open Simulator of $state/other"
expect "a waiting job says again who holds the lock when the job of make run in another folder ends and keeps the Simulator" \
    "$(grep -c "Waiting for the Simulator lock" "$state/background.log") $(grep -cF "a job in $state/other" "$state/background.log") $(grep -cF "the open Simulator of $state/other" "$state/background.log")" "2 1 1"
rm -rf "$RATP_SIM_LOCK"
finish_background

hold "$RATP_SIM_LOCK"
(cd "$scripts/../.." && pwd) > "$RATP_SIM_LOCK/worktree"
in_background "$other_scripts/sim-lock.sh" open sh -c 'echo ran > "$FAKE_SIM_STATE/open-after-job"'
expect "make run in another folder waits while a job holds the lock" "$(ran open-after-job)" "waiting"
rm -rf "$RATP_SIM_LOCK"
finish_background
expect "make run in the other folder runs once the job ends, and keeps the lock" "$(ran open-after-job) $(cat "$RATP_SIM_LOCK/worktree")" "ran $state/other"
"$other_scripts/sim-lock.sh" free
expect "make simulator-shutdown in the other folder frees the lock" "$(test -e "$RATP_SIM_LOCK" && echo held || true)" ""

# The line: the jobs that wait for the Simulator get it in the order in which they asked, a merge goes before them,
# and a job that one merge has passed goes before the next merge. Each job of these tests writes its name to the file
# order when it gets the lock, and keeps the lock while the file hold.<name> exists.
line_dir="$RATP_SIM_LOCK.line"

line_job() {
    name=$1
    shift
    env RATP_SIM_POLL_SECONDS=1 "$@" "$scripts/sim-lock.sh" job sh -c 'echo "$0" >> "$FAKE_SIM_STATE/order"
        tries=0
        while [ -e "$FAKE_SIM_STATE/hold.$0" ] && [ "$tries" -lt 600 ]; do
            sleep 0.1
            tries=$((tries + 1))
        done' "$name" > "$state/line.$name.log" 2>&1 &
    echo $! > "$state/line.$name.pid"
}

line_pid() {
    cat "$state/line.$1.pid"
}

said() {
    grep -qF "$2" "$state/line.$1.log" 2> /dev/null
}

# Starts a job, and waits until it stands in the line.
line_job_waits() {
    line_job "$@"
    wait_for said "$1" "in line"
}

has_run() {
    grep -qx "$1" "$state/order" 2> /dev/null
}

order() {
    paste -s -d ' ' - < "$state/order" 2> /dev/null || true
}

in_line() {
    ls "$line_dir" 2> /dev/null | grep -c '^[0-9]*\.[0-9]*$' || true
}

line_is_empty() {
    [ "$(in_line)" = 0 ]
}

end_line_jobs() {
    for name in "$@"; do
        wait_until_stopped "$(line_pid "$name")"
    done
}

# A stale entry of the line: a key from long ago, so it stands first, and a start time that its PID does not have.
stale_entry() {
    mkdir -p "$line_dir"
    printf '%s\nThu Jan 1 00:00:00 1970\n/gone\n' "$2" > "$line_dir/0000000000000001.$1"
}

: > "$state/order"
hold "$RATP_SIM_LOCK"
line_job_waits first RATP_SIM_POLL_SECONDS=3
line_job_waits second RATP_SIM_POLL_SECONDS=3
line_job_waits third
expect "a job that waits says its place in the line and who holds the lock, in one line, with no word about slots" \
    "$(grep -c "Waiting for the Simulator lock" "$state/line.second.log") $(grep -cF "Waiting for the Simulator lock: 2nd in line, held by a job in /another/worktree (PID $idle_watcher)" "$state/line.second.log") $(grep -c slot "$state/line.second.log" || true)" "1 1 0"
rm -rf "$RATP_SIM_LOCK"
end_line_jobs first second third
expect "three jobs that asked in order get the lock in that order, also when the last one looks at the lock more often" "$(order)" "first second third"
expect "the jobs leave the line when they get the lock" "$(in_line)" "0"

: > "$state/order"
hold "$RATP_SIM_LOCK"
line_job_waits passed
touch "$state/hold.merge_one"
line_job_waits merge_one RATP_SIM_MERGE=1
wait_for said passed "a merge goes first"
expect "a job behind a merge says that a merge goes first, with the folder of that merge" \
    "$(grep -cF "Waiting for the Simulator lock: 2nd in line, a merge goes first ($(cd "$scripts/../.." && pwd)), held by a job in /another/worktree" "$state/line.passed.log")" "1"
rm -rf "$RATP_SIM_LOCK"
wait_for has_run merge_one
line_job_waits merge_two RATP_SIM_MERGE=1
expect "a merge that waits behind a job that the merge before it passed says so" \
    "$(grep -cF "Waiting for the Simulator lock: 2nd in line, held by a job (merge) in" "$state/line.merge_two.log")" "1"
rm -f "$state/hold.merge_one"
end_line_jobs merge_one passed merge_two
expect "a merge goes before a job that asked first, and that job, once passed, goes before the next merge" "$(order)" "merge_one passed merge_two"

: > "$state/order"
hold "$RATP_SIM_LOCK"
line_job_waits after_passes
line_job_waits merge_three RATP_SIM_MERGE=1
rm -rf "$RATP_SIM_LOCK"
end_line_jobs after_passes merge_three
expect "a job that no merge has passed yet lets the next merge go first, whatever merges passed other jobs before" "$(order)" "merge_three after_passes"

: > "$state/order"
line_job merge_alone RATP_SIM_MERGE=1
end_line_jobs merge_alone
expect "a merge that finds the lock free and no job in line takes it at once" "$(grep -c "Waiting" "$state/line.merge_alone.log" || true) $(test -e "$RATP_SIM_LOCK" && echo held || echo free)" "0 free"

: > "$state/order"
hold "$RATP_SIM_LOCK"
line_job_waits killed
line_job_waits after_killed
kill -KILL "$(line_pid killed)"
{ wait "$(line_pid killed)"; } 2> /dev/null || true
rm -rf "$RATP_SIM_LOCK"
end_line_jobs after_killed
expect "a waiter that was killed, so that it could not leave the line, does not block the next one, and leaves the line" "$(order) $(in_line)" "after_killed 0"

: > "$state/order"
hold "$RATP_SIM_LOCK"
line_job_waits terminated
kill -TERM "$(line_pid terminated)"
wait_until_stopped "$(line_pid terminated)"
expect "a waiter that is stopped, or loses its terminal, leaves the line at once" "$(in_line)" "0"
rm -rf "$RATP_SIM_LOCK"

# A suspended waiter (Ctrl-Z) keeps its place, but the others go while it is suspended.
: > "$state/order"
hold "$RATP_SIM_LOCK"
line_job_waits suspended
line_job_waits not_suspended
kill -STOP "$(line_pid suspended)"
rm -rf "$RATP_SIM_LOCK"
wait_for has_run not_suspended
kill -CONT "$(line_pid suspended)"
end_line_jobs not_suspended suspended
expect "a suspended waiter lets the next one go, and gets the lock once it runs again" "$(order) $(in_line)" "not_suspended suspended 0"

# Stale entries, also with a PID that the system gave again: to a live sim-lock.sh, or to the job that reads the line.
stale_entry "$idle_watcher" merge
line_job after_reused_merge
end_line_jobs after_reused_merge
expect "a job does not wait for the stale entry of a stopped merge whose PID is now another sim-lock.sh, and removes it" \
    "$(cat "$state/line.after_reused_merge.log")$(in_line)" "0"
sh -c 'exit 0' &
dead=$!
wait "$dead"
: > "$state/order"
stale_entry "$dead" job
line_job after_dead
end_line_jobs after_dead
expect "a job does not wait for the stale entry of a waiter that has ended, and removes it" "$(cat "$state/line.after_dead.log")$(in_line)" "0"

: > "$state/order"
env RATP_SIM_POLL_SECONDS=1 sh -c 'mkdir -p "$1"; printf "job\nThu Jan 1 00:00:00 1970\n/gone\n" > "$1/0000000000000001.$$"
    exec "$2/sim-lock.sh" job sh -c "echo own_pid >> \"\$FAKE_SIM_STATE/order\""' sh "$line_dir" "$scripts" > "$state/line.own_pid.log" 2>&1 &
echo $! > "$state/line.own_pid.pid"
wait_until_stopped "$(line_pid own_pid)"
expect "a job does not wait for a stale entry with the PID of its own sim-lock.sh, and removes it" "$(order) $(in_line)" "own_pid 0"

export RATP_SIM_SLOTS=2
hold "$RATP_SIM_LOCK"
echo com.example.trome.dev > "$state/apps.$default"
"$scripts/sim-lock.sh" job sh -c 'echo "$RATP_SIM_SLOT" > "$FAKE_SIM_STATE/slot" && "$1" reset && "$1" with-destination echo > "$FAKE_SIM_STATE/destination"' \
    sh "$scripts/simulator.sh" > /dev/null
second=$(RATP_SIM_SLOT=2 "$scripts/simulator.sh" find)
expect "a job runs on slot 2 while another job holds slot 1" "$(ran slot)" "2"
expect "the job on slot 2 boots RATP-Shared-2 and keeps RATP-Shared booted" "$(booted)" "RATP-Shared RATP-Shared-2 "
expect "RATP-Shared-2 is an iPhone 17, like RATP-Shared" "$(cat "$state/type.$second")" "com.apple.CoreSimulator.SimDeviceType.iPhone-17"
expect "the job on slot 2 runs its tests on RATP-Shared-2" "$(ran destination)" "-destination platform=iOS Simulator,id=$second"
expect "the job on slot 2 does not remove the app of the job on slot 1" "$(cat "$state/apps.$default")" "com.example.trome.dev"
expect "the job on slot 2 frees its lock and leaves the lock of slot 1 to its holder" "$(test -e "$RATP_SIM_LOCK.2" && echo held || true) $(cat "$RATP_SIM_LOCK/pid")" " $idle_watcher"

in_background env FAKE_CPU_IDLE=10 "$scripts/sim-lock.sh" job sh -c 'echo "$RATP_SIM_SLOT" > "$FAKE_SIM_STATE/cpu-slot"'
expect "a job does not run next to another one when the CPU is less than 25% idle" "$(ran cpu-slot)" "waiting"
expect "a job says that it waits for the CPU" "$(grep -c "the CPU is only 10% idle" "$state/background.log" || true)" "1"
rm -rf "$RATP_SIM_LOCK"
finish_background
expect "the job runs on slot 1 once the other job ends" "$(ran cpu-slot)" "1"

hold "$RATP_SIM_LOCK"
hold "$RATP_SIM_LOCK.2"
in_background "$scripts/sim-lock.sh" job sh -c 'echo "$RATP_SIM_SLOT" > "$FAKE_SIM_STATE/busy-slot"'
expect "a third job waits while both slots are busy" "$(ran busy-slot)" "waiting"
expect "a third job says that both slots are busy" "$(grep -c "every Simulator slot is busy" "$state/background.log" || true)" "1"
rm -rf "$RATP_SIM_LOCK.2"
finish_background
expect "the third job runs on slot 2 once it is free" "$(ran busy-slot)" "2"
rm -rf "$RATP_SIM_LOCK"

hold "$RATP_SIM_LOCK"
small_open
second_small=$(RATP_SIM_SLOT=2 RATP_SIM_SIZE=small "$scripts/simulator.sh" find)
expect "make run SMALL=1 next to a job on slot 1 shuts down RATP-Shared-2 and keeps RATP-Shared booted" "$(booted)" "RATP-Shared RATP-Shared-Small-2 "
expect "make simulator prints the Simulator that make run of this folder uses" "$("$scripts/sim-lock.sh" udid)" "$second_small"
"$scripts/sim-lock.sh" free
expect "make simulator-shutdown on slot 2 keeps the small Simulator of slot 2 booted" "$(booted)" "RATP-Shared RATP-Shared-Small-2 "
expect "make simulator-shutdown on slot 2 frees slot 2 only" "$(test -e "$RATP_SIM_LOCK.2" && echo held || true) $(cat "$RATP_SIM_LOCK/pid")" " $idle_watcher"
rm -rf "$RATP_SIM_LOCK"
expect "make simulator prints the ID of RATP-Shared when this folder has no open Simulator" "$("$scripts/sim-lock.sh" udid)" "$default"

hold "$RATP_SIM_LOCK.2"
in_background "$scripts/sim-lock.sh" all sh -c 'test -d "$RATP_SIM_LOCK" && test -d "$RATP_SIM_LOCK.2" && echo both > "$FAKE_SIM_STATE/all"'
expect "make simulator-delete waits for the jobs of every slot" "$(ran all)" "waiting"
rm -rf "$RATP_SIM_LOCK.2"
finish_background
expect "make simulator-delete runs with the locks of every slot" "$(ran all)" "both"
expect "make simulator-delete frees the locks of every slot" "$(ls -d "$RATP_SIM_LOCK" "$RATP_SIM_LOCK.2" 2> /dev/null || true)" ""

RATP_SIM_SLOT=2 "$scripts/simulator.sh" boot > /dev/null
touch -t 202001010000 "$RATP_SIM_LOCK.last" "$RATP_SIM_LOCK.2.last"
RATP_SIM_IDLE_MINUTES=1 "$scripts/sim-lock.sh" watch
pretend_a_watcher_runs
expect "the idle watcher shuts down the shared Simulators of every slot" "$(booted)" ""

echo "RATP-old-folder-abc Shutdown" > "$state/device.$old"
"$scripts/simulator.sh" delete-old > /dev/null
expect "make simulator-delete-old keeps the small Simulator" "$(test -e "$state/device.$small" && echo kept || true)" "kept"
expect "make simulator-delete-old keeps the Simulators of slot 2" "$(test -e "$state/device.$second" && test -e "$state/device.$second_small" && echo kept || true)" "kept"
expect "make simulator-delete-old deletes an old Simulator" "$(test -e "$state/device.$old" && echo kept || true)" ""

"$scripts/simulator.sh" delete > /dev/null
expect "make simulator-delete deletes the shared Simulators of every slot" "$(xcrun simctl list devices | grep -c RATP-Shared || true)" "0"

[ "$failures" -eq 0 ]
