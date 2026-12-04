#!/bin/sh
set -eu

scripts=$(cd "$(dirname "$0")" && pwd)
shared_name_pattern='RATP-Shared(-Small)?(-[0-9]+)?'
springboard_wait_seconds=${TROME_SPRINGBOARD_WAIT_SECONDS:-60}
widget_host_wait_seconds=${TROME_WIDGET_HOST_WAIT_SECONDS:-240}
widget_host_log_seconds=60
wallpaper_update_wait_seconds=${TROME_WALLPAPER_UPDATE_WAIT_SECONDS:-600}
wallpaper_prewarm_held_seconds=${TROME_WALLPAPER_PREWARM_HELD_SECONDS:-}
wallpaper_update_run_seconds=600
wallpaper_update_submit_seconds=300
wallpaper_update_task_prefix=com.apple.springboard.posterboardupdate.
wallpaper_update_task_of_each_start=prewarm
springboard_start_message='Bootstrapping osservice<com.apple.SpringBoard>'
trome_logs=${TROME_LOGS:-$HOME/Library/Logs/TROME}
wallpaper_update_gave_up=$trome_logs/wallpaper-update-gave-up
notification_reset_log=$trome_logs/notification-reset.log
poster_store_log=$trome_logs/posterboard-erase.log
wallpaper_update_log_overlap_seconds=600
slot=${RATP_SIM_SLOT:-1}

case "$slot" in
    "" | *[!0-9]* | 0)
        echo "Unknown RATP_SIM_SLOT: $slot (use 1, 2, ...)" >&2
        exit 1
        ;;
    1) suffix= ;;
    *) suffix="-$slot" ;;
esac
default_name="RATP-Shared$suffix"
small_name="RATP-Shared-Small$suffix"
slot_names="$default_name $small_name"

case "${RATP_SIM_LANGUAGE:-en}" in
    en)
        language=en
        locale=en_US
        ;;
    fr)
        language=fr
        locale=fr_FR
        ;;
    *)
        echo "Unknown RATP_SIM_LANGUAGE: $RATP_SIM_LANGUAGE (use 'en' or 'fr')" >&2
        exit 1
        ;;
esac

case "${RATP_SIM_SIZE:-}" in
    "")
        name=$default_name
        device_type=com.apple.CoreSimulator.SimDeviceType.iPhone-17
        ;;
    small)
        name=$small_name
        device_type=com.apple.CoreSimulator.SimDeviceType.iPhone-SE-3rd-generation
        ;;
    *)
        echo "Unknown RATP_SIM_SIZE: $RATP_SIM_SIZE (use 'small', or leave it empty)" >&2
        exit 1
        ;;
esac

udid_of() {
    xcrun simctl list devices available \
        | grep -F "    $1 (" \
        | head -n 1 \
        | sed -E 's/.*\(([0-9A-F-]{36})\).*/\1/'
}

find_udid() {
    udid_of "$name"
}

is_shared_name() {
    printf '%s\n' "$1" | grep -Eqx "$shared_name_pattern"
}

booted_shared_udids() {
    booted=$(xcrun simctl list devices booted) || return 1
    for shared_name in $slot_names; do
        printf '%s\n' "$booted" \
            | grep -F "    $shared_name (" \
            | sed -E 's/.*\(([0-9A-F-]{36})\).*/\1/'
    done
}

shut_down_other_shared() {
    others=$(booted_shared_udids) || return 1
    for other in $others; do
        if [ "$other" != "$1" ] && ! xcrun simctl shutdown "$other" 2> /dev/null && is_booted "$other"; then
            echo "Could not shut down the other shared Simulator of slot $slot ($other), so this job does not boot a second one in its slot" >&2
            return 1
        fi
    done
}

# simctl picks the newest runtime that runs the device type: the newest runtime of the Mac may run only one new
# device (an image of GitHub's Mac has an iOS 27.1 for the iPhone Duo only), and it refuses an iPhone 17 there.
create_device() {
    if ! xcrun simctl create "$name" "$device_type"; then
        echo "No iOS Simulator runtime runs $device_type. Run: xcodebuild -downloadPlatform iOS" >&2
        exit 1
    fi
}

device_udid() {
    udid=$(find_udid)
    if [ -z "$udid" ]; then
        udid=$(create_device)
    fi
    echo "$udid"
}

# The runtime of the shared Simulator, as 'iOS 27.0 (27.0 - 24A434)': the heading of its group in the list of devices,
# with the version and build of that runtime when the list of runtimes has it.
runtime_of() {
    heading=$(xcrun simctl list devices \
        | awk -v udid="($1)" '/^-- .* --$/ { heading = substr($0, 4, length($0) - 6) } index($0, udid) { print heading; exit }')
    runtime=$(xcrun simctl list runtimes available | grep -F "$heading (" | head -n 1 | sed -E 's/ - com\.apple.*//')
    echo "${runtime:-$heading}"
}

