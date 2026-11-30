#!/usr/bin/env python3
"""Probe the global query of PRIM (estimated-timetable: the next trains of the whole network in one answer).

It answers one question: could a server serve every rider from one global answer every 90 seconds, instead of one
call per stop? It makes at most 5 calls, ever, in this order:

1. the global query (gzip);
2. the unitary query (stop-monitoring) at Liège, right after call 1, to compare the next trains;
3. the global query, 90 s after the start of call 1;
4. the global query, 90 s after the start of call 3;
5. the line query, right after call 4, only when --line-query gives it.

It saves only a summary (summary.json and summary.md), never the answers: each answer stays in a temporary folder
until the summary is written, then goes.

The key:
- it reads the key from the file of --key-file (an xcconfig file: PRIM_API_KEY = <key>), in this process;
- it never prints it, never writes it to a file, and never passes it on a command line;
- it sends it only to prim.iledefrance-mobilites.fr over HTTPS, and never follows a redirect.

The budget: each call writes one line to the ledger (--ledger) before it is sent, and the probe refuses a call when the
ledger already holds 5. A run starts only when the ledger leaves room for all of its calls. Only a person who is given
a new budget removes the ledger.

The tests set PRIM_PROBE_TEST_SERVER to a fake server (127.0.0.1:<port>, plain HTTP) and PRIM_PROBE_TEST_SPACING to
the seconds that stand for the 90 s.
"""
import argparse
import datetime
import fcntl
import gzip
import http.client
import json
import os
import re
import shutil
import statistics
import subprocess
import sys
import tempfile
import time
import unicodedata
import zoneinfo

HOST = "prim.iledefrance-mobilites.fr"
PREFIX = "/marketplace/"
MAX_CALLS = 5
SPACING = 90.0
PARIS = zoneinfo.ZoneInfo("Europe/Paris")
QUERY = re.compile(r"^[a-z][a-z0-9-]*(/[a-z0-9-]+)*(\?[A-Za-z0-9_.:=&%-]*)?$")
TEST_SERVER = re.compile(r"^127\.0\.0\.1:[0-9]{1,5}$")
LINE_CODE = re.compile(r"C[0-9]{5}")
LINE_TABLE = re.compile(r'"((?:metro|rer)-[0-9A-Za-z]+)":\s*"(C[0-9]{5})"')


def say(line, status=1):
    print(line, file=sys.stderr if status else sys.stdout)
    sys.exit(status)


# --- Inputs -------------------------------------------------------------------------------------------------------

def read_key(path):
    """The value of PRIM_API_KEY as Xcode reads it: // starts a comment, the spaces around the value go, the last
    line wins."""
    if not os.path.isfile(path):
        say(f"No key file at {path}: put your PRIM key in ios/Config/Secrets.xcconfig of the main folder "
            "(a copy of Secrets.example.xcconfig), then run this again.")
    key = ""
    with open(path, encoding="utf-8") as file:
        for line in file:
            line = line.rstrip("\r\n").split("//", 1)[0]
            match = re.match(r"^\s*PRIM_API_KEY\s*=\s*(.*)$", line)
            if match:
                key = match.group(1).strip()
    if not key or key.startswith("$("):
        say(f"No PRIM key in {path}: put it after PRIM_API_KEY =, then run this again.")
    return key


def read_line_codes(path):
    """The PRIM line code of each metro and RER line, from the table of the app (one source)."""
    with open(path, encoding="utf-8") as file:
        codes = dict(LINE_TABLE.findall(file.read()))
    if len(codes) < 21:
        say(f"Found {len(codes)} line codes in {path}, not the 21 metro and RER lines: fix the probe.")
    return codes


def read_stations(path):
    with open(path, encoding="utf-8") as file:
        stations = json.load(file)["stations"]
    for station in stations:
        if station["name"] != "Liège":
            continue
        for line in station["lines"]:
            if line["mode"] == "metro" and line["name"] == "13":
                quays = {f"STIF:StopPoint:Q:{stop[5:]}:" for stop in line["stopIds"]
                         if stop.startswith("IDFM:") and ":" not in stop[5:]}
                area = line["stopAreaIds"][0].rsplit(":", 1)[1]
                return quays, f"STIF:StopArea:SP:{area}:"
    say(f"No Liège (metro 13) in {path}: fix the probe.")


