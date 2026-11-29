#!/usr/bin/env python3
import json
import os
import re
import shutil
import subprocess
import sys
import time
from datetime import datetime
from pathlib import Path

POWER_EVENT = re.compile(r"^(?P<moment>\d{4}-\d\d-\d\d \d\d:\d\d:\d\d) (?P<zone>[+-]\d{4}) (?P<kind>\S+) *\t(?P<message>.*)")


# The exit status when a test failed, then passed on its retry (make e2e E2E_RETRY=1): the caller keeps the evidence.
FLAKY_STATUS = 3
# The exit status when every failed test ran next to an update of the wallpapers of iOS, then passed when run once more
# after its end: the run passes, and the caller keeps the evidence, as for a flaky test.
PASSED_AFTER_UPDATE_STATUS = 4

# The updates of the wallpapers of iOS: iOS runs its wallpaper extensions at once, for seconds to minutes, and the
# widget host then stops the draws of a Live Activity at its watchdog. simulator.sh waits for them before the tests, but
# that wait has a limit, and iOS can hold one back past it: after a cold boot, the busy slots of its scheduler held a
# prewarm for 11 minutes, which then ran in the middle of the tests (2026-11-29). So a test that failed next to one is
# named, and run once more after its end.
WALLPAPER_UPDATES = {
    "com.apple.springboard.posterboardupdate.overnight": "the daily update of the wallpapers of iOS",
    "com.apple.springboard.posterboardupdate.prewarm": "the wallpaper prewarm of iOS",
}
SCHEDULER_EVENT = re.compile(r'^(\d{4}-\d\d-\d\d \d\d:\d\d:\d\d)\.\d+ .*\] (STARTED|COMPLETED) <_DASActivity: "([^"]+?)(?::\w+)?"')
# A task that ends this long before a test starts, or starts this long after it ends, is not next to it.
NEXT_TO_TEST_SECONDS = 5
# The Simulator log is read from this long before the first failed test, for an update that started before it.
UPDATE_LOOKBACK_SECONDS = 900


def failures(node, test=None):
    if node.get("nodeType") == "Test Case":
        test = node.get("nodeIdentifier") or node.get("name")
        # A test that passed on its retry is not a failure: flaky() reports it.
        if node.get("result") == "Passed":
            return
    if node.get("nodeType") == "Failure Message":
        yield test, node.get("name", ""), node.get("sourceLocation")
    for child in node.get("children", []):
        yield from failures(child, test)


# The tests that failed in the end, each with the target, class and name that -only-testing takes.
def failed_tests(node):
    if node.get("nodeType") == "Test Case":
        if node.get("result") == "Failed":
            url = node.get("nodeIdentifierURL", "")
            parts = url.split("/")
            only = "/".join(parts[-3:]) if url.startswith("test://") and len(parts) >= 6 else None
            yield node.get("nodeIdentifier") or node.get("name"), only
        return
    for child in node.get("children", []):
        yield from failed_tests(child)


# The tests that passed in the end, but whose first run failed: the runner retried them (-retry-tests-on-failure).
# Yields the name of the test and the message of its first failure.
def flaky(node):
    if node.get("nodeType") == "Test Case":
        if node.get("result") == "Passed":
            failed_runs = [run for run in node.get("children", []) if run.get("nodeType") == "Repetition" and run.get("result") == "Failed"]
            if failed_runs:
                messages = [child.get("name", "") for child in failed_runs[0].get("children", []) if child.get("nodeType") == "Failure Message"]
                yield node.get("nodeIdentifier") or node.get("name"), messages[0] if messages else ""
        return
    for child in node.get("children", []):
        yield from flaky(child)


# Writes the names of the flaky tests in the file TROME_E2E_FLAKY (make merge, make full-run read it), and "flaky" in the
# file TROME_CHECK_RESULT, which the Simulator job puts in the check ledger (sim-lock.sh). A write that fails is ignored:
# the report is printed above.
def note_flaky(names):
    for variable, text in (("TROME_E2E_FLAKY", "".join(f"{name}\n" for name in names)), ("TROME_CHECK_RESULT", "flaky\n")):
        path = os.environ.get(variable)
        if not path:
            continue
        try:
            with open(path, "a" if variable == "TROME_E2E_FLAKY" else "w") as file:
                file.write(text)
        except OSError:
            pass


def output_of(command):
    result = subprocess.run(command, capture_output=True, text=True, errors="replace")
    if result.returncode != 0:
        return None
    return result.stdout