# A wallpaper store that makes PosterBoard crash at each start stays broken across boots, and each crash opens a dialog on
# the Mac (wallpaper.sh, crash_loop). Erasing the Simulator is the fix that Apple's tools support; the wallpaper of the
# pictures goes with it, and the saved reads of the log of iOS no longer match the new log.
erase_if_posterboard_crashes() {
    reason=$("$scripts/wallpaper.sh" crash-loop "$1") || return 0
    message="PosterBoard of the Simulator crashes at each start: $reason. Erasing the Simulator; make simulator-wallpaper sets the wallpaper of the pictures again"
    echo "$message" >&2
    mkdir -p "$trome_logs"
    printf '%s Simulator %s: %s\n' "$(date '+%Y-%m-%d %H:%M:%S')" "$1" "$message" >> "$poster_store_log"
    xcrun simctl shutdown "$1" 2> /dev/null || true
    xcrun simctl erase "$1" >&2
    rm -f "$trome_logs/wallpaper-update-read.$1".*
}

boot_device() {
    udid=$(device_udid)
    shut_down_other_shared "$udid" || exit 1
    erase_if_posterboard_crashes "$udid"
    xcrun simctl bootstatus "$udid" -b > /dev/null
    echo "$udid"
}

# The apps of the builds of this repo: the Debug app and its test hosts, the apps of the old name, and the Release app
# of make run RELEASE=1, which has the App Store bundle ID of project.yml.
installed_apps() {
    xcrun simctl listapps "$1" \
        | sed -n -E 's/^ *CFBundleIdentifier = "?([^";]*\.(trome\.dev(\.render-check-host)?|RATPActivity[A-Za-z]*(\.xctrunner)?)|io\.github\.valfur03\.trome)"?;$/\1/p'
}

left_preference_domains() {
    xcrun simctl spawn "$1" defaults domains \
        | tr ',' '\n' \
        | sed -n -E 's/^ *([^ ]*\.(trome\.dev[a-z.-]*|RATPActivity[A-Za-z.]*)|io\.github\.valfur03\.trome(\.[a-z.]+)?) *$/\1/p'
}

uninstall_apps() {
    for installed_app in $(installed_apps "$1"); do
        xcrun simctl uninstall "$1" "$installed_app"
    done
    for domain in $(left_preference_domains "$1"); do
        xcrun simctl spawn "$1" defaults delete "$domain" 2> /dev/null || true
    done
}

is_booted() {
    xcrun simctl list devices booted | grep -qF "($1)"
}

springboard_is_ready() {
    xcrun simctl spawn "$1" launchctl print user/foreground/com.apple.SpringBoard 2> /dev/null \
        | awk '/"com\.apple\.springboard\.services" = \{/ { found = 1 } found && /active = / { exit !($3 == 1) } END { if (!found) exit 1 }'
}

wait_for_springboard() {
    tries=0
    until springboard_is_ready "$1"; do
        tries=$((tries + 1))
        if [ "$tries" -ge "$springboard_wait_seconds" ]; then
            echo "SpringBoard did not say it is ready after $springboard_wait_seconds s; going on" >&2
            return 0
        fi
        sleep 1
    done
}

# Prints busy while chronod starts, or while its task queue has tasks that wait or tasks that run. Why not only the
# tasks that wait: after a cold boot, chronod can wait for iOS for seconds before it queues any task, or run a few tasks
# with none waiting, then queue the rest of its boot work 20 s later; a job that starts in such a lull meets the busy
# queue at once.
widget_host_state() {
    xcrun simctl spawn "$1" log show --style compact --last "${widget_host_log_seconds}s" \
        --predicate 'process == "chronod" AND (category == "taskservice" OR (category == "keepalive" AND eventMessage CONTAINS "com.apple.chrono.startup"))' 2> /dev/null \
        | awk '
            /Added: com\.apple\.chrono\.startup/ { starting = 1 }
            /Removed: com\.apple\.chrono\.startup/ { starting = 0 }
            match($0, /\[[0-9A-F]+\]: task session started/) { running[substr($0, RSTART, 10)] = 1 }
            match($0, /\[[0-9A-F]+\]: task session completed/) { delete running[substr($0, RSTART, 10)] }
            /No tasks pending/ || /pendingTasks\.count = 0([^0-9]|$)/ { state = "idle"; next }
            /No available queue to process pending tasks/ || /all extensions are busy/ || /pendingTasks\.count = [1-9]/ { state = "busy" }
            END {
                for (session in running) state = "busy"
                if (starting) state = "busy"
                print (state == "busy" ? "busy" : "idle")
            }
        '
}

