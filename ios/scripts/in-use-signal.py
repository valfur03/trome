#!/usr/bin/env python3
"""Runs the E2E test command, and tells its tests in the Simulator when iOS stops counting the app as in use.

iOS keeps sending the position stream to an app for a grace after it leaves the screen (10 s in the log of locationd),
and no API tells the app when the grace ends. locationd logs it: each location client of the app gets a new
authorization context, whose in-use level goes from above 0 to 0. This script follows that log in the Simulator of the
job, and at each such drop posts the Darwin notification NOT_IN_USE in the Simulator, which a UI test waits for
(AutoLiveActivityTests). So the test waits for the end of the grace, not for a time.

Usage: in-use-signal.py <app path> <command...>
It starts the command once the log stream runs, ends the stream when the command ends, and exits with the status of
the command. When the stream cannot start, it says so and runs the command anyway: the test that waits for the signal
then fails and names this script.
"""
from __future__ import annotations

import os
import plistlib
import re
import signal
import subprocess
import sys
import threading
from pathlib import Path
from typing import List, Optional

NOT_IN_USE = "TROME.UITests.location.notInUse"
AUTH_CONTEXT = "#AuthContext Set authorization context"
STREAM_READY = "Filtering the log data"
IN_USE = re.compile(r'"prevAuthContext":AuthContext InUse:(\d+).*"newAuthContext":AuthContext InUse:(\d+)')
SIMULATOR = Path(__file__).resolve().parent / "simulator.sh"


def predicate(bundle_id: str) -> str:
    return f'process == "locationd" AND eventMessage CONTAINS "{AUTH_CONTEXT}" AND eventMessage CONTAINS "{bundle_id}"'


def drops_to_not_in_use(line: str, bundle_id: str) -> bool:
    """True for a line of locationd in which a location client of the app leaves the in-use levels."""
    if AUTH_CONTEXT not in line or f'"ckp":i{bundle_id}:,' not in line:
        return False
    levels = IN_USE.search(line)
    return bool(levels) and int(levels.group(1)) > 0 and int(levels.group(2)) == 0


def follow(stream: subprocess.Popen, udid: str, bundle_id: str) -> None:
    for line in stream.stdout:
        if drops_to_not_in_use(line, bundle_id):
            subprocess.run(["xcrun", "simctl", "spawn", udid, "notifyutil", "-p", NOT_IN_USE], check=False)


def start_stream(udid: str, bundle_id: str) -> Optional[subprocess.Popen]:
    command = ["xcrun", "simctl", "spawn", udid, "log", "stream", "--style", "compact", "--predicate", predicate(bundle_id)]
    stream = subprocess.Popen(command, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, text=True, bufsize=1)
    for line in stream.stdout:
        if line.startswith(STREAM_READY):
            return stream
    stream.wait()
    return None


def main(arguments: List[str]) -> int:
    if len(arguments) < 2:
        print("Usage: in-use-signal.py <app path> <command...>", file=sys.stderr)
        return 2
    app, command = Path(arguments[0]), arguments[1:]
    with open(app / "Info.plist", "rb") as info:
        bundle_id = plistlib.load(info)["CFBundleIdentifier"]
    udid = subprocess.run([str(SIMULATOR), "udid"], check=True, capture_output=True, text=True).stdout.strip()
    stream = start_stream(udid, bundle_id)
    follower = None
    if stream:
        follower = threading.Thread(target=follow, args=(stream, udid, bundle_id), daemon=True)
        follower.start()
    else:
        print(f"in-use-signal.py: the log stream of the Simulator did not start, so no test gets {NOT_IN_USE}", file=sys.stderr)

    test = subprocess.Popen(command)

    def pass_on(signal_number, _frame):
        test.send_signal(signal_number)

    for each in (signal.SIGTERM, signal.SIGINT, signal.SIGHUP):
        signal.signal(each, pass_on)
    status = test.wait()
    if stream:
        stream.terminate()
        stream.wait()
        follower.join(timeout=5)
    return status if status >= 0 else 128 - status


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
