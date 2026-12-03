#!/usr/bin/env bash
# Boots the largest available iPhone simulator (6.9-inch "Pro Max", the size the App Store asks for) with a clean
# status bar, and prints "udid=<id>" for $GITHUB_OUTPUT.
set -euo pipefail
UDID=$(xcrun simctl list devices available --json | python3 -I -c '
import json, re, sys
devices = json.load(sys.stdin)["devices"]
def version(runtime):
    return [int(n) for n in re.findall(r"\d+", runtime.rsplit("iOS", 1)[-1])]
choices = [(version(runtime), d["name"], d["udid"]) for runtime, items in devices.items() if "iOS" in runtime
           for d in items if re.search(r"iPhone \d+ Pro Max$", d["name"])]
if not choices:
    sys.exit("No iPhone Pro Max simulator is available")
print(max(choices)[2])
')
xcrun simctl boot "$UDID" 2>/dev/null || true
xcrun simctl bootstatus "$UDID" -b >&2
xcrun simctl status_bar "$UDID" override --time "9:41" --dataNetwork wifi --wifiMode active --wifiBars 3 \
  --cellularMode active --cellularBars 4 --batteryState charged --batteryLevel 100 >&2
echo "udid=$UDID"