# After some cold boots, the widget host of the Simulator (chronod, the iOS service that draws widgets and
# Live Activities) first works through a queue of tasks for all the system widgets, for minutes on a busy Mac.
# Until it reads the widget of the new install, at the end of that queue, a Live Activity that the app starts
# shows nowhere, and the first test of a run that looks for one fails. So the jobs wait until its log says that
# it has started and its queue is empty. A newer iOS may change these log messages: then the jobs no longer wait.
wait_for_widget_host() {
    deadline=$(($(date +%s) + widget_host_wait_seconds))
    waited=
    while [ "$(widget_host_state "$1")" = busy ]; do
        if [ -z "$waited" ]; then
            echo "Waiting for the widget host of the Simulator (chronod) to finish the work queued at boot" >&2
            waited=yes
        fi
        if [ "$(date +%s)" -ge "$deadline" ]; then
            echo "The widget host of the Simulator (chronod) still had work queued after $widget_host_wait_seconds s; going on" >&2
            return 0
        fi
        sleep 2
    done
}

# Prints the state of an update of the wallpapers of iOS from the lines of the scheduler of iOS (dasd), in the log that
# the rest of the arguments choose (all of it, or --last <time>): "started <time>", "submitted <date from which it is
# due>", or nothing once it completed. For the task that SpringBoard submits at each of its starts, a start of
# SpringBoard with no task submitted or running prints "expected <time of the start>". A start of SpringBoard while
# a task is submitted or running keeps that task: the new SpringBoard's own submission then fails ("already
# submitted"), so dasd logs no new submission, and runs the first one later (2026-11-07: submitted at 13:53:01 after
# a cold boot, SpringBoard restarted by the job at 13:53:20, run from 14:01:06 to 14:03:17, in the middle of the tests).
# The whole log is read only once per Simulator: the read saves its time and its result in TROME_LOGS, and the next
# read starts from that result and reads only the log since that time. Why: the whole log grows each day, and its read
# took 78 s at each job on a busy Mac (2026-11-02), against a few seconds for the last hour. The next read starts 10
# minutes before the saved time, for a line that reaches the log a little after its time; a line read twice gives the
# same result, as each line replaces the result of the lines before it. A failed read saves nothing.
last_wallpaper_update_line() {
    udid=$1
    task=$wallpaper_update_task_prefix$2
    predicate="process == \"dasd\" AND eventMessage CONTAINS \"$task\""
    after_start=
    if [ "$2" = "$wallpaper_update_task_of_each_start" ]; then
        predicate="($predicate) OR (process == \"SpringBoard\" AND eventMessage BEGINSWITH \"$springboard_start_message\")"
        after_start=yes
    fi
    saved=
    seed=
    if [ $# -eq 2 ]; then
        saved=$trome_logs/wallpaper-update-read.$udid.$2
        read_at=$(date '+%Y-%m-%d %H:%M:%S')
    fi
    shift 2
    if [ -n "$saved" ] && [ -r "$saved" ] \
        && since=$(date -j -v-"$wallpaper_update_log_overlap_seconds"S -f '%Y-%m-%d %H:%M:%S' "$(sed -n 1p "$saved")" '+%Y-%m-%d %H:%M:%S' 2> /dev/null); then
        seed=$(sed -n 2p "$saved")
        set -- --start "$since"
    fi
    if lines=$(xcrun simctl spawn "$udid" log show --style compact "$@" --predicate "$predicate" 2> /dev/null); then
        read_ok=yes
    else
        read_ok=
    fi
    last=$(printf '%s\n' "$lines" \
        | awk -v seed="$seed" -v task="$task" -v after_start="$after_start" -v start="$springboard_start_message" '
            BEGIN {
                if (seed ~ /^started /) running = substr(seed, 9)
                if (seed ~ /^submitted /) submitted = substr(seed, 11)
                if (seed ~ /^expected /) expected = substr(seed, 10)
            }
            after_start && index($0, " SpringBoard[") && index($0, start) && running == "" && submitted == "" {
                expected = substr($1 " " $2, 1, 19)
            }
            index($0, "SUBMITTED " task ":") && match($0, / \([A-Z][a-z][a-z] [A-Z][a-z][a-z] +[0-9]+ [0-9:]+ [0-9]+ - /) {
                submitted = substr($0, RSTART + 2, RLENGTH - 5)
                gsub(/ +/, " ", submitted)
                expected = ""
            }
            index($0, "STARTED <_DASActivity: \"" task ":") { running = substr($1 " " $2, 1, 19); submitted = ""; expected = "" }
            index($0, "COMPLETED <_DASActivity: \"" task ":") { running = ""; submitted = ""; expected = "" }
            END {
                if (running != "") print "started " running
                else if (submitted != "") print "submitted " submitted
                else if (expected != "") print "expected " expected
                else print ""
            }
        ')
    if [ -n "$saved" ] && [ -n "$read_ok" ]; then
        mkdir -p "$trome_logs" && printf '%s\n%s\n' "$read_at" "$last" > "$saved.new" && mv "$saved.new" "$saved"
    fi
    echo "$last"
}

# Prints due from <date>, running, not submitted yet, or idle for an update of the wallpapers of iOS. A start with no
# end logged for 10 minutes is idle: the run of the daily update once logged no end. A start of SpringBoard with no
# submission after 5 minutes is idle: a newer iOS may no longer submit it.
wallpaper_update_state() {
    last=$(last_wallpaper_update_line "$@")
    case $last in
        "submitted "*)
            due=$(LC_ALL=C date -j -f '%a %b %d %H:%M:%S %Y' "${last#submitted }" +%s 2> /dev/null) || due=
            if [ -n "$due" ] && [ "$due" -le "$(date +%s)" ]; then echo "due from ${last#submitted }"; else echo idle; fi
            ;;
        "started "*)
            started_at=$(date -j -f '%Y-%m-%d %H:%M:%S' "${last#started }" +%s 2> /dev/null) || started_at=0
            if [ $(($(date +%s) - started_at)) -lt "$wallpaper_update_run_seconds" ]; then echo running; else echo idle; fi
            ;;
        "expected "*)
            started_at=$(date -j -f '%Y-%m-%d %H:%M:%S' "${last#expected }" +%s 2> /dev/null) || started_at=0
            if [ $(($(date +%s) - started_at)) -lt "$wallpaper_update_submit_seconds" ]; then
                echo "not submitted yet since SpringBoard started at ${last#expected }"
            else
                echo idle
            fi
            ;;
        *) echo idle ;;
    esac
}

