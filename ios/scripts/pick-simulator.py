#!/usr/bin/env python3
"""Print the UDID of the simulator CI should test on: pick-simulator.py iPhone|iPad

Macs come with several iOS versions, listed in no useful order, and GitHub's and Namespace's differ. This picks the
newest one the selected Xcode's SDK covers, so both test on the same iOS, and always the 13-inch iPad Pro when there is
one. iPhone Duo is left out, as its layouts need their own checks.
"""
import json
import re
import subprocess
import sys


def version(text):
    return tuple(int(part) for part in text.split(".")[:2])


def pick(devices, kind, sdk):
    """The first available device of this kind on the newest iOS up to sdk, or else on the oldest one after it."""
    found = []
    for runtime, group in devices.items():
        # Ends after the version: iOS-27-2-iPhone19-4 is a separate runtime, only for iPhone Duo.
        match = re.search(r"\.iOS-(\d+)-(\d+)$", runtime)
        names = [d for d in group if d["name"].startswith(kind) and "Duo" not in d["name"]]
        if match and names:
            device = next((d for d in names if d["name"].startswith("iPad Pro 13")), names[0])
            found.append(((int(match[1]), int(match[2])), device))
    if not found:
        raise SystemExit(f"No {kind} simulator is available on this Mac.")
    covered = [item for item in found if item[0] <= sdk]
    return max(covered, key=lambda item: item[0]) if covered else min(found, key=lambda item: item[0])


if __name__ == "__main__":
    if len(sys.argv) != 2 or sys.argv[1] not in ("iPhone", "iPad"):
        raise SystemExit("usage: pick-simulator.py iPhone|iPad")
    listed = subprocess.check_output(["xcrun", "simctl", "list", "devices", "available", "-j"])
    sdk = subprocess.check_output(["xcrun", "--sdk", "iphonesimulator", "--show-sdk-version"], text=True)
    ios, device = pick(json.loads(listed)["devices"], sys.argv[1], version(sdk.strip()))
    print(f"Testing on {device['name']}, iOS {ios[0]}.{ios[1]}", file=sys.stderr)
    print(device["udid"])
