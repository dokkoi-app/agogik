#!/bin/bash
# App Store screenshots: builds for the simulator and captures the 6 compositions in English and Japanese,
# on the largest iPhone (6.9") and the 13" iPad. Output: tools/screenshots/<lang>/<iphone|ipad>/<n>.png
set -euo pipefail
cd "$(dirname "$0")/.."
BUNDLE=com.agogik.Agogik
OUT="$(pwd)/tools/screenshots"   # absolute: simctl resolves paths on its own side
rm -rf "$OUT" && mkdir -p "$OUT"
xcodebuild -project Agogik.xcodeproj -scheme Agogik -configuration Debug -sdk iphonesimulator \
  -destination "generic/platform=iOS Simulator" -derivedDataPath build/sim build -quiet
APP="$(pwd)/build/sim/Build/Products/Debug-iphonesimulator/Agogik.app"

pick() {  # newest available device whose name matches $1
  xcrun simctl list devices available -j | /usr/bin/python3 -c '
import json, sys, re
pat = re.compile(sys.argv[1])
best = None
for runtime, devs in json.load(sys.stdin)["devices"].items():
    if "iOS" not in runtime: continue
    ver = [int(x) for x in re.findall(r"\d+", runtime.split("iOS")[-1])]
    for d in devs:
        if pat.search(d["name"]) and (best is None or (ver, d["name"]) > best[0]):
            best = ((ver, d["name"]), d["udid"])
print(best[1] if best else "")' "$1"
}

shoot() {  # udid folder
  local UDID=$1 DEV=$2
  xcrun simctl boot "$UDID" 2>/dev/null || true
  xcrun simctl bootstatus "$UDID" -b >/dev/null
  xcrun simctl status_bar "$UDID" override --time 9:41 --dataNetwork wifi --wifiBars 3 --cellularBars 4 --batteryState discharging --batteryLevel 100 || true
  xcrun simctl install "$UDID" "$APP"
  for L in en ja; do
    mkdir -p "$OUT/$L/$DEV"
    LOCALE=$([ "$L" = ja ] && echo ja_JP || echo en_US)
    for N in 1 2 3 4 5 6; do
      xcrun simctl launch --terminate-running-process "$UDID" "$BUNDLE" -AgogikScreenshot "$N" -AppleLanguages "($L)" -AppleLocale "$LOCALE" >/dev/null
      sleep 5
      xcrun simctl io "$UDID" screenshot --mask=ignored "$OUT/$L/$DEV/$N.png" >/dev/null
    done
  done
  if [ "$DEV" = iphone ]; then   # the Teacher plan screen, for App Review (not shown on the store)
    xcrun simctl launch --terminate-running-process "$UDID" "$BUNDLE" -AgogikScreenshot 7 -AppleLanguages "(en)" -AppleLocale en_US >/dev/null
    sleep 4
    xcrun simctl io "$UDID" screenshot --mask=ignored "$OUT/review-plan.png" >/dev/null
  fi
  xcrun simctl shutdown "$UDID" || true
  if [ "$DEV" = iphone ]; then swift "$(pwd)/tools/cover-island.swift" "$OUT"/*/iphone/*.png; fi
}

IPHONE=$(pick "iPhone.*Pro Max")
IPAD=$(pick "iPad Pro.*13")
[ -n "$IPHONE" ] && shoot "$IPHONE" iphone || echo "no Pro Max simulator found"
[ -n "$IPAD" ] && shoot "$IPAD" ipad || echo "no 13-inch iPad Pro simulator found"
echo "screenshots in $OUT"