# SpringBoard asks the scheduler of iOS to update the wallpapers of the lock screen, in two background tasks that iOS
# marks as heavy on CPU, memory, disk and GPU: PosterBoard then runs its wallpaper extensions at once.
# - The prewarm: SpringBoard submits it at each of its starts, so at each job, due at once. Most often it is submitted
#   and run within 20 s. After a cold boot, SpringBoard submits it up to 3 minutes after its start, and iOS can hold it
#   back for minutes more, then run it in the middle of the tests (2026-11-01: 6 minutes after a cold boot, at a Mac
#   load of 112; 2026-11-02: 1 minute after its submission, while the first Live Activity of the tests should show).
#   So a start of SpringBoard with no submission after it waits too, and a start while one is submitted or runs keeps
#   waiting for that one (see last_wallpaper_update_line). Its last submission is minutes old: a short log is enough.
#   The jobs read it once more just before their tests, for one submitted during their other waits.
# - The daily update: SpringBoard submits it only at a boot of the Simulator, and after each run with the time from
#   which it is next due; it ran for 2 minutes with about 15 extensions, and took the Mac to a load of 215
#   (2026-10-17). Its last submission can be days old, so its whole log is read, once per Simulator (see
#   last_wallpaper_update_line).
# The widget host of the Simulator then stopped each draw of the Live Activity at its watchdog, then gave up, and a
# test that looked for the Live Activity failed. So, when a task is due or runs, the jobs wait until iOS has run it.
# A newer iOS may change these log messages: then the jobs no longer wait.
wait_for_wallpaper_update() {
    wait_for_wallpaper_prewarm "$1"
    wait_for_wallpaper_task "$1" overnight "the daily update of the wallpapers of iOS"
}

# Only the prewarm: after a restart of SpringBoard in a job that has already waited for both tasks.
wait_for_wallpaper_prewarm() {
    wait_for_wallpaper_task "$1" prewarm "the wallpaper prewarm of iOS" --last 30m
}

