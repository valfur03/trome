#!/bin/sh
# Tests prim-probe.py (make prim-probe) against a fake PRIM on 127.0.0.1, with a fake key.
# It proves the 5 calls and their order, the budget (a sixth call is refused, and a run that would pass 5 does not
# start), the stops on 403 and 429, that the key is sent but never printed, saved or put on a command line, that no
# answer stays on disk, and what the summary reads from answers whose values are known.
# No result depends on the speed of the machine: the 90 s become 0 s, and nothing asserts a time.
set -eu
tests=$(cd "$(dirname "$0")" && pwd)
ios="$tests/../.."
work=$(mktemp -d)
key="fakeprimkey$$abcdef"
failures=0
server_pid=

cleanup() {
    if [ -n "$server_pid" ]; then
        kill "$server_pid" 2>/dev/null || true
        wait "$server_pid" 2>/dev/null || true
    fi
    rm -rf "$work"
}
trap cleanup EXIT

# make ends with 2 when the probe fails, whatever the status of the probe.
expect() {
    if [ "$2" = "$3" ]; then
        echo "ok   $1"
    else
        echo "FAIL $1: expected '$3', got '$2'"
        failures=$((failures + 1))
    fi
}

# The fake PRIM. It refuses a call without the fake key (401), and answers with gzip only when asked.
# The global answers follow known journeys (times in UTC, call 1 at 07:30:00):
# metro 13 A1 (Liège 07:32:00, then 07:40), A2 (Liège 07:35:00, then 07:45), A3 (Liège 07:30:30, its last stop);
# metro 1 B1 (07:50); RER A R1 and RER B R2 at Châtelet - Les Halles (two spellings), RER D R3 elsewhere; one bus.
# Calls 3 and 4 (07:31:30 and 07:33:00): A1 moved by 30 s, A3 ended, B1 and R2 got new identities.
# The unitary answer at Liège: A1 at the same time, A2 10 s later. The line answer: A1, A2 and A9.
# The scenario of the run is in the file "scenario": ok, forbidden (403 on every call) or limit (429 on call 3).
# It writes one line per request (the path, whether it got the key and gzip), never the key, and whether the key was
# on the command line of a process at that moment.
cat > "$work/server.py" <<'PY'
import gzip, http.server, json, socketserver, subprocess, sys
port_file, log_file, scenario_file, key_file = sys.argv[1:5]
key = open(key_file).read().strip()
day = "2026-12-01T"

def journey(ident, line, calls, destination="Somewhere"):
    return {"LineRef": {"value": f"STIF:Line::{line}:"},
            "FramedVehicleJourneyRef": {"DataFrameRef": {"value": "any"}, "DatedVehicleJourneyRef": ident},
            "DestinationName": [{"value": destination}],
            "EstimatedCalls": {"EstimatedCall": [
                {"StopPointRef": {"value": stop}, "StopPointName": [{"value": name}],
                 "ExpectedDepartureTime": f"{day}{time}.000Z"} for stop, name, time in calls]}}

def network(stamp, later):
    a1 = "07:32:30" if later else "07:32:00"
    journeys = [
        journey("RATP-SIV:VehicleJourney::A1:LOC", "C01383",
                [("STIF:StopPoint:Q:22225:", "Liège", a1), ("STIF:StopPoint:Q:1:", "Far", "07:40:00")], "Châtillon"),
        journey("RATP-SIV:VehicleJourney::A2:LOC", "C01383",
                [("STIF:StopPoint:Q:463066:", "Liège", "07:35:00"), ("STIF:StopPoint:Q:2:", "Far", "07:45:00")],
                "Les Courtilles"),
        journey("RATP-SIV:VehicleJourney::B1x:LOC" if later else "RATP-SIV:VehicleJourney::B1:LOC", "C01371",
                [("STIF:StopPoint:Q:3:", "Far", "07:50:00")]),
        journey("SNCF:VehicleJourney::R1:LOC", "C01742",
                [("STIF:StopPoint:Q:4:", "Châtelet les Halles", "07:36:00"), ("STIF:StopPoint:Q:5:", "Far", "07:50:00")]),
        journey("SNCF:VehicleJourney::R2x:LOC" if later else "SNCF:VehicleJourney::R2:LOC", "C01743",
                [("STIF:StopPoint:Q:6:", "Châtelet - Les Halles", "07:38:00"), ("STIF:StopPoint:Q:7:", "Far", "07:55:00")]),
        journey("SNCF:VehicleJourney::R3:LOC", "C01728", [("STIF:StopPoint:Q:8:", "Far", "07:40:00")]),
        journey("BUS:VehicleJourney::X1:LOC", "C99999", [("STIF:StopPoint:Q:9:", "Far", "07:41:00")]),
    ]
    if not later:
        journeys.insert(2, journey("RATP-SIV:VehicleJourney::A3:LOC", "C01383",
                                   [("STIF:StopPoint:Q:22225:", "Liège", "07:30:30")], "Les Courtilles"))
    return {"Siri": {"ServiceDelivery": {"ResponseTimestamp": f"{day}{stamp}.000Z", "EstimatedTimetableDelivery": [
        {"EstimatedJourneyVersionFrame": [{"RecordedAtTime": f"{day}{stamp}.000Z",
                                           "EstimatedVehicleJourney": journeys}]}]}}}