def sleeps(power_log, start, end):
    asleep = None
    for line in power_log.splitlines():
        event = POWER_EVENT.match(line)
        if not event:
            continue
        moment = event["moment"]
        when = datetime.strptime(f"{moment} {event['zone']}", "%Y-%m-%d %H:%M:%S %z").timestamp()
        if asleep is None and event["kind"] == "Sleep" and event["message"].startswith("Entering Sleep") and start <= when <= end:
            asleep = (moment, when)
        elif asleep is not None and event["kind"] == "Wake":
            yield asleep[0], moment, round(when - asleep[1])
            asleep = None
    if asleep is not None:
        yield asleep[0], None, None


def print_sleeps(summary):
    start = summary.get("startTime")
    if start is None:
        return
    end = summary.get("finishTime") or time.time()
    power_log = output_of(["pmset", "-g", "log"])
    if power_log is None:
        return
    spans = []
    for asleep, awake, seconds in sleeps(power_log, int(start), end):
        if awake is None:
            spans.append(f"from {asleep} (no wake in the log yet)")
        else:
            spans.append(f"from {asleep} to {awake} ({seconds} s)")
    if spans:
        print(f"The Mac slept during the E2E tests, {', then '.join(spans)}, says 'pmset -g log'.")
        print("The Simulator stops while the Mac sleeps, but the waits of the tests count on the clock. So the failures above may come from the sleep, not from the code.")
        print("Run the same command again (make e2e or make docs-screenshots) before you look for a bug: make merge and make full-run already ran each failed test a second time.")


def start_times(node):
    if "startTime" in node:
        yield node["startTime"]
    for child in node.get("activities", []) + node.get("childActivities", []):
        yield from start_times(child)


# The time from the first to the last step of a test, over all its runs, from the activities of the result bundle.
def test_window(bundle, test):
    activities = output_of(["xcrun", "xcresulttool", "get", "test-results", "activities", "--path", str(bundle), "--test-id", test])
    if activities is None:
        return None
    times = [time for run in json.loads(activities).get("testRuns", []) for time in start_times(run)]
    return (min(times), max(times)) if times else None


def simulator_udid():
    udid = output_of([str(Path(__file__).resolve().parent / "simulator.sh"), "find"])
    return udid.strip() if udid else None


# The runs of the wallpaper updates since a time: a label, a start and an end, in seconds; an end of None runs still.
def wallpaper_updates(since):
    udid = simulator_udid()
    if not udid:
        return []
    predicate = 'process == "dasd" AND category == "lifecycle" AND eventMessage CONTAINS "posterboardupdate"'
    start = datetime.fromtimestamp(since).strftime("%Y-%m-%d %H:%M:%S")
    log = output_of(["xcrun", "simctl", "spawn", udid, "log", "show", "--style", "compact", "--start", start, "--predicate", predicate])
    runs = []
    for line in (log or "").splitlines():
        event = SCHEDULER_EVENT.match(line)
        if not event or event[3] not in WALLPAPER_UPDATES:
            continue
        when = datetime.strptime(event[1], "%Y-%m-%d %H:%M:%S").timestamp()
        running = [run for run in runs if run[0] == WALLPAPER_UPDATES[event[3]] and run[2] is None]
        if event[2] == "STARTED":
            runs.append([WALLPAPER_UPDATES[event[3]], when, None])
        elif running:
            running[-1][2] = when
        else:
            runs.append([WALLPAPER_UPDATES[event[3]], since, when])
    return runs


def clock(seconds):
    return datetime.fromtimestamp(seconds).strftime("%H:%M:%S")


def next_to(window, runs):
    first, last = window
    return [run for run in runs if run[1] <= last + NEXT_TO_TEST_SECONDS and (run[2] is None or run[2] >= first - NEXT_TO_TEST_SECONDS)]


def update_text(runs):
    return ", then ".join(f"{label} from {clock(start)} to {clock(end) if end else 'now'}" for label, start, end in runs)


# The test command again, for the given tests only, into its own result bundle.
def command_for(command, tests, bundle):
    again, skip = [], False
    for argument in command:
        if skip:
            skip = False
        elif argument == "-resultBundlePath":
            skip = True
        elif not argument.startswith("-only-testing:"):
            again.append(argument)
    return again + [f"-only-testing:{test}" for test in tests] + ["-resultBundlePath", str(bundle)]


def print_counts(summary):
    if "totalTestCount" not in summary:
        return
    counts = f"{summary.get('passedTests', 0)} passed, {summary.get('failedTests', 0)} failed, {summary.get('skippedTests', 0)} skipped"
    start, end = summary.get("startTime"), summary.get("finishTime")
    time_taken = f" in {round(end - start)} s" if start is not None and end is not None else ""
    print(f"E2E tests: {counts} (of {summary['totalTestCount']}){time_taken}")