# A job that waited the whole limit for a due update writes it down, so the next jobs do not wait again for the same
# update: iOS once ran the daily one 31 minutes after it was due, and a newer iOS may never run it on an idle Simulator.
# The limit never cuts a task that runs: it ends within minutes (2.2 minutes on 2026-11-07, after iOS held it back for
# 8 minutes), a test next to it fails, and the state turns idle 10 minutes after its start anyway.
# A job whose tests run once more after an update that they failed next to (make e2e sets
# TROME_WALLPAPER_PREWARM_HELD_SECONDS) does not wait for a prewarm that iOS holds back: one due for that many seconds
# with no start. iOS started 28 of 32 prewarms within 3 s of their due time (2026-11-19 to 2026-11-29), but after a
# cold boot it gave both of its slots for heavy tasks to Spotlight and held one for 11.5 minutes (2026-11-29: due
# 16:01:19, run at 16:12:52 for 1 s, in the middle of the tests, which passed): the job waited its whole limit with the
# Simulator lock held, and the prewarm still ran in its tests. A rerun of a failed test costs less than that wait.
# The other jobs (the pictures, the film) have no rerun, so they still wait up to the limit.
wait_for_wallpaper_task() {
    udid=$1
    task=$2
    label=$3
    shift 3
    started=$(date +%s)
    waited=
    past_limit=
    while state=$(wallpaper_update_state "$udid" "$task" "$@") && [ "$state" != idle ]; do
        if [ "$udid $task $state" = "$(cat "$wallpaper_update_gave_up" 2> /dev/null)" ]; then
            echo "A job already waited $wallpaper_update_wait_seconds s for $label ($state); going on" >&2
            return 0
        fi
        if [ -n "$wallpaper_prewarm_held_seconds" ] && [ "$task" = "$wallpaper_update_task_of_each_start" ] \
            && [ "$state" != "${state#due from }" ] \
            && due=$(LC_ALL=C date -j -f '%a %b %d %H:%M:%S %Y' "${state#due from }" +%s 2> /dev/null) \
            && [ $(($(date +%s) - due)) -ge "$wallpaper_prewarm_held_seconds" ]; then
            echo "iOS holds back $label ($state); going on, as a test that fails next to it runs once more" >&2
            return 0
        fi
        if [ -z "$waited" ]; then
            echo "Waiting for $label ($state), which keeps the Mac busy" >&2
            waited=yes
        fi
        if [ "$state" = running ] && [ "$(date +%s)" -ge $((started + wallpaper_update_wait_seconds)) ]; then
            if [ -z "$past_limit" ]; then
                echo "Waited $wallpaper_update_wait_seconds s for $label, still running; waiting for its end" >&2
                past_limit=yes
            fi
        elif [ "$(date +%s)" -ge $((started + wallpaper_update_wait_seconds)) ]; then
            echo "Waited $wallpaper_update_wait_seconds s for $label, still $state; going on" >&2
            case $state in
                due*) mkdir -p "${wallpaper_update_gave_up%/*}" && echo "$udid $task $state" > "$wallpaper_update_gave_up" ;;
            esac
            return 0
        fi
        sleep 5
    done
    if [ -n "$waited" ]; then
        echo "Waited $(($(date +%s) - started)) s for $label, which has ended" >&2
    fi
}

set_language() {
    xcrun simctl spawn "$1" defaults write -g AppleLanguages -array "$language"
    xcrun simctl spawn "$1" defaults write -g AppleLocale -string "$locale"
    xcrun simctl spawn "$1" defaults write -g AppleMetricUnits -bool true
    xcrun simctl spawn "$1" defaults write -g AppleMeasurementUnits -string Centimeters
    for clock_override in AppleICUForce24HourTime AppleICUForce12HourTime; do
        xcrun simctl spawn "$1" defaults delete -g "$clock_override" 2> /dev/null || true
    done
    # The lock screen draws the time of 'simctl status_bar override' only with a 12-hour clock:
    # with a 24-hour clock (French), it shows the real time, so a picture would change at each run.
    if [ "${TROME_SIM_CLOCK:-}" = 12 ]; then
        xcrun simctl spawn "$1" defaults write -g AppleICUForce12HourTime -bool true
    fi
}

# A restart of SpringBoard can leave the process that draws the Live Activities (a renderer of chronod) running,
# when no Live Activity shows. The new SpringBoard then shows the next Live Activities through that old renderer,
# but XCTest cannot read them: the Live Activity holds only a RemotePlaceholder, and XCTest logs
# kAXErrorServerNotFound, so a test finds none of its texts. So stop the renderer just before each restart of
# SpringBoard: the new SpringBoard starts a new one when it needs it. Never stop it after the restart: when a
# Live Activity shows, the restart already starts a new renderer, and once it is stopped, nothing starts it
# again, so the Live Activity disappears from the lock screen.
stop_live_activity_renderer() {
    xcrun simctl terminate "$1" com.apple.chrono.WidgetRenderer-Activities 2> /dev/null || true
}

restart_springboard_in_language() {
    set_language "$1"
    stop_live_activity_renderer "$1"
    xcrun simctl spawn "$1" launchctl kickstart -k user/foreground/com.apple.SpringBoard
    wait_for_springboard "$1"
    wait_for_widget_host "$1"
}