def visit(ident, time, destination):
    return {"MonitoringRef": {"value": "STIF:StopPoint:Q:22225:"}, "MonitoredVehicleJourney": {
        "LineRef": {"value": "STIF:Line::C01383:"},
        "FramedVehicleJourneyRef": {"DataFrameRef": {"value": "any"}, "DatedVehicleJourneyRef": ident},
        "DestinationName": [{"value": destination}],
        "MonitoredCall": {"ExpectedDepartureTime": f"{day}{time}.000Z"}}}

unitary = {"Siri": {"ServiceDelivery": {"ResponseTimestamp": f"{day}07:30:05.000Z", "StopMonitoringDelivery": [
    {"MonitoredStopVisit": [visit("RATP-SIV:VehicleJourney::A1:LOC", "07:32:00", "Châtillon"),
                            visit("RATP-SIV:VehicleJourney::A2:LOC", "07:35:10", "Les Courtilles")]}]}}}
line = network("07:33:05", True)
frame = line["Siri"]["ServiceDelivery"]["EstimatedTimetableDelivery"][0]["EstimatedJourneyVersionFrame"][0]
frame["EstimatedVehicleJourney"] = [j for j in frame["EstimatedVehicleJourney"] if "C01383" in j["LineRef"]["value"]]
frame["EstimatedVehicleJourney"].append(journey("RATP-SIV:VehicleJourney::A9:LOC", "C01383",
                                                [("STIF:StopPoint:Q:1:", "Far", "07:59:00")]))
globals_ = [network("07:30:00", False), network("07:31:30", True), network("07:33:00", True)]

class Handler(http.server.BaseHTTPRequestHandler):
    count = 0
    def do_GET(self):
        Handler.count += 1
        on_command_line = key in subprocess.run(["ps", "-axww", "-o", "command="], capture_output=True, text=True).stdout
        got_key = self.headers.get("apikey") == key
        wants_gzip = "gzip" in (self.headers.get("Accept-Encoding") or "")
        with open(log_file, "a") as log:
            log.write(f"{self.path} key={got_key} gzip={wants_gzip} on_command_line={on_command_line}\n")
        scenario = open(scenario_file).read().strip()
        if not got_key:
            return self.answer(401, b"{}")
        if scenario == "forbidden":
            return self.answer(403, b"{}")
        if scenario == "limit" and Handler.count == 3:
            return self.answer(429, b"{}")
        if self.path.startswith("/marketplace/stop-monitoring"):
            body = unitary
        elif "LineRef" in self.path:
            body = line
        else:
            body = globals_.pop(0)
        data = json.dumps(body).encode()
        if wants_gzip:
            return self.answer(200, gzip.compress(data), {"Content-Encoding": "gzip"})
        self.answer(200, data)
    def answer(self, status, data, headers={}):
        self.send_response(status)
        for name, text in headers.items():
            self.send_header(name, text)
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)
    def log_message(self, *args):
        pass

with socketserver.TCPServer(("127.0.0.1", 0), Handler) as server:
    with open(port_file, "w") as f:
        f.write(str(server.server_address[1]))
    server.serve_forever()
PY

# One server per scenario, so that the order of the global answers starts again.
start_server() {
    if [ -n "$server_pid" ]; then
        kill "$server_pid" 2>/dev/null || true
        wait "$server_pid" 2>/dev/null || true
    fi
    # The checks of the key at the end read the requests and the outputs of every run.
    [ ! -f "$work/requests" ] || cat "$work/requests" >> "$work/all-requests"
    rm -f "$work/port" "$work/requests"
    : > "$work/requests"
    printf '%s\n' "$1" > "$work/scenario"
    python3 -I "$work/server.py" "$work/port" "$work/requests" "$work/scenario" "$work/key" &
    server_pid=$!
    until [ -s "$work/port" ]; do
        kill -0 "$server_pid" 2>/dev/null || { echo "FAIL the fake server did not start"; exit 1; }
        python3 -c 'import time; time.sleep(0.05)'
    done
    PRIM_PROBE_TEST_SERVER="127.0.0.1:$(cat "$work/port")"
    export PRIM_PROBE_TEST_SERVER
}

