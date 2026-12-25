"""One local Boji iOS job at a time, across worktrees and languages."""
import fcntl
import json
import os
import select
from pathlib import Path
import re
import subprocess
import sys
import time

LOCK = Path.home() / "Library/Caches/boji-ios-validation.lock"
# Xcode's task limit alone can still leave swiftc using -j10.
COMPILE_FLAGS = ["-jobs", "2", "OTHER_SWIFT_FLAGS=$(inherited) -j2"]
BUILD_FLAGS = [*COMPILE_FLAGS, "-parallel-testing-enabled", "NO"]


def pause(deadline, reason):
    if time.monotonic() >= deadline:
        raise TimeoutError("Boji iOS queue timed out: " + reason)
    if sys.argv[1:] == ["hold"]:
        if select.select([sys.stdin], [], [], 2)[0]:
            raise SystemExit("Boji iOS queue client disconnected")
    else:
        time.sleep(2)


def idle_percent():
    output = subprocess.check_output(
        ["/usr/bin/top", "-l", "2", "-s", "1", "-n", "0"],
        env={**os.environ, "LC_ALL": "C"}, text=True, timeout=20)
    samples = re.findall(r"([0-9.]+)% idle", output)
    if not samples:
        raise RuntimeError("Unable to measure CPU idle time")
    return float(samples[-1])


def wait_for_capacity():
    deadline = time.monotonic() + 600
    previous = None
    idle_samples = 0
    while True:
        # Also detect builds started manually outside this queue.
        result = subprocess.run(["/usr/bin/pgrep", "-x", "xcodebuild"], stdout=subprocess.DEVNULL)
        if result.returncode == 1:
            try:
                idle = idle_percent()
            except subprocess.TimeoutExpired:
                # Boot-time contention can stall top. Keep the same lock and
                # deadline, discard the partial sample, and wait for two fresh ones.
                idle = None
            if idle is not None and idle >= 25:
                idle_samples += 1
                if idle_samples >= 2:
                    return
                continue
            reason = "CPU sample timed out" if idle is None else "CPU idle below 25%"
        elif result.returncode == 0:
            reason = "another xcodebuild is running"
        else:
            result.check_returncode()
        idle_samples = 0
        if reason != previous:
            print("Boji iOS waiting:", reason, file=sys.stderr)
            previous = reason
        pause(deadline, reason)


def acquire():
    # Keep this file open until the caller finishes its cleanup. macOS drops
    # flock on close, including on crashes. Never unlink a contended lock.
    lock = LOCK.open("a")
    deadline = time.monotonic() + 1800
    try:
        fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
    except BlockingIOError:
        print("Boji iOS waiting for the previous validation", file=sys.stderr)
        while True:
            pause(deadline, "another Boji job holds the lock")
            try:
                fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
                break
            except BlockingIOError:
                continue
    wait_for_capacity()
    return lock


def simulator_slot(udid):
    """Check the projected iOS device count. Never evict another session."""
    inventory = json.loads(subprocess.check_output(
        ["xcrun", "simctl", "list", "devices", "--json"], timeout=30))
    devices = [d for runtime, group in inventory["devices"].items()
               if ".SimRuntime.iOS-" in runtime for d in group]
    target = next((d for d in devices if d["udid"] == udid.upper()), None)
    if not target or not target.get("isAvailable", True) or target["state"] not in ("Booted", "Shutdown"):
        raise SystemExit("Simulator unavailable or changing state: " + udid)
    if "codex preview" in target["name"].casefold():
        raise SystemExit("Codex Preview is reserved for manual use")
    others = [d for d in devices if d != target and d["state"] != "Shutdown"]
    if len(others) > 1 or any("boji" in d["name"].casefold() and
                              "codex preview" not in d["name"].casefold() for d in others):
        names = ", ".join(d["name"] for d in others)
        raise SystemExit("No free Boji simulator slot. Leave existing devices untouched: " + names)
    return target


def ready(udid):
    simulator_slot(udid)
    subprocess.run(["xcrun", "simctl", "bootstatus", udid, "-b"],
                   check=True, timeout=240, stdout=subprocess.DEVNULL)
    # Boot completion may still coincide with indexing and system services.
    wait_for_capacity()
    if simulator_slot(udid)["state"] != "Booted":
        raise SystemExit("Simulator stopped before testing: " + udid)


def build_args(args):
    flags = COMPILE_FLAGS
    if any(a in ("test", "test-without-building", "build-for-testing") for a in args):
        flags = BUILD_FLAGS
    if any(a in ("-jobs", "-parallel-testing-enabled") or a.startswith("OTHER_SWIFT_FLAGS=") for a in args):
        raise ValueError("Omit -jobs, OTHER_SWIFT_FLAGS and -parallel-testing-enabled. The queue sets them.")
    return ["xcodebuild", *flags, *args]


def main(args):
    if len(args) == 2 and args[0] == "ready":
        ready(args[1])
        return 0
    if args == ["hold"]:
        with acquire():
            print("locked", flush=True)
            sys.stdin.buffer.read()
        return 0
    if not args or args[0] != "xcodebuild" or len(args) < 2:
        raise SystemExit("Usage: python3 scripts/ios_queue.py xcodebuild <build or test arguments>")
    command = build_args(args[1:])
    destinations = [args[i+1] for i, arg in enumerate(args[:-1]) if arg == "-destination"]
    sims = [d for d in destinations if "iOS Simulator" in d and not d.startswith("generic/")]
    if any(a in ("test", "test-without-building") for a in args) and (
            len(destinations) != 1 or not destinations[0].startswith(
                ("platform=iOS Simulator,id=", "platform=iOS,id="))):
        raise SystemExit("Tests require one explicit device destination")
    with acquire():
        restore = None
        if sims:
            match = re.fullmatch(r"platform=iOS Simulator,id=([0-9A-Fa-f-]{36})", sims[0])
            if len(destinations) != 1 or not match:
                raise SystemExit("Specify one -destination 'platform=iOS Simulator,id=<UDID>'")
            udid = match[1].upper()
            device = simulator_slot(udid)
            if device["state"] == "Shutdown":
                restore = udid
        try:
            if sims:
                ready(udid)
            return subprocess.call(command)
        finally:
            if restore:
                subprocess.run(["xcrun", "simctl", "shutdown", restore], check=True, timeout=90)


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