set_status_bar() {
    xcrun simctl status_bar "$1" override --time 9:41 --operatorName '' --batteryState charged --batteryLevel 100 \
        --cellularMode active --cellularBars 4 --wifiBars 3
}

# iOS writes the time of the override with the clock of the language that the Simulator had when it booted:
# a restart of SpringBoard does not change it. A Simulator booted in French (a 24-hour clock) shows 09:41
# in the status bar, and the lock screen then draws the real time.
status_bar_has_24_hour_time() {
    xcrun simctl status_bar "$1" list | grep -q '^Time: 0'
}

# The status bar of the pictures: 9:41, a full battery and signal. When the Simulator booted with a 24-hour clock,
# it boots it again once, in the language that it has now.
override_status_bar() {
    set_status_bar "$1"
    status_bar_has_24_hour_time "$1" || return 0
    echo "The Simulator booted with a 24-hour clock, so its pictures would not show 9:41: booting it again" >&2
    xcrun simctl shutdown "$1"
    boot_device > /dev/null
    wait_for_springboard "$1"
    wait_for_widget_host "$1"
    set_status_bar "$1"
    if status_bar_has_24_hour_time "$1"; then
        echo "The status bar still shows 09:41 after a new boot, not 9:41: check the clock of the language ('defaults read -g' in the Simulator)" >&2
        exit 1
    fi
}

reset_display() {
    xcrun simctl ui "$1" content_size large
    xcrun simctl ui "$1" appearance light
}

# Each job starts from the same Simulator, whatever an earlier job or a person left in it:
# - A removed app can leave its saved settings outside its data, and the next install reads them.
# - A check of large text or dark mode changes them for the whole Simulator. With a very large text,
#   the main screen scrolls over several pages, and the E2E tests no longer find their buttons.
# - A system popup of the removed app ("Change to Always Allow", the notification question) stays on screen
#   and covers the new app, until SpringBoard restarts.
# - When the app is removed while iOS shows its "Change to Always Allow" popup, the location service keeps
#   that popup in flight and ignores every new location request of the app, until it restarts.
# - The notification setting of the removed app ("Allow") stays when the app is removed just after a cold boot:
#   SpringBoard misses the removal, so it never forgets the setting, and the next install of the app is allowed with no
#   question. 'simctl privacy' does not cover notifications, so the reset removes the setting from the file that
#   SpringBoard reads when it starts, just before it restarts SpringBoard (restart_springboard_without_notifications).
reset_device() {
    uninstall_apps "$1"
    xcrun simctl privacy "$1" reset all
    set_language "$1"
    reset_display "$1"
    restart_springboard_without_notifications "$1"
    xcrun simctl spawn "$1" launchctl kickstart -k user/foreground/com.apple.locationd
    xcrun simctl location "$1" clear
}

springboard_pid() {
    xcrun simctl spawn "$1" launchctl print user/foreground/com.apple.SpringBoard 2> /dev/null \
        | sed -n -E 's/^[[:space:]]*pid = ([0-9]+)$/\1/p' | head -n 1
}

# The seconds of an elapsed time of ps ([[dd-]hh:]mm:ss), read on its standard input.
etime_seconds() {
    awk '{ n = split($1, part, /[-:]/); s = part[n] + 60 * part[n - 1]
        if (n >= 3) s += 3600 * part[n - 2]
        if (n >= 4) s += 86400 * part[n - 3]
        print s; exit }'
}

# How long a process of the Simulator has run, in seconds, or nothing: its processes run on the Mac, so ps sees them.
process_age() {
    [ -n "$1" ] || return 0
    ps -o etime= -p "$1" 2> /dev/null | etime_seconds
}

# How long the Simulator has been booted, from its launchd on the Mac.
booted_for() {
    age=$(ps -axo etime=,command= 2> /dev/null | awk -v udid="$1" '/launchd_sim/ && index($0, "/" udid "/")' | etime_seconds)
    if [ -n "$age" ]; then echo "$age s"; else echo "an unknown time"; fi
}

mac_load() {
    load=$(sysctl -n vm.loadavg 2> /dev/null | tr -d '{}' | awk '{ print $1, $2, $3 }')
    echo "${load:-unknown} (1, 5 and 15 min averages) on $(sysctl -n hw.logicalcpu 2> /dev/null || echo '?') cores"
}