def check_query(name, query):
    if not QUERY.match(query) or ".." in query:
        say(f"{name} is not a PRIM query: write the part of the address after {PREFIX}, for example "
            "estimated-timetable?LineRef=STIF:Line::C01383:")
    return query


# --- The ledger of calls ------------------------------------------------------------------------------------------

class Ledger:
    """One line per call, written before the call is sent. A lock keeps two probes from running at once."""

    def __init__(self, path):
        os.makedirs(os.path.dirname(os.path.abspath(path)), exist_ok=True)
        self.path = path
        self.file = open(path, "a+", encoding="utf-8")
        try:
            fcntl.flock(self.file, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError:
            say("Another probe is running: wait for its end.")

    def used(self):
        self.file.seek(0)
        return sum(1 for line in self.file if line.startswith("call\t"))

    def record(self, number, kind):
        if self.used() >= MAX_CALLS:
            say(f"Refused: the ledger {self.path} already holds {MAX_CALLS} calls, the whole budget of this probe.")
        stamp = datetime.datetime.now(datetime.timezone.utc).isoformat(timespec="seconds")
        self.file.write(f"call\t{stamp}\t{number}\t{kind}\n")
        self.file.flush()
        os.fsync(self.file.fileno())


# --- The calls ----------------------------------------------------------------------------------------------------

def target():
    test = os.environ.get("PRIM_PROBE_TEST_SERVER", "")
    if test:
        if not TEST_SERVER.match(test):
            say("PRIM_PROBE_TEST_SERVER must be 127.0.0.1:<port>: the key never goes to another host.")
        return http.client.HTTPConnection, test
    return http.client.HTTPSConnection, HOST


def call(ledger, number, kind, query, key, answers):
    """Sends one call and saves its answer to the temporary folder. The connection opens before the ledger line, so a
    call that cannot reach PRIM spends nothing."""
    connection_type, host = target()
    connection = connection_type(host, timeout=180)
    result = {"call": number, "kind": kind, "query": query}
    try:
        try:
            connection.connect()
        except OSError as error:
            result["status"] = f"no connection ({type(error).__name__})"
            result["spent"] = False
            return result
        ledger.record(number, kind)
        result["spent"] = True
        started = time.monotonic()
        result["started_utc"] = utc_now()
        try:
            connection.request("GET", PREFIX + query, headers={
                "apikey": key, "Accept": "application/json", "Accept-Encoding": "gzip"})
            response = connection.getresponse()
            first_byte = time.monotonic()
            result["first_byte_utc"] = utc_now()
            raw = response.read()
            ended = time.monotonic()
        except (OSError, http.client.HTTPException) as error:
            result["status"] = f"failed ({type(error).__name__})"
            return result
    finally:
        connection.close()
    result["status"] = response.status
    result["started_monotonic"] = started
    result["content_encoding"] = response.getheader("Content-Encoding") or "none"
    result["received_bytes"] = len(raw)
    result["seconds_to_first_byte"] = round(first_byte - started, 3)
    result["seconds_total"] = round(ended - started, 3)
    if response.status == 200:
        body = gzip.decompress(raw) if result["content_encoding"].lower() == "gzip" else raw
        result["full_bytes"] = len(body)
        path = os.path.join(answers, f"{number}.json")
        with open(path, "wb") as file:
            file.write(body)
        result["answer"] = path
    return result


def utc_now():
    return datetime.datetime.now(datetime.timezone.utc).isoformat(timespec="milliseconds")


def wait_until(start, offset):
    delay = start + offset - time.monotonic()
    if delay > 0:
        time.sleep(delay)


def run_calls(ledger, key, liege_area, global_query, line_query, answers, spacing):
    unitary = f"stop-monitoring?MonitoringRef={liege_area}"
    plan = [(1, "global", global_query, 0.0), (2, "unitary", unitary, None),
            (3, "global", global_query, spacing), (4, "global", global_query, 2 * spacing)]
    if line_query:
        plan.append((5, "line", line_query, None))
    calls = []
    start = None
    for number, kind, query, offset in plan:
        if start is not None and offset is not None:
            wait_until(start, offset)
        result = call(ledger, number, kind, query, key, answers)
        if start is None:
            start = result.get("started_monotonic", time.monotonic())
        result["seconds_after_call_1"] = round(result.get("started_monotonic", time.monotonic()) - start, 1)
        calls.append(result)
        status = result["status"]
        if status == 429:
            result["stop"] = "PRIM said too many requests: the probe stopped at once."
            break
        if number == 1 and status in (401, 403):
            result["stop"] = "Our key does not have the global query: the probe stopped after call 1."
            break
        if number == 1 and status != 200:
            result["stop"] = "Call 1 failed: the probe stopped, to keep the budget."
            break
    return calls


# --- Reading the answers ------------------------------------------------------------------------------------------

def value(item):
    """PRIM wraps most values: {"value": x}, or a list of one."""
    while True:
        if isinstance(item, list):
            item = item[0] if item else None
        elif isinstance(item, dict) and "value" in item:
            item = item["value"]
        else:
            return item


def find_lists(node, name):
    """Every list under the key name, at any depth: the probe must not depend on one exact nesting."""
    stack = [node]
    while stack:
        item = stack.pop()
        if isinstance(item, dict):
            for key, child in item.items():
                if key == name and isinstance(child, list):
                    yield from child
                elif isinstance(child, (dict, list)):
                    stack.append(child)
        elif isinstance(item, list):
            stack.extend(item)


def first_key(node, name, skip=()):
    stack = [node]
    while stack:
        item = stack.pop(0)
        if isinstance(item, dict):
            if name in item:
                return value(item[name])
            stack.extend(child for key, child in item.items() if key not in skip and isinstance(child, (dict, list)))
        elif isinstance(item, list):
            stack.extend(item)
    return None


def epoch(text):
    if not isinstance(text, str):
        return None
    try:
        return datetime.datetime.fromisoformat(text.replace("Z", "+00:00")).timestamp()
    except ValueError:
        return None


def paris(seconds):
    return datetime.datetime.fromtimestamp(seconds, PARIS).strftime("%H:%M:%S") if seconds is not None else "-"


def plain(name):
    text = unicodedata.normalize("NFKD", name or "").encode("ascii", "ignore").decode().lower()
    return re.sub(r"[^a-z]", "", text)


def call_time(item):
    for name in ("ExpectedDepartureTime", "ExpectedArrivalTime", "AimedDepartureTime", "AimedArrivalTime"):
        seconds = epoch(value(item.get(name)))
        if seconds is not None:
            return seconds
    return None


def shape(node, depth=0):
    """The keys of an answer, with no value: what to fix when the probe reads nothing."""
    if depth > 8:
        return "..."
    if isinstance(node, dict):
        return {key: shape(child, depth + 1) for key, child in node.items()}
    if isinstance(node, list):
        return [shape(node[0], depth + 1)] if node else []
    return type(node).__name__


class Network:
    """What the probe keeps of one estimated-timetable answer: the metro and RER journeys, with their calls."""

    def __init__(self, document, line_names, liege_quays):
        self.timestamp = epoch(first_key(document, "ResponseTimestamp"))
        self.journeys = {}
        self.duplicates = 0
        self.other_lines = set()
        self.other_journeys = 0
        self.without_id = 0
        first = None
        for journey in find_lists(document, "EstimatedVehicleJourney"):
            if not isinstance(journey, dict):
                continue
            first = first or journey
            code_match = LINE_CODE.search(str(value(journey.get("LineRef")) or ""))
            code = code_match.group(0) if code_match else None
            name = line_names.get(code)
            if name is None:
                self.other_lines.add(code)
                self.other_journeys += 1
                continue
            identity = first_key(journey, "DatedVehicleJourneyRef", skip=("EstimatedCalls", "RecordedCalls"))
            if not identity:
                self.without_id += 1
                continue
            calls = {}
            liege = None
            chatelet = False
            for item in find_lists(journey.get("EstimatedCalls", {}), "EstimatedCall"):
                stop = value(item.get("StopPointRef"))
                seconds = call_time(item)
                if stop is None or seconds is None:
                    continue
                calls[stop] = seconds
                if stop in liege_quays:
                    liege = (seconds, stop)
                if "chateletleshalles" in plain(value(item.get("StopPointName"))) or ":45102:" in stop:
                    chatelet = True
            if identity in self.journeys:
                self.duplicates += 1
            self.journeys[identity] = {
                "line": name, "calls": calls, "last": max(calls.values(), default=None), "liege": liege,
                "chatelet": chatelet,
                "destination": value(journey.get("DestinationName")) or value(journey.get("DirectionName")),
            }
        self.first_shape = shape(first) if first else None

    def of(self, kind):
        return {key: journey for key, journey in self.journeys.items() if journey["line"].startswith(kind)}


def kept(before, after, kind):
    """How many journeys of one answer the later answer still holds by the same identity, and whether their times
    moved at the stops that are still to come."""
    old = before.of(kind)
    new = after.of(kind)
    running = {key for key, journey in old.items()
               if journey["last"] is not None and after.timestamp is not None and journey["last"] > after.timestamp}
    same = set(old) & set(new)
    moves = []
    for key in same:
        steps = [abs(new[key]["calls"][stop] - old[key]["calls"][stop]) for stop in new[key]["calls"]
                 if stop in old[key]["calls"] and new[key]["calls"][stop] >= (after.timestamp or 0)]
        if steps:
            moves.append(max(steps))
    moved = [step for step in moves if step >= 1]
    return {
        "journeys_before": len(old), "still_running": len(running), "kept": len(same),
        "kept_of_running": len(same & running),
        "share_of_running": round(len(same & running) / len(running), 3) if running else None,
        "times_compared": len(moves), "times_moved": len(moved),
        "median_move_seconds": round(statistics.median(moved)) if moved else 0,
    }


def stop_visits(document):
    visits = []
    for visit in find_lists(document, "MonitoredStopVisit"):
        journey = visit.get("MonitoredVehicleJourney", {})
        monitored = journey.get("MonitoredCall", {})
        visits.append({
            "id": first_key(journey, "DatedVehicleJourneyRef"),
            "time": call_time(monitored),
            "destination": value(journey.get("DestinationName")) or value(monitored.get("DestinationDisplay")),
        })
    return visits


def liege_compare(network, visits):
    trains = sorted(((journey["liege"][0], key, journey["destination"]) for key, journey in network.journeys.items()
                     if journey["liege"] and journey["liege"][0] >= (network.timestamp or 0) - 60))[:8]
    by_id = {visit["id"]: visit for visit in visits}
    rows = []
    for seconds, key, destination in trains:
        visit = by_id.pop(key, None)
        rows.append({
            "id": key, "global": paris(seconds), "global_destination": destination,
            "unitary": paris(visit["time"]) if visit else "-",
            "unitary_destination": visit["destination"] if visit else "-",
            "move_seconds": round(visit["time"] - seconds) if visit and visit["time"] is not None else None,
        })
    for visit in sorted(by_id.values(), key=lambda item: item["time"] or 0)[:8]:
        rows.append({"id": visit["id"], "global": "-", "global_destination": "-", "unitary": paris(visit["time"]),
                     "unitary_destination": visit["destination"], "move_seconds": None})
    return rows


def lines_present(network, line_codes):
    counts = {name: 0 for name in line_codes}
    for journey in network.journeys.values():
        counts[journey["line"]] += 1
    return counts


def examples(network, kind):
    return sorted(network.of(kind))[:2]


def parse_measures(path):
    """The time and the peak memory of a plain full parse of one answer, in a fresh process of each runtime."""
    measures = {"streaming": "not tried: no streaming JSON parser in the standard libraries"}
    python = (
        "import json, resource, sys, time\n"
        "unit = 1 if sys.platform == 'darwin' else 1024\n"
        "data = open(sys.argv[1], 'rb').read()\n"
        "before = resource.getrusage(resource.RUSAGE_SELF).ru_maxrss * unit\n"
        "start = time.perf_counter(); json.loads(data); seconds = time.perf_counter() - start\n"
        "peak = resource.getrusage(resource.RUSAGE_SELF).ru_maxrss * unit\n"
        "print(json.dumps({'seconds': round(seconds, 3), 'peak_before_parse': before, 'peak': peak}))\n")
    measures["python"] = run_measure([sys.executable, "-I", "-c", python, path])
    node = shutil.which("node")
    if node:
        script = (
            "const fs = require('fs');\n"
            "const text = fs.readFileSync(process.argv[1], 'utf8');\n"
            "const before = process.resourceUsage().maxRSS * 1024;\n"
            "const start = process.hrtime.bigint(); JSON.parse(text);\n"
            "const seconds = Number(process.hrtime.bigint() - start) / 1e9;\n"
            "console.log(JSON.stringify({seconds: Math.round(seconds * 1000) / 1000, peak_before_parse: before,"
            " peak: process.resourceUsage().maxRSS * 1024, version: process.version}));\n")
        measures["node"] = run_measure([node, "-e", script, path])
    else:
        measures["node"] = "not measured: no node on PATH"
    return measures


def run_measure(command):
    try:
        done = subprocess.run(command, capture_output=True, text=True, timeout=600, env={"PATH": os.environ["PATH"]})
        return json.loads(done.stdout.strip().splitlines()[-1]) if done.returncode == 0 else f"failed ({done.returncode})"
    except (subprocess.SubprocessError, ValueError, IndexError) as error:
        return f"failed ({type(error).__name__})"


def load(result):
    with open(result["answer"], "rb") as file:
        return json.load(file)


def data_time(result, stamp):
    """The time of the data that PRIM gives, and how old it is when its first byte arrives (by the clock of the Mac)."""
    result["response_timestamp"] = paris(stamp)
    if stamp is not None and result.get("first_byte_utc"):
        result["data_age_seconds"] = round(epoch(result["first_byte_utc"]) - stamp, 1)


def analyse(calls, line_codes, liege_quays):
    line_names = {code: name for name, code in line_codes.items()}
    summary = {"calls": calls}
    by_number = {result["call"]: result for result in calls if result.get("answer")}
    networks = {}
    for number in (1, 3, 4):
        if number in by_number:
            document = load(by_number[number])
            networks[number] = Network(document, line_names, liege_quays)
            del document
            data_time(by_number[number], networks[number].timestamp)
    if 1 in networks:
        first = networks[1]
        summary["shape_of_one_journey"] = first.first_shape
        summary["lines"] = lines_present(first, line_codes)
        summary["other_lines"] = {"lines": len(first.other_lines), "journeys": first.other_journeys}
        summary["journeys_without_identity"] = first.without_id
        summary["duplicate_identities"] = first.duplicates
        liege = [key for key, journey in first.journeys.items() if journey["liege"]]
        summary["liege"] = {"quays": sorted(liege_quays), "journeys": len(liege),
                            "quays_seen": sorted({first.journeys[key]["liege"][1] for key in liege})}
        summary["chatelet_les_halles"] = {
            line: sum(1 for journey in first.journeys.values() if journey["line"] == f"rer-{line}" and journey["chatelet"])
            for line in ("A", "B", "D")}
        summary["identity_examples"] = {"metro": examples(first, "metro"), "rer": examples(first, "rer")}
        summary["parse"] = parse_measures(by_number[1]["answer"])
        summary["same_identity"] = {
            f"call {number}": {kind: kept(first, networks[number], kind) for kind in ("metro", "rer")}
            for number in (3, 4) if number in networks}
        if 2 in by_number:
            document = load(by_number[2])
            data_time(by_number[2], epoch(first_key(document, "ResponseTimestamp")))
            summary["liege_compare"] = liege_compare(first, stop_visits(document))
    if 5 in by_number:
        line_answer = Network(load(by_number[5]), line_names, liege_quays)
        data_time(by_number[5], line_answer.timestamp)
        line_ids = set(line_answer.journeys)
        names = sorted({journey["line"] for journey in line_answer.journeys.values()})
        report = {"lines": names, "journeys": len(line_ids), "parse": parse_measures(by_number[5]["answer"])}
        if 4 in networks:
            global_ids = {key for key, journey in networks[4].journeys.items() if journey["line"] in names}
            report["global_journeys_of_these_lines"] = len(global_ids)
            report["line_journeys_in_global"] = len(line_ids & global_ids)
            report["global_journeys_in_line"] = len(global_ids & line_ids)
        summary["line_query"] = report
    return summary


# --- The summary --------------------------------------------------------------------------------------------------

def megabytes(count):
    if not isinstance(count, int):
        return "-"
    return f"{count / 1e6:.1f} MB" if count >= 100_000 else f"{count / 1e3:.1f} kB"


def measure_text(measure):
    if isinstance(measure, dict):
        return (f"{measure['seconds']} s, peak {megabytes(measure['peak'])} "
                f"(before the parse {megabytes(measure['peak_before_parse'])})")
    return measure


def markdown(summary):
    out = [f"# PRIM global query probe, {summary['date']} (Paris)", "",
           "| Call | Query | Start | Status | Received | Full | Download | Data time | Age |",
           "|---|---|---|---|---|---|---|---|---|"]
    for result in summary["calls"]:
        out.append(f"| {result['call']} {result['kind']} | `{result['query']}` | +{result['seconds_after_call_1']} s "
                   f"| {result['status']} | {megabytes(result.get('received_bytes'))} ({result.get('content_encoding', '-')}) "
                   f"| {megabytes(result.get('full_bytes'))} | {result.get('seconds_total', '-')} s "
                   f"| {result.get('response_timestamp', '-')} | {result.get('data_age_seconds', '-')} s |")
        if result.get("stop"):
            out += ["", f"**{result['stop']}**"]
    if "lines" in summary:
        out += ["", "Journeys of call 1, by line: " + ", ".join(
            f"{name} {count}" for name, count in summary["lines"].items()) + ".",
            f"Other lines: {summary['other_lines']['lines']} lines, {summary['other_lines']['journeys']} journeys.",
            f"Liège (metro 13) quays: {summary['liege']['journeys']} journeys call at {', '.join(summary['liege']['quays_seen']) or 'none'}.",
            "Châtelet - Les Halles: " + ", ".join(f"RER {line} {count}" for line, count in summary["chatelet_les_halles"].items()) + " journeys.",
            f"Identity, metro: {', '.join(summary['identity_examples']['metro']) or '-'}; RER: {', '.join(summary['identity_examples']['rer']) or '-'}.",
            "", "| Same identity as call 1 | Metro | RER |", "|---|---|---|"]
        for name, kinds in summary["same_identity"].items():
            cells = [f"{k['kept_of_running']} of {k['still_running']} still running ({k['kept']} of {k['journeys_before']} in all); "
                     f"times moved for {k['times_moved']} of {k['times_compared']}, median {k['median_move_seconds']} s"
                     for k in (kinds["metro"], kinds["rer"])]
            out.append(f"| {name} | {cells[0]} | {cells[1]} |")
        if "liege_compare" in summary:
            out += ["", "| Liège | Global (call 1) | Unitary (call 2) | Move |", "|---|---|---|---|"]
            for row in summary["liege_compare"]:
                out.append(f"| `{row['id']}` | {row['global']} {row['global_destination']} | {row['unitary']} "
                           f"{row['unitary_destination']} | {row['move_seconds'] if row['move_seconds'] is not None else '-'} s |")
        out += ["", "Full parse of call 1: Python " + measure_text(summary["parse"]["python"]) + "; Node "
                + measure_text(summary["parse"]["node"]) + "; streaming " + summary["parse"]["streaming"] + "."]
    if "line_query" in summary:
        line = summary["line_query"]
        out += ["", f"Line query: {', '.join(line['lines']) or 'no metro or RER line'}, {line['journeys']} journeys; "
                f"{line.get('line_journeys_in_global', '-')} of them in call 4, which holds "
                f"{line.get('global_journeys_of_these_lines', '-')} journeys of these lines "
                f"({line.get('global_journeys_in_line', '-')} of them in the line answer). "
                "Parse: Python " + measure_text(line["parse"]["python"]) + "; Node " + measure_text(line["parse"]["node"]) + "."]
    return "\n".join(out) + "\n"


def main():
    parser = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    parser.add_argument("--key-file", required=True)
    parser.add_argument("--stations", required=True)
    parser.add_argument("--line-codes", required=True)
    parser.add_argument("--ledger", required=True)
    parser.add_argument("--out", required=True)
    parser.add_argument("--global-query", default="estimated-timetable")
    parser.add_argument("--line-query", default="")
    args = parser.parse_args()

    global_query = check_query("GLOBAL_QUERY", args.global_query)
    line_query = check_query("LINE_QUERY", args.line_query) if args.line_query else ""
    target()
    line_codes = read_line_codes(args.line_codes)
    liege_quays, liege_area = read_stations(args.stations)
    spacing = SPACING
    if os.environ.get("PRIM_PROBE_TEST_SERVER"):
        spacing = float(os.environ.get("PRIM_PROBE_TEST_SPACING", "0"))
    ledger = Ledger(args.ledger)
    needed = 5 if line_query else 4
    used = ledger.used()
    if used + needed > MAX_CALLS:
        say(f"Refused: this run needs {needed} calls and the ledger {args.ledger} already holds {used} of the "
            f"{MAX_CALLS} that this probe may ever make. A new run needs a new budget, and then the removal of the ledger.")
    key = read_key(args.key_file)

    now = datetime.datetime.now(PARIS)
    run = os.path.join(os.path.abspath(args.out), now.strftime("%Y-%m-%d-%H%M%S"))
    os.makedirs(run, exist_ok=True)
    answers = tempfile.mkdtemp(prefix="answers-", dir=run)
    try:
        print(f"Calling PRIM: at most {needed} calls, about {round(2 * spacing)} s.", flush=True)
        calls = run_calls(ledger, key, liege_area, global_query, line_query, answers, spacing)
        del key
        try:
            summary = analyse(calls, line_codes, liege_quays)
        except Exception as error:  # The calls are spent: keep what they measured, even when the reading fails.
            summary = {"calls": calls, "analysis_failed": f"{type(error).__name__}: {error}"}
    finally:
        shutil.rmtree(answers, ignore_errors=True)
    for result in summary["calls"]:
        result.pop("answer", None)
        result.pop("started_monotonic", None)
    summary["date"] = now.strftime("%Y-%m-%d %H:%M")
    summary["calls_in_ledger"] = ledger.used()
    with open(os.path.join(run, "summary.json"), "w", encoding="utf-8") as file:
        json.dump(summary, file, ensure_ascii=False, indent=1)
    text = markdown(summary) if "analysis_failed" not in summary else f"Reading the answers failed: {summary['analysis_failed']}\n"
    with open(os.path.join(run, "summary.md"), "w", encoding="utf-8") as file:
        file.write(text)
    print(text)
    print(f"Calls in the ledger: {summary['calls_in_ledger']} of {MAX_CALLS}. Summary: {run}/summary.md and summary.json")
    stopped = [result for result in summary["calls"] if result.get("stop")]
    if stopped and stopped[-1]["status"] == 429:
        say("PRIM said too many requests (429): stop here, and tell the person who gave this budget.", 2)


if __name__ == "__main__":
    main()
