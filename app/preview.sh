#!/bin/bash
# Знімає екрани застосунку в симуляторі. Картинки друкує в журнал як base64.
set -euo pipefail
cd "$(dirname "$0")"
rm -rf build/sim && mkdir -p build/sim/Preview.app
(cd ../viewer && npm ci --silent && node bundle.mjs ../app/build/sim/Preview.app/viewer.html)
SOURCES=$(ls Sources/App/*.swift | grep -vE 'Main|ScanSession')
xcrun --sdk iphonesimulator swiftc -target "$(uname -m)-apple-ios17.0-simulator" -swift-version 5 -Onone \
  -parse-as-library -module-name ApartmentScanner Sources/Core/*.swift $SOURCES Preview/*.swift \
  -o build/sim/Preview.app/ApartmentScanner
plutil -convert binary1 Info.plist -o build/sim/Preview.app/Info.plist
plutil -replace CFBundleSupportedPlatforms -json '["iPhoneSimulator"]' build/sim/Preview.app/Info.plist
codesign --force --sign - build/sim/Preview.app
ID=$(xcrun simctl list devices available -j | python3 -c 'import json,sys; print([d["udid"] for r,v in json.load(sys.stdin)["devices"].items() if "iOS" in r for d in v if d["name"].startswith("iPhone") and "SE" not in d["name"]][0])')
xcrun simctl bootstatus "$ID" -b >/dev/null
xcrun simctl install "$ID" build/sim/Preview.app
for screen in ${SCREENS:-home prepare scan mirror find check plan cloud cloud2 cloud3 home2 wall door pdf viewer room}; do
  SIMCTL_CHILD_SCREEN=$screen xcrun simctl launch --terminate-running-process "$ID" ua.flat.scanner >/dev/null
  case $screen in photos) sleep 130 ;; photos2) sleep 230 ;; viewer|room) sleep 75 ;; *) sleep 30 ;; esac
  xcrun simctl io "$ID" screenshot "build/sim/$screen.png" >/dev/null 2>&1
  sips -Z 844 -s format jpeg -s formatOptions 60 "build/sim/$screen.png" --out "build/sim/$screen.jpg" >/dev/null
  echo "IMG $screen $(base64 -i "build/sim/$screen.jpg" | tr -d '\n')"
done