# Every SpringBoard writes its notification settings to their file about 4 s after it starts (seen each time on iOS
# 27.2), with what it holds. The reset waits for that write twice: until the file is surely newer than the start of the
# SpringBoard that runs. ps counts that age in the whole seconds that began since the start, up to 1 s more than the
# real age, so a write in the second of the start does not count (saved-since of simulator-notifications.py). Before it
# removes the setting, so that a SpringBoard of a cold boot, which may still hold the setting of the removed app, cannot
# write it back between the removal and its stop. And after the restart, so that the check sees what the new
# SpringBoard holds, even when it reads the setting from somewhere else than this file.
wait_for_springboard_save() {
    tries=0
    until "$scripts/simulator-notifications.py" saved-since "$2" "$(process_age "$3")"; do
        tries=$((tries + 1))
        if [ "$tries" -ge "$springboard_wait_seconds" ]; then
            echo "SpringBoard did not write its notification settings $springboard_wait_seconds s after it started; going on" >&2
            return 0
        fi
        sleep 1
    done
}

# Removes the notification setting of the app, then restarts SpringBoard, so that the new SpringBoard reads a file
# without it, and checks that the setting stays gone. A stop says what iOS kept, when the file was written, how long the
# Simulator had been booted and the load of the Mac, in the job's output and in a log that stays, so that one failure is
# enough to name its cause.
restart_springboard_without_notifications() {
    data=$(xcrun simctl getenv "$1" HOME)
    pid_before=$(springboard_pid "$1" || true)
    wait_for_springboard_save "$1" "$data" "$pid_before"
    age_before=$(process_age "$pid_before" || true)
    stop_live_activity_renderer "$1"
    forgot=$("$scripts/simulator-notifications.py" forget "$data")
    xcrun simctl spawn "$1" launchctl kickstart -k user/foreground/com.apple.SpringBoard
    started_at=$(python3 -c 'import time; print(time.time())')
    read_at_start=$("$scripts/simulator-notifications.py" remembered "$data" || true)
    wait_for_springboard "$1"
    wait_for_springboard_save "$1" "$data" "$(springboard_pid "$1" || true)"
    if remembered=$("$scripts/simulator-notifications.py" remembered "$data"); then
        return 0
    fi
    evidence=$({
        "$scripts/simulator-notifications.py" report "$data" "$forgot" "$started_at" || echo "The notification settings could not be read"
        echo "SpringBoard: pid ${pid_before:-unknown}, ${age_before:-?} s old at the removal; pid $(springboard_pid "$1" || true) after the restart"
        if [ -n "$read_at_start" ]; then
            echo "The new SpringBoard started from a file with the setting of $read_at_start: a write put it back before the restart"
        else
            echo "The new SpringBoard started from a file without it: it took the setting from somewhere else"
        fi
        echo "The Simulator had been booted for $(booted_for "$1")"
        echo "Load of the Mac: $(mac_load)"
    } | sed 's/^/  /')
    message="The Simulator still keeps the notification setting of $remembered after the reset, so the app would get no notification question."
    mkdir -p "$trome_logs"
    printf '%s Simulator %s: %s\n%s\n' "$(date '+%Y-%m-%d %H:%M:%S')" "$1" "$message" "$evidence" >> "$notification_reset_log"
    printf '%s\n%s\n  (kept in %s)\n' "$message" "$evidence" "$notification_reset_log" >&2
    exit 1
}

grant_location_while_using() {
    bundle_id=$(/usr/libexec/PlistBuddy -c 'Print CFBundleIdentifier' "$2/Info.plist")
    xcrun simctl install "$1" "$2"
    xcrun simctl privacy "$1" grant location "$bundle_id"
}

delete_shared_devices() {
    xcrun simctl list devices \
        | sed -n -E 's/^    (RATP-[^ ]+) \(([0-9A-F-]{36})\).*/\1 \2/p' \
        | while read -r shared_name udid; do
            if ! is_shared_name "$shared_name"; then
                continue
            fi
            xcrun simctl shutdown "$udid" 2> /dev/null || true
            xcrun simctl delete "$udid"
            echo "Deleted simulator $shared_name"
        done
}

delete_old_devices() {
    xcrun simctl list devices \
        | sed -n -E 's/^    (RATP-[^ ]+) \(([0-9A-F-]{36})\) \(([^)]+)\).*/\1 \2 \3/p' \
        | while read -r old_name udid state; do
            if is_shared_name "$old_name"; then
                continue
            fi
            if [ "$state" != Shutdown ]; then
                echo "Kept simulator $old_name: it is not shut down ($state)"
                continue
            fi
            xcrun simctl delete "$udid"
            echo "Deleted simulator $old_name"
        done
}

