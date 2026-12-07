#!/bin/sh
# Builds the iOS app, runs each demo scenario in the simulator and saves screenshots to docs/screenshots.
# Usage: scripts/ios-screenshots.sh [simulator-udid]   (defaults to the booted simulator)
set -eu
cd "$(dirname "$0")/.."
SIM="${1:-$(xcrun simctl list devices booted | sed -n 's/.*(\([0-9A-F-]\{36\}\)) (Booted).*/\1/p' | head -1)}"
APP=dev.pocketdesk.app
OUT=docs/screenshots

(cd apps/ios && xcodegen generate >/dev/null &&
  xcodebuild -project Pocketdesk.xcodeproj -scheme Pocketdesk -destination "platform=iOS Simulator,id=$SIM" \
    -derivedDataPath build build -quiet)
xcrun simctl install "$SIM" apps/ios/build/Build/Products/Debug-iphonesimulator/Pocketdesk.app
xcrun simctl status_bar "$SIM" override --time 9:41 --batteryState charged --batteryLevel 100 --cellularBars 4 --wifiBars 3 >/dev/null

shot() { # name demo tab
  SIMCTL_CHILD_POCKET_DEMO="$2" SIMCTL_CHILD_POCKET_TAB="${3:-focus}" xcrun simctl launch --terminate-running-process "$SIM" "$APP" >/dev/null
  sleep 2
  xcrun simctl io "$SIM" screenshot "$OUT/ios-$1.png" >/dev/null 2>&1
  echo "saved $OUT/ios-$1.png"
}

shot pair pair

shot focus focus focus
shot focus-paused paused focus
shot focus-break break focus
shot focus-lost lost focus
shot todo idle todo
shot todo-empty empty todo
shot todo-add idle add
shot todo-edit idle edit
shot host idle host
shot settings idle settings
shot settings-pair idle pair
shot waiting waiting focus
shot update update focus
