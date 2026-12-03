#!/usr/bin/env bash
# Takes the Apple Watch App Store screenshot: the watch app's sample summary (--demo, Debug builds only) on a
# 46mm watch simulator, saved as <out>/he/appstore-7-watch.png.
# Usage: scripts/watch-appstore-screenshot.sh <derived-data-path> <screenshots-dir>
set -euo pipefail
derived="${1:?derived data path}"
out="${2:?screenshots dir}"
root="$(cd "$(dirname "$0")/.." && pwd)"

app=$(find "$derived/Build/Products" -maxdepth 2 -path "*watchsimulator*" -name "*.app" 2>/dev/null | head -1 || true)
if [ -z "$app" ]; then
  (cd "$root/ios/App" && xcodebuild -project SmartHomeWellness.xcodeproj -target SmartHomeWellnessWatch -configuration Debug \
    -sdk watchsimulator SYMROOT="$derived/WatchBuild" CODE_SIGNING_ALLOWED=NO build >&2)
  app=$(find "$derived/WatchBuild" -maxdepth 2 -path "*watchsimulator*" -name "*.app" | head -1)
fi
[ -n "$app" ] || { echo "The watch app was not built" >&2; exit 1; }
bundle=$(/usr/libexec/PlistBuddy -c "Print :CFBundleIdentifier" "$app/Info.plist")

# A watch size App Store Connect accepts: 46mm Series 11/10 (416x496), Ultra 2 (410x502) or 45mm Series 9 (396x484).
UDID=$(xcrun simctl list devices available --json | python3 -I -c '
import json, re, sys
devices = json.load(sys.stdin)["devices"]
preferred = [r"Apple Watch Series 11 \(46mm\)$", r"Apple Watch Series 10 \(46mm\)$", r"Apple Watch Ultra 2 \(49mm\)$", r"Apple Watch Series 9 \(45mm\)$"]
def version(runtime):
    return [int(n) for n in re.findall(r"\d+", runtime.rsplit("watchOS", 1)[-1])]
for pattern in preferred:
    choices = [(version(r), d["udid"]) for r, items in devices.items() if "watchOS" in r for d in items if re.search(pattern, d["name"])]
    if choices:
        print(max(choices)[1]); break
else:
    sys.exit("No suitable Apple Watch simulator is available")
')
xcrun simctl boot "$UDID" 2>/dev/null || true
xcrun simctl bootstatus "$UDID" -b >&2
xcrun simctl status_bar "$UDID" override --time "9:41" >&2 2>/dev/null || true
xcrun simctl install "$UDID" "$app"
xcrun simctl launch "$UDID" "$bundle" --demo >&2
sleep 12
mkdir -p "$out/he"
xcrun simctl io "$UDID" screenshot "$out/he/appstore-7-watch.png" >&2
python3 -I -c '
import struct, sys
with open(sys.argv[1], "rb") as f:
    head = f.read(24)
w, h = struct.unpack(">II", head[16:24])
print(f"watch screenshot {w}x{h}")
if (w, h) not in {(416, 496), (410, 502), (396, 484), (422, 514), (368, 448)}:
    sys.exit(f"unexpected watch screenshot size {w}x{h}")
' "$out/he/appstore-7-watch.png"
