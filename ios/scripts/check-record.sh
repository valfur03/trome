#!/bin/sh
# Runs a check that needs no Simulator (make server-check), and adds its line to the check ledger, as sim-lock.sh does
# for a Simulator job: its result, its time, and the load of the Mac during the check (check-ledger.sh).
# Why: a server test that timed out on a busy Mac had no record, so the load of its runs that passed was unknown.
# The check keeps its output and its exit status; a write that fails never changes them. A check stopped by a signal
# writes no line. On a CI runner (CI is set), it only runs the check: the ledger is the record of the team's Mac.
set -u

if [ $# -lt 2 ]; then
    echo "Usage: $0 <check> <command...>   Run the command, then add its line to the check ledger under the name <check>" >&2
    exit 2
fi

if [ -n "${CI:-}" ]; then
    shift
    exec "$@"
fi

scripts=$(cd "$(dirname "$0")" && pwd)
root=$(cd "$scripts/../.." && pwd)
check_ledger=${TROME_CHECK_LEDGER:-}
. "$scripts/check-ledger.sh"

kind=$1
shift
samples=$(mktemp "${TMPDIR:-/tmp}/check-record-load.XXXXXX") || samples=
cleanup() {
    stop_load_sampler
    [ -z "$samples" ] || rm -f "$samples"
}
trap 'cleanup; exit 129' HUP
trap 'cleanup; exit 130' INT
trap 'cleanup; exit 143' TERM

started=$(date +%s)
[ -z "$samples" ] || start_load_sampler "$samples"
status=0
"$@" || status=$?
record_check "$status" "$started" 0 "$kind" /dev/null
cleanup
exit "$status"
