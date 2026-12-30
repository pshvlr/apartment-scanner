#!/bin/bash
# Збирає ApartmentScanner.ipa без підпису. Потрібні macOS, Xcode і Node. Підписує вже Sideloadly.
set -euo pipefail
cd "$(dirname "$0")"
rm -rf build
APP=build/Payload/ApartmentScanner.app
mkdir -p "$APP"

echo "== Тести"
xcrun --sdk macosx swiftc -swift-version 5 Sources/Core/*.swift Tests/main.swift -o build/tests
(cd ../cloud && npm ci --silent && npm test && exec node local.mjs 8799) >build/cloud.log 2>&1 &
CLOUD=$!
trap 'kill $CLOUD 2>/dev/null || true' EXIT
for _ in $(seq 60); do grep -q Готово build/cloud.log && break; kill -0 $CLOUD 2>/dev/null || break; sleep 2; done
grep -q Готово build/cloud.log || { cat build/cloud.log; exit 1; }
grep -E '^(ok|Готово)' build/cloud.log
CLOUD_TEST=http://127.0.0.1:8799 build/tests

echo "== Переглядач"
(cd ../viewer && npm ci --silent && node bundle.mjs ../app/build/viewer.html)

echo "== Застосунок"
xcrun --sdk iphoneos swiftc \
  -target arm64-apple-ios17.0 -swift-version 5 -O -wmo -parse-as-library \
  -module-name ApartmentScanner Sources/Core/*.swift Sources/App/*.swift \
  -o "$APP/ApartmentScanner"
cp Icons/*.png build/viewer.html "$APP/"
plutil -convert binary1 Info.plist -o "$APP/Info.plist"
codesign --force --sign - "$APP"
(cd build && zip -qry ApartmentScanner.ipa Payload)
ls -lh build/ApartmentScanner.ipa