def failure_lines(roots):
    lines = {}
    for root in roots:
        for test, message, location in failures(root):
            where = ""
            if location:
                where = f"{Path(location['filePath']).name}:{location['lineNumber']}: "
            lines.setdefault(test, []).append(f"{where}{test}: {message}")
    return lines


# Usage: e2e-failures.py <result bundle> [--wait <command...> --rerun <test command...>]. With --rerun, a test that
# failed next to an update of the wallpapers runs once more with the test command, after the wait command.
def main():
    arguments = sys.argv[1:]
    bundle = Path(arguments[0])
    wait, rerun = [], []
    if "--rerun" in arguments:
        rerun = arguments[arguments.index("--rerun") + 1:]
        arguments = arguments[:arguments.index("--rerun")]
    if "--wait" in arguments:
        wait = arguments[arguments.index("--wait") + 1:]
    if not bundle.exists():
        return
    summary = output_of(["xcrun", "xcresulttool", "get", "test-results", "summary", "--path", str(bundle)])
    summary = json.loads(summary) if summary is not None else None
    if summary is not None:
        print_counts(summary)
    tests = output_of(["xcrun", "xcresulttool", "get", "test-results", "tests", "--path", str(bundle)])
    flaky_names = []
    next_to_update = {}
    if tests is not None:
        roots = json.loads(tests).get("testNodes", [])
        windows = {test: (test_window(bundle, test), only) for root in roots for test, only in failed_tests(root)}
        known = [window[0] for window, _ in windows.values() if window]
        runs = wallpaper_updates(min(known) - UPDATE_LOOKBACK_SECONDS) if known else []
        for test, (window, only) in windows.items():
            updates = next_to(window, runs) if window else []
            if updates:
                next_to_update[test] = (only, updates)
        # A run where another test failed is red anyway: its tests are not run again.
        if not (rerun and next_to_update and len(next_to_update) == len(windows) and all(only for only, _ in next_to_update.values())):
            rerun = []
        for test, lines in failure_lines(roots).items():
            if test in next_to_update:
                _, updates = next_to_update[test]
                again = "; it runs once more after its end" if rerun else ""
                print(f"E2E next to an iOS update: {test} ran during {update_text(updates)}{again}")
            print("\n".join(lines))
        for root in roots:
            for test, message in flaky(root):
                flaky_names.append(test)
                print(f"E2E flaky: {test} failed, then passed on its retry. Its first failure: {message}")
    if summary is not None and (summary.get("result") != "Passed" or flaky_names):
        print_sleeps(summary)
    status = run_again(bundle, wait, rerun, next_to_update) if rerun else None
    if status == PASSED_AFTER_UPDATE_STATUS:
        flaky_names += list(next_to_update)
    if flaky_names:
        note_flaky(flaky_names)
    return status or (FLAKY_STATUS if flaky_names else 0)


# Runs the tests that failed next to an update of the wallpapers once more, after its end: the only tests that failed.
# Returns PASSED_AFTER_UPDATE_STATUS when they all pass, and None otherwise.
def run_again(bundle, wait, command, next_to_update):
    tests = [only for only, _ in next_to_update.values()]
    sys.stdout.flush()
    if wait:
        subprocess.run(wait)
    again = bundle.with_name(f"{bundle.stem}-again{bundle.suffix}")
    shutil.rmtree(again, ignore_errors=True)
    subprocess.run(command_for(command, tests, again))
    sys.stdout.flush()
    summary = output_of(["xcrun", "xcresulttool", "get", "test-results", "summary", "--path", str(again)])
    result = output_of(["xcrun", "xcresulttool", "get", "test-results", "tests", "--path", str(again)])
    passed = summary is not None and json.loads(summary).get("result") == "Passed"
    if not passed:
        lines = failure_lines(json.loads(result).get("testNodes", [])) if result is not None else {}
        print(f"E2E next to an iOS update: run again after its end, {', '.join(next_to_update)} failed again{':' if lines else ''}")
        for test_lines in lines.values():
            print("\n".join(test_lines))
        return None
    for test, (_, updates) in next_to_update.items():
        print(f"E2E flaky: {test} failed during {update_text(updates)}, then passed when run again after its end")
    return PASSED_AFTER_UPDATE_STATUS


if __name__ == "__main__":
    sys.exit(main())