printf '%s\n' "$key" > "$work/key"
printf '// A comment\nPRIM_API_KEY = %s // the fake key\n' "$key" > "$work/Secrets.xcconfig"

# Runs the probe as a person does, through make, with a ledger and an output folder of its own.
probe() {
    ledger=$1
    shift
    status=0
    PRIM_PROBE_TEST_SPACING=0 make -C "$ios" --no-print-directory prim-probe PRIM_SECRETS="$work/Secrets.xcconfig" \
        PRIM_PROBE_LEDGER="$ledger" PRIM_PROBE_OUT="$work/out" "$@" \
        > "$work/output" 2>&1 || status=$?
    cat "$work/output" >> "$work/all-output"
}

requests() { wc -l < "$work/requests" | tr -d ' '; }
ledger_calls() { grep -c '^call	' "$1" || true; }
field() { python3 -I -c 'import json, sys; s = json.load(open(sys.argv[1])); print(eval(sys.argv[2]))' "$(ls -d "$work"/out/*/ | tail -n 1)summary.json" "$1"; }

# 1. The whole run: 5 calls in order, with the key and gzip.
start_server ok
probe "$work/ledger-full" LINE_QUERY='estimated-timetable?LineRef=STIF:Line::C01383:'
expect "a full run succeeds" "$status" 0
expect "a full run makes 5 calls" "$(requests)" 5
expect "the calls come in the order of the plan" "$(cut -d' ' -f1 "$work/requests" | tr '\n' ' ')" \
    "/marketplace/estimated-timetable /marketplace/stop-monitoring?MonitoringRef=STIF:StopArea:SP:43814: /marketplace/estimated-timetable /marketplace/estimated-timetable /marketplace/estimated-timetable?LineRef=STIF:Line::C01383: "
expect "every call sends the key and asks for gzip" "$(grep -c 'key=True gzip=True' "$work/requests")" 5
expect "the ledger holds the 5 calls" "$(ledger_calls "$work/ledger-full")" 5
expect "only the summary stays on disk" "$(cd "$work/out" && find . -type f | sed 's|^\./[^/]*/||' | sort | tr '\n' ' ')" "summary.json summary.md "
expect "the summary says the 5 statuses" "$(field '[c["status"] for c in s["calls"]]')" "[200, 200, 200, 200, 200]"
expect "the summary reads gzip and the full size" "$(field 's["calls"][0]["content_encoding"] == "gzip" and s["calls"][0]["received_bytes"] < s["calls"][0]["full_bytes"]')" True
expect "the summary reads the time of the data" "$(field 's["calls"][0]["response_timestamp"]')" "08:30:00"
expect "the summary counts the journeys of each line" \
    "$(field '[s["lines"][n] for n in ("metro-13", "metro-1", "metro-14", "rer-A", "rer-B", "rer-C", "rer-D")]')" "[3, 1, 0, 1, 1, 0, 1]"
expect "the summary counts the other lines" "$(field 's["other_lines"]')" "{'lines': 1, 'journeys': 1}"
expect "the summary finds both quays of Liège" "$(field '(s["liege"]["journeys"], s["liege"]["quays_seen"])')" \
    "(3, ['STIF:StopPoint:Q:22225:', 'STIF:StopPoint:Q:463066:'])"
expect "the summary finds Châtelet - Les Halles by both spellings" "$(field 's["chatelet_les_halles"]')" "{'A': 1, 'B': 1, 'D': 0}"
expect "the summary shows the form of the identity" "$(field 's["identity_examples"]["metro"][0] + " " + s["identity_examples"]["rer"][0]')" \
    "RATP-SIV:VehicleJourney::A1:LOC SNCF:VehicleJourney::R1:LOC"
expect "metro identities kept in call 3: 2 of the 3 still running, 2 of 4 in all" \
    "$(field '[s["same_identity"]["call 3"]["metro"][k] for k in ("kept_of_running", "still_running", "kept", "journeys_before")]')" "[2, 3, 2, 4]"
expect "metro times moved in call 3: 1 of 2, by 30 s" \
    "$(field '[s["same_identity"]["call 3"]["metro"][k] for k in ("times_moved", "times_compared", "median_move_seconds")]')" "[1, 2, 30]"