command=${1:-udid}
[ $# -gt 0 ] && shift

case "$command" in
    udid)
        device_udid
        ;;
    find)
        find_udid
        ;;
    runtime)
        runtime_of "$(device_udid)"
        ;;
    boot)
        boot_device
        ;;
    reset)
        udid=$(boot_device)
        reset_device "$udid"
        if [ $# -gt 0 ]; then
            exec "$@"
        fi
        ;;
    wait-for-wallpaper-update)
        wait_for_wallpaper_update "$(boot_device)"
        if [ $# -gt 0 ]; then
            exec "$@"
        fi
        ;;
    wait-for-wallpaper-prewarm)
        wait_for_wallpaper_prewarm "$(boot_device)"
        if [ $# -gt 0 ]; then
            exec "$@"
        fi
        ;;
    wait-for-widget-host)
        wait_for_widget_host "$(boot_device)"
        if [ $# -gt 0 ]; then
            exec "$@"
        fi
        ;;
    grant-location)
        app=${1:?Usage: $0 grant-location <app path> [command...]}
        shift
        grant_location_while_using "$(boot_device)" "$app"
        if [ $# -gt 0 ]; then
            exec "$@"
        fi
        ;;
    launch)
        app=${1:?Usage: $0 launch <app path>}
        udid=$(boot_device)
        bundle_id=$(/usr/libexec/PlistBuddy -c 'Print CFBundleIdentifier' "$app/Info.plist")
        open -a Simulator --args -CurrentDeviceUDID "$udid" 2> /dev/null || open -a DeviceHub
        reset_device "$udid"
        wait_for_widget_host "$udid"
        xcrun simctl install "$udid" "$app"
        xcrun simctl launch "$udid" "$bundle_id"
        ;;
    language)
        restart_springboard_in_language "$(boot_device)"
        ;;
    status-bar)
        override_status_bar "$(boot_device)"
        ;;
    switch-language)
        app=${1:?Usage: $0 switch-language <app path>}
        udid=$(boot_device)
        bundle_id=$(/usr/libexec/PlistBuddy -c 'Print CFBundleIdentifier' "$app/Info.plist")
        if ! xcrun simctl get_app_container "$udid" "$bundle_id" > /dev/null 2>&1; then
            echo "The app is not in the Simulator. Run 'make run' first." >&2
            exit 1
        fi
        xcrun simctl terminate "$udid" "$bundle_id" 2> /dev/null || true
        set_language "$udid"
        stop_live_activity_renderer "$udid"
        xcrun simctl spawn "$udid" launchctl kickstart -k user/foreground/com.apple.SpringBoard
        wait_for_springboard "$udid"
        xcrun simctl launch "$udid" "$bundle_id"
        ;;
    uninstall)
        udid=${1:-$(find_udid)}
        if [ -n "$udid" ] && is_booted "$udid"; then
            uninstall_apps "$udid"
        fi
        ;;
    booted)
        booted_shared_udids
        ;;
    posterboard-crashes)
        for booted_udid in $(booted_shared_udids); do
            if reason=$("$scripts/wallpaper.sh" crash-loop "$booted_udid"); then
                echo "$booted_udid $reason"
            fi
        done
        ;;
    booted-others)
        udid=$(find_udid)
        if [ -n "$udid" ]; then
            for other in $(booted_shared_udids); do
                [ "$other" = "$udid" ] || echo "$other"
            done
        fi
        ;;
    with-destination)
        [ $# -gt 0 ] || { echo "Usage: $0 with-destination <xcodebuild command...>" >&2; exit 1; }
        udid=$(device_udid)
        exec "$@" -destination "platform=iOS Simulator,id=$udid"
        ;;
    delete)
        delete_shared_devices
        ;;
    delete-old)
        delete_old_devices
        ;;
    *)
        echo "Usage: $0 [udid|find|runtime|boot|reset [command...]|wait-for-wallpaper-update [command...]|wait-for-wallpaper-prewarm [command...]|wait-for-widget-host [command...]|grant-location <app path> [command...]|launch <app path>|language|status-bar|switch-language <app path>|uninstall [udid]|booted-others|posterboard-crashes|with-destination <xcodebuild command...>|booted|delete|delete-old]" >&2
        echo "RATP_SIM_SLOT=<n> uses the shared Simulators of slot n (RATP-Shared-<n>, RATP-Shared-Small-<n>); slot 1 (the default) uses RATP-Shared and RATP-Shared-Small" >&2
        echo "RATP_SIM_LANGUAGE=fr sets the language of the Simulator to French (with 'reset', 'launch', 'language' and 'switch-language'); the default is English (en)" >&2
        echo "'status-bar' sets the status bar of the pictures (9:41, full battery and signal), and boots the Simulator again once when it booted with a 24-hour clock" >&2
        echo "TROME_SIM_CLOCK=12 forces a 12-hour clock (with 'language'), so that the lock screen shows the time of the status bar override; every other command sets the clock of the language" >&2
        echo "RATP_SIM_SIZE=small uses the small shared Simulator of the slot (an iPhone SE) instead of its iPhone 17" >&2
        exit 1
        ;;
esac
