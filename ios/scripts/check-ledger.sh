# The check ledger of the repo: one JSON line per check, in <git common dir>/factory-checks.jsonl.
# sim-lock.sh (each check that runs as a Simulator job) and check-record.sh (a check with no Simulator, such as
# make server-check) source this file. It needs $root (the folder of the repo where the check runs), and reads
# $check_ledger (TROME_CHECK_LEDGER: a script test writes its own file) and $not_checks (the kinds with no line).
#
# Each line also says how busy the Mac was during the check, passed or failed: the highest 1-minute load average and the
# lowest share of idle CPU, from a sample every TROME_LOAD_SAMPLE_SECONDS seconds (default 10).
# Why: a failed E2E run keeps the load of the Mac in its folder, but a run that passed kept nothing, so no one could say
# whether a load of 60 is normal during a run that passes. Both are null when the check ended before its first sample,
# or on a computer with no iostat.

load_sample_seconds=${TROME_LOAD_SAMPLE_SECONDS:-10}
load_samples=
load_sampler=

iso_time() {
    date -r "$1" +%Y-%m-%dT%H:%M:%S%z | sed -E 's/([0-9][0-9])$/:\1/'
}

json_string() {
    printf '"%s"' "$(printf '%s' "$1" | tr -d '\000-\037' | sed 's/\\/\\\\/g; s/"/\\"/g')"
}

# Starts the sampler of the load of the Mac, in the background, into the file $1: one line "<load> <idle %>" for each
# interval of TROME_LOAD_SAMPLE_SECONDS. iostat gives both for the interval itself (its first line is the average since
# the Mac started, so it is skipped). The sampler ends at stop_load_sampler, or one interval after this script ends.
# It never stops the check: when it cannot start, the line has no load.
start_load_sampler() {
    load_samples=$1
    load_sampler=
    { : > "$load_samples"; } 2> /dev/null || { load_samples=; return 0; }
    command -v iostat > /dev/null 2>&1 || return 0
    # A shell of its own, not a subshell: a subshell would show the command line of the script that started it.
    # shellcheck disable=SC2016
    sh -c 'while kill -0 "$1" 2> /dev/null; do
        iostat -n 0 -c 2 -w "$2" 2> /dev/null | awk "NR == 4 { print \$4, \$3; fflush() }" >> "$3" || exit 0
    done' load-sampler "$$" "$load_sample_seconds" "$load_samples" < /dev/null > /dev/null 2>&1 &
    load_sampler=$!
}

# Stops the sampler: its iostat first, found by its parent while the sampler still runs, then the sampler. An iostat that
# the sampler started between the two ends by itself within one interval.
stop_load_sampler() {
    [ -n "$load_sampler" ] || return 0
    pkill -P "$load_sampler" 2> /dev/null || true
    kill "$load_sampler" 2> /dev/null || true
    load_sampler=
}

# Prints the two fields of the load for the ledger line, from the samples so far: the highest load, the lowest idle.
load_fields() {
    awk '
        NF == 2 && $1 ~ /^[0-9.]+$/ && $2 ~ /^[0-9]+$/ {
            if (n == 0 || $1 + 0 > high) high = $1 + 0
            if (n == 0 || $2 + 0 < low) low = $2 + 0
            n++
        }
        END {
            if (n == 0) printf "\"load_max\": null, \"idle_min\": null"
            else printf "\"load_max\": %.2f, \"idle_min\": %d", high, low
        }' "${load_samples:-/dev/null}" 2> /dev/null || printf '"load_max": null, "idle_min": null'
}

# Adds one line to the check ledger: a JSON object with the check (the kind of the job), its result, when it started,
# how long it ran and waited for the lane, where it ran (FACTORY_CHECK_WHERE: merge, main; branch when unset), its commit,
# its task (from the folder name task-<n>), and the load of the Mac during the check (see above). A job reports a pass on
# a retry by writing "flaky" in $TROME_CHECK_RESULT.
# $1: the exit status of the job, $2: when it started, $3: its wait, $4: its kind, $5: its result file.
# The ledger is a record, not a check: a write that fails never changes the end or the exit status of the job.
record_check() {
    load=$(load_fields)
    stop_load_sampler
    case " ${not_checks:-} " in *" $4 "*) return 0 ;; esac
    {
        result=red
        if [ "$1" -eq 0 ]; then
            result=green
            [ "$(cat "$5" 2> /dev/null)" != flaky ] || result=flaky
        fi
        ledger=${check_ledger:-}
        if [ -z "$ledger" ]; then
            common=$(git -C "$root" rev-parse --path-format=absolute --git-common-dir) || return 0
            ledger="$common/factory-checks.jsonl"
        fi
        commit=$(git -C "$root" rev-parse HEAD 2> /dev/null || true)
        folder=$(basename "$root")
        task=null
        case "$folder" in
            task- | task-*[!0-9]*) ;;
            task-*) task=$(json_string "TASK-${folder#task-}") ;;
        esac
        printf '{"at": %s, "check": %s, "result": "%s", "seconds": %s, "waited": %s, "where": %s, "commit": %s, "task": %s, %s}\n' \
            "$(json_string "$(iso_time "$2")")" "$(json_string "$4")" "$result" "$(($(date +%s) - $2))" "${3:-0}" \
            "$(json_string "${FACTORY_CHECK_WHERE:-branch}")" "$(json_string "$commit")" "$task" "$load" >> "$ledger"
    } 2> /dev/null || true
}