expect "RER identities kept in call 4: 2 of 3, no time moved" \
    "$(field '[s["same_identity"]["call 4"]["rer"][k] for k in ("kept_of_running", "still_running", "times_moved")]')" "[2, 3, 0]"
expect "Liège: the global and the unitary next trains side by side" \
    "$(field '[(r["id"][-6:], r["global"], r["unitary"], r["move_seconds"]) for r in s["liege_compare"]]')" \
    "[('A3:LOC', '08:30:30', '-', None), ('A1:LOC', '08:32:00', '08:32:00', 0), ('A2:LOC', '08:35:00', '08:35:10', 10)]"
expect "the line query: 3 journeys, 2 in call 4, both of call 4 in it" \
    "$(field '[s["line_query"][k] for k in ("journeys", "line_journeys_in_global", "global_journeys_of_these_lines", "global_journeys_in_line")]')" "[3, 2, 2, 2]"
expect "the parse of call 1 is measured" "$(field 's["parse"]["python"]["peak"] > 0')" True
grep -q '^| 5 line |' "$(ls -d "$work"/out/*/ | tail -n 1)summary.md" && table=yes || table=no
expect "summary.md holds the table of the calls" "$table" yes

# 2. A sixth call is refused, and a run that would pass 5 calls does not start.
start_server ok
probe "$work/ledger-full"
expect "a run on a full ledger fails" "$status" 2
expect "a run on a full ledger makes no call" "$(requests)" 0
grep -q 'Refused' "$work/output" && said=yes || said=no
expect "a run on a full ledger says why" "$said" yes
printf 'call\tbefore\t1\tglobal\ncall\tbefore\t2\tunitary\n' > "$work/ledger-two"
probe "$work/ledger-two" LINE_QUERY='estimated-timetable?LineRef=STIF:Line::C01383:'
expect "5 calls after 2 are refused before any call" "$(requests):$(ledger_calls "$work/ledger-two")" "0:2"
printf 'call\tbefore\t1\tglobal\n' > "$work/ledger-one"
probe "$work/ledger-one"
expect "4 calls after 1 run, and fill the ledger" "$(requests):$(ledger_calls "$work/ledger-one")" "4:5"

# 3. A key that lacks the global query: one call, then the probe stops.
start_server forbidden
probe "$work/ledger-forbidden"
expect "a 403 on call 1 stops after one call" "$(requests):$(ledger_calls "$work/ledger-forbidden")" "1:1"
grep -q 'does not have the global query' "$work/output" && said=yes || said=no
expect "a 403 on call 1 is said" "$said" yes

# 4. Too many requests: the probe stops at once and fails.
start_server limit
probe "$work/ledger-limit"
grep -q 'too many requests (429)' "$work/output" && said=yes || said=no
expect "a 429 stops at once, fails and says it" "$status:$(requests):$said" "2:3:yes"

# 5. No key: no call.
start_server ok
printf 'PRIM_API_KEY =\n' > "$work/Empty.xcconfig"
status=0
make -C "$ios" --no-print-directory prim-probe PRIM_SECRETS="$work/Empty.xcconfig" PRIM_PROBE_LEDGER="$work/ledger-empty" \
    PRIM_PROBE_OUT="$work/out-empty" > "$work/output" 2>&1 || status=$?
cat "$work/output" >> "$work/all-output"
expect "no key: the probe fails with no call" "$status:$(requests)" "2:0"

# 6. The key goes only to 127.0.0.1 in a test.
status=0
PRIM_PROBE_TEST_SERVER=example.com:80 make -C "$ios" --no-print-directory prim-probe PRIM_SECRETS="$work/Secrets.xcconfig" \
    PRIM_PROBE_LEDGER="$work/ledger-host" PRIM_PROBE_OUT="$work/out-host" > "$work/output" 2>&1 || status=$?
cat "$work/output" >> "$work/all-output"
expect "a test server that is not 127.0.0.1 is refused" "$status:$(requests)" "2:0"

# The key: never on a command line, and in no output, summary or ledger.
cat "$work/requests" >> "$work/all-requests"
expect "the key is never on a command line" "$(grep -c 'on_command_line=True' "$work/all-requests" || true)" 0
found=$(grep -rlF "$key" "$work" | grep -v -e '/Secrets.xcconfig$' -e '/key$' || true)
expect "the key is in no output, summary or ledger" "$found" ""

[ "$failures" -eq 0 ] || { echo "prim-probe-test: $failures failures"; exit 1; }
echo "prim-probe-test: OK"
