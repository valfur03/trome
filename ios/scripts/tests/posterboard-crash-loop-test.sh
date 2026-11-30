#!/bin/sh
# Tests what the Simulator scripts do when PosterBoard, the iOS process of the wallpapers, crashes at each start, with a fake
# xcrun, a fake wallpaper store and fake crash reports (no Simulator).
# Each of its crashes opens a dialog on the Mac: a job must not boot such a Simulator, and the watcher must shut one down.
set -eu
tests=$(cd "$(dirname "$0")" && pwd)
scripts=$(cd "$tests/.." && pwd)
state=$(mktemp -d)
udid=11111111-1111-1111-1111-111111111111
other=33333333-3333-3333-3333-333333333333
failures=0
export FAKE_SIM_STATE="$state" PATH="$tests/bin:$PATH" RATP_SIM_LOCK="$state/lock" TROME_LOGS="$state/logs" \
    TROME_CHECK_LEDGER="$state/factory-checks.jsonl" TROME_SIM_DEVICES="$state/devices" TROME_CRASH_REPORTS="$state/reports"
unset RATP_SIM_SIZE RATP_SIM_SLOT RATP_SIM_SLOTS RATP_SIM_HELD_LOCK RATP_SIM_HELD_PID || true
holder=
watcher=

cleanup() {
    kill ${watcher:-} ${holder:-} 2> /dev/null || true
    wait 2> /dev/null || true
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

configurations="$state/devices/$udid/data/Library/Application Support/PRBPosterExtensionDataStore/61/Extensions/com.apple.ClockPoster.ClockPosterExtension/configurations"

# A wallpaper store written at 16:00, with one wallpaper that has its descriptor identifier and one that has it or not.
make_store() {
    rm -rf "$state/devices/$udid/data" "$state/reports"
    mkdir -p "$configurations/HEALTHY/versions" "$configurations/CLOCK/versions" "$state/reports"
    touch "${configurations%/Extensions/*}/PBFPosterExtensionDataStoreSQLiteDatabase.sqlite3"
    echo clock > "$configurations/HEALTHY/com.apple.posterkit.provider.descriptor.identifier"
    if [ "$1" = has-descriptor ]; then
        echo clock > "$configurations/CLOCK/com.apple.posterkit.provider.descriptor.identifier"
    fi
    echo PRPosterRoleAmbient > "$configurations/CLOCK/com.apple.posterkit.role.identifier"
    touch -t 202611301600 "$configurations/HEALTHY" "$configurations/CLOCK"
}

# A crash report of PosterBoard of a Simulator, written at a time, in the format of the reports of macOS.
crash_report() {
    report="$state/reports/PosterBoard-$2.ips"
    printf '{"app_name":"PosterBoard"}\n{"coalitionName":"com.apple.CoreSimulator.SimDevice.%s"}\n' "$1" > "$report"
    touch -t "$2" "$report"
}

crash_loop() {
    "$scripts/wallpaper.sh" crash-loop "$udid" 2> /dev/null && return 0
    echo none
}

make_store no-descriptor
expect "a wallpaper with no descriptor and no crash of PosterBoard is no crash loop: iOS may be writing it" "$(crash_loop)" "none"
crash_report "$other" 202611301610
expect "a crash of PosterBoard of another Simulator is no crash loop of this one" "$(crash_loop)" "none"
crash_report "$udid" 202611301550
expect "a crash of PosterBoard before the wallpaper lost its descriptor is no crash loop" "$(crash_loop)" "none"
crash_report "$udid" 202611301606
expect "a crash of PosterBoard after a wallpaper lost its descriptor is a crash loop, named with that wallpaper" "$(crash_loop)" \
    "its wallpaper CLOCK (com.apple.ClockPoster.ClockPosterExtension) has no descriptor, and PosterBoard crashed after it was written (PosterBoard-202611301606.ips)"
make_store has-descriptor
crash_report "$udid" 202611301606
expect "a crash of PosterBoard with every descriptor in the store is no crash loop" "$(crash_loop)" "none"

# A job boots the Simulator: a PosterBoard that crashes at each start makes it erase the Simulator first.
echo "RATP-Shared Booted" > "$state/device.$udid"
mkdir -p "$state/logs"
echo "2026-11-30 16:00:00" > "$state/logs/wallpaper-update-read.$udid.overnight"
"$scripts/simulator.sh" boot > /dev/null 2> "$state/boot.err"
expect "a job does not erase a Simulator whose PosterBoard does not crash at each start" "$(cat "$state/erased" 2> /dev/null || true)" ""
make_store no-descriptor
crash_report "$udid" 202611301606
booted=$("$scripts/simulator.sh" boot 2> "$state/boot.err")
expect "a job erases the Simulator whose PosterBoard crashes at each start, then boots it" \
    "$booted $(cat "$state/erased" 2> /dev/null) $(cut -d ' ' -f 2 "$state/device.$udid")" "$udid $udid Booted"
expect "the erase removes the broken wallpaper store" "$(test -e "$configurations" && echo kept || echo removed)" "removed"
expect "the erase says why, and how to set the wallpaper of the pictures again" \
    "$(grep -c 'PosterBoard of the Simulator crashes at each start: its wallpaper CLOCK.*make simulator-wallpaper' "$state/boot.err")" "1"
expect "the erase is kept in a log" "$(grep -c "Simulator $udid: PosterBoard of the Simulator crashes" "$state/logs/posterboard-erase.log")" "1"
expect "the erase forgets the saved reads of the old log of iOS" "$(ls "$state/logs" | grep -c wallpaper-update-read || true)" "0"

# While a job holds the lock, the watcher shuts down a Simulator whose PosterBoard starts to crash at each start.
make_store no-descriptor
crash_report "$udid" 202611301606
echo "RATP-Shared Booted" > "$state/device.$udid"
sleep 600 &
holder=$!
mkdir "$RATP_SIM_LOCK"
echo "$holder" > "$RATP_SIM_LOCK/pid"
echo /another/worktree > "$RATP_SIM_LOCK/worktree"
RATP_SIM_WATCH_SECONDS=1 "$scripts/sim-lock.sh" watch > /dev/null 2>&1 &
watcher=$!
tries=0
until [ "$(cut -d ' ' -f 2 "$state/device.$udid")" = Shutdown ] || [ "$tries" -ge 20 ]; do
    sleep 1
    tries=$((tries + 1))
done
expect "during a job, the watcher shuts down the Simulator whose PosterBoard crashes at each start" \
    "$(cut -d ' ' -f 2 "$state/device.$udid")" "Shutdown"
expect "the watcher keeps why in the log" "$(grep -c "Simulator $udid: shut down by the watcher, as PosterBoard crashes at each start: its wallpaper CLOCK" "$state/logs/posterboard-erase.log")" "1"
expect "the watcher does not erase the Simulator in the middle of a job" "$(test -e "$configurations" && echo kept || echo removed)" "kept"

[ "$failures" -eq 0 ]
