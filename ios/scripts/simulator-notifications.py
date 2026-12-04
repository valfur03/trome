#!/usr/bin/env python3
import datetime
import plistlib
import re
import sys
import time
from pathlib import Path

# The Debug app, its test host, and the Release app of make run RELEASE=1 (the App Store bundle ID of project.yml).
APP_SECTION = re.compile(r"(\.trome\.dev(\.render-check-host)?|^io\.github\.valfur03\.trome)$")


def usage():
    print(f"Usage: {sys.argv[0]} forget|remembered <Simulator data folder>", file=sys.stderr)
    print(f"       {sys.argv[0]} report <Simulator data folder> <stamp printed by forget> <time the new SpringBoard started>", file=sys.stderr)
    print("       forget: removes the notification settings of the app (and of its test hosts) from the notification settings of the Simulator,", file=sys.stderr)
    print("               and prints the stamp of the file after it, so that report can tell whether something wrote it again.", file=sys.stderr)
    print("               Restart SpringBoard after it: SpringBoard reads the file only when it starts.", file=sys.stderr)
    print("       remembered: prints the apps whose notification settings the Simulator still keeps, and fails when there is one.", file=sys.stderr)
    print("       report: says what iOS keeps for each of these apps, and when the file was written after forget.", file=sys.stderr)
    print(f"       {sys.argv[0]} saved-since <Simulator data folder> <seconds since SpringBoard started>", file=sys.stderr)
    print("       saved-since: fails while the file is older than that start; succeeds with no file or no age.", file=sys.stderr)
    sys.exit(2)


def settings_file(data):
    return Path(data) / "Library" / "BulletinBoard" / "VersionedSectionInfo.plist"


def app_sections(settings):
    return sorted(section for section in settings.get("sectionInfo", {}) if APP_SECTION.search(section))


# The words of iOS for the authorizationStatus of UNAuthorizationStatus.
AUTHORIZATIONS = {0: "not asked", 1: "denied", 2: "allowed", 3: "provisional", 4: "ephemeral"}
# An NSDate of a keyed archive counts its seconds from 2001-01-01 UTC.
APPLE_EPOCH = datetime.datetime(2001, 1, 1, tzinfo=datetime.timezone.utc)


def stamp(file):
    return str(file.stat().st_mtime_ns) if file.exists() else "none"


def archived(value, objects):
    while isinstance(value, plistlib.UID):
        value = objects[value.data]
    return value


def describe(section, data):
    """What iOS keeps for one app: its authorization, and when a person last allowed it, from the keyed archive of
    its BBSectionInfo."""
    try:
        objects = plistlib.loads(data)["$objects"]
    except Exception:
        return f"{section}: settings that this script cannot read"
    words = []
    for item in objects:
        if not isinstance(item, dict) or "authorizationStatus" not in item:
            continue
        status = archived(item["authorizationStatus"], objects)
        words.append(AUTHORIZATIONS.get(status, f"authorizationStatus {status}"))
        granted = archived(item.get("lastUserGrantedAuthorizationDate"), objects)
        if isinstance(granted, dict) and isinstance(granted.get("NS.time"), (int, float)):
            when = APPLE_EPOCH + datetime.timedelta(seconds=granted["NS.time"])
            words.append(f"granted at {when.astimezone():%Y-%m-%d %H:%M:%S}")
        break
    return f"{section}: {', '.join(words) or 'no authorization in its settings'}"


def report(file, forgot_stamp, started_at):
    if not file.exists():
        print("The file of the notification settings is gone")
        return
    settings = plistlib.loads(file.read_bytes())
    for section in app_sections(settings):
        print(describe(section, settings["sectionInfo"][section]))
    now = time.time()
    written = file.stat().st_mtime_ns
    if forgot_stamp != "none" and int(forgot_stamp) == written:
        print("The file was not written again after the reset removed the settings of the app")
        return
    written = written / 1e9
    since_start = written - float(started_at)
    side = "after" if since_start >= 0 else "before"
    removed = "" if forgot_stamp == "none" else f", {written - int(forgot_stamp) / 1e9:.1f} s after the reset removed the settings of the app"
    print(f"The file was written again {now - written:.1f} s ago{removed}, {abs(since_start):.1f} s {side} the new SpringBoard started")


def saved_since(file, age):
    """Whether something wrote the file after the start of a process of that age. The age of ps counts the whole
    seconds that began since the start (the second of now less the second of the start), so a process 0.4 s old can
    show 1 s: the start fell in the second that began that age before the second of now, and only a file written from
    the next second on is surely newer than it. A file of the same second, such as the reset's own removal just before
    the restart, is not."""
    if not file.exists() or not age:
        return True
    return file.stat().st_mtime >= int(time.time()) - int(age) + 1


def main():
    if len(sys.argv) in (3, 4) and sys.argv[1] == "saved-since":
        sys.exit(0 if saved_since(settings_file(sys.argv[2]), sys.argv[3] if len(sys.argv) == 4 else "") else 1)
    if len(sys.argv) == 5 and sys.argv[1] == "report":
        report(settings_file(sys.argv[2]), sys.argv[3], sys.argv[4])
        return
    if len(sys.argv) != 3 or sys.argv[1] not in ("forget", "remembered"):
        usage()
    command, file = sys.argv[1], settings_file(sys.argv[2])
    if not file.exists():
        if command == "forget":
            print(stamp(file))
        return
    content = file.read_bytes()
    settings = plistlib.loads(content)
    sections = app_sections(settings)
    if command == "remembered":
        if sections:
            print(" ".join(sections))
            sys.exit(1)
        return
    if sections:
        for section in sections:
            del settings["sectionInfo"][section]
        new_file = file.with_name(file.name + ".new")
        new_file.write_bytes(plistlib.dumps(settings, fmt=plistlib.FMT_BINARY if content.startswith(b"bplist") else plistlib.FMT_XML))
        new_file.replace(file)
    print(stamp(file))


if __name__ == "__main__":
    main()
