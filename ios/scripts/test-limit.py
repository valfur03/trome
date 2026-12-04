#!/usr/bin/env python3
"""Run a script test with a time limit, so that a test with no end fails instead of holding make check for hours.

Usage: test-limit.py <seconds> <command...>

The command runs in a session of its own. When it ends, this script exits with its status. When it has not ended after
<seconds>, this script stops it and every process that it started (its process group, and the children of each one,
also those that started a session of their own; not a daemon whose parent has ended), says so on stderr, and exits 124, as timeout(1) does.
A stop sends SIGTERM, so that the traps of the test remove its files, and SIGKILL after TEST_LIMIT_GRACE seconds
(default 5) to what is left. A SIGINT, SIGTERM or SIGHUP to this script stops the test in the same way: the test is not
in the process group of the terminal, so a Ctrl-C would else not reach it.
"""
import os
import signal
import subprocess
import sys
import time

GRACE = float(os.environ.get("TEST_LIMIT_GRACE") or 5)
SIGNALS = (signal.SIGINT, signal.SIGTERM, signal.SIGHUP)


class Stopped(Exception):
    def __init__(self, number):
        self.number = number


def table():
    """Each process: pid -> (parent pid, process group, start time). The start time tells a reused pid apart."""
    lines = subprocess.run(["ps", "-A", "-o", "pid=", "-o", "ppid=", "-o", "pgid=", "-o", "lstart="],
                           capture_output=True, text=True).stdout.splitlines()
    processes = {}
    for line in lines:
        fields = line.split(None, 3)
        if len(fields) == 4:
            processes[int(fields[0])] = (int(fields[1]), int(fields[2]), fields[3])
    return processes


def tree(root, processes):
    """The processes of the test: its process group, and the children of each one, as (pid, start time)."""
    found = {pid for pid, (_, group, _) in processes.items() if group == root or pid == root}
    grew = True
    while grew:
        grew = False
        for pid, (parent, _, _) in processes.items():
            if parent in found and pid not in found and pid != os.getpid():
                found.add(pid)
                grew = True
    return {(pid, processes[pid][2]) for pid in found}


def signal_all(processes, number):
    for pid, _ in processes:
        try:
            os.kill(pid, number)
        except OSError:
            pass


def living(seen, child):
    """The processes of the test that live: those seen at the stop, and those that started since."""
    child.poll()   # reaps the test itself once it ends: else it stays a zombie, which ps lists
    now = table()
    return {(pid, start) for pid, start in seen if pid in now and now[pid][2] == start} | tree(child.pid, now)


def stop(child):
    """Stops the test and all its processes: it freezes them first, so that none starts a new one unseen."""
    signal.pthread_sigmask(signal.SIG_BLOCK, SIGNALS)   # a second Ctrl-C does not cut the stop short
    seen = set()
    while True:
        new = tree(child.pid, table()) - seen
        if not new:
            break
        signal_all(new, signal.SIGSTOP)
        seen |= new
    signal_all(seen, signal.SIGTERM)
    signal_all(seen, signal.SIGCONT)
    for wait, last in ((GRACE, signal.SIGKILL), (5, None)):
        deadline = time.monotonic() + wait
        while (left := living(seen, child)) and time.monotonic() < deadline:
            time.sleep(0.1)
        if not left:
            break
        if last:
            signal_all(left, last)
    child.poll()
    return len(seen)


def main():
    if len(sys.argv) < 3:
        print(__doc__.split("\n\n")[1], file=sys.stderr)
        sys.exit(2)
    limit = float(sys.argv[1])
    command = sys.argv[2:]

    signals = []   # a signal during the start of the test waits for the try below: its child must exist first

    def on_signal(number, _frame):
        signals.append(number)
        if len(signals) == 1 and started:
            raise Stopped(number)

    started = False
    for number in SIGNALS:
        signal.signal(number, on_signal)
    child = subprocess.Popen(command, start_new_session=True)
    try:
        started = True
        if signals:
            raise Stopped(signals[0])
        status = child.wait(timeout=limit)
    except subprocess.TimeoutExpired:
        count = stop(child)
        print(f"test-limit: no end after {limit:g} s, so it stopped the test ({count} processes)", file=sys.stderr)
        sys.exit(124)
    except Stopped as stopped:
        stop(child)
        sys.exit(128 + stopped.number)
    sys.exit(status if status >= 0 else 128 - status)


if __name__ == "__main__":
    main()
