#!/bin/sh
# Builds Gargantua.saver, a screen saver that runs without the app, and installs it for this user.
# Usage: scripts/macos-saver.sh [--no-install]
set -eu
ROOT=$(cd "$(dirname "$0")/.." && pwd)
SAVER="$ROOT/apps/macos/build/Gargantua.saver"
cd "$ROOT/apps/macos"
rm -rf "$SAVER"
mkdir -p "$SAVER/Contents/MacOS"
HOST=Sources/FocusDesk/Host
xcrun swiftc -O -wmo -swift-version 6 -target arm64-apple-macos26.0 -module-name Gargantua -emit-library -Xlinker -bundle \
  -o "$SAVER/Contents/MacOS/Gargantua" Saver/GargantuaView.swift \
  "$HOST/SkyRenderer.swift" "$HOST/SkyShader.swift" "$HOST/BlackHole.swift" "$HOST/SolarSystem.swift" "$HOST/Surface.swift" "$HOST/MilkyWay.swift"
cat >"$SAVER/Contents/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleIdentifier</key><string>dev.pocketdesk.gargantua</string>
  <key>CFBundleName</key><string>Gargantua</string>
  <key>CFBundleExecutable</key><string>Gargantua</string>
  <key>CFBundlePackageType</key><string>BNDL</string>
  <key>CFBundleShortVersionString</key><string>1.0</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>LSMinimumSystemVersion</key><string>26.0</string>
  <key>NSPrincipalClass</key><string>GargantuaView</string>
</dict>
</plist>
EOF
codesign --force --sign - "$SAVER"
echo "Built $SAVER"

[ "${1:-}" = "--no-install" ] && exit 0
DEST="$HOME/Library/Screen Savers"
mkdir -p "$DEST"
rm -rf "$DEST/Gargantua.saver"
ditto "$SAVER" "$DEST/Gargantua.saver"
# It outlives the screen saver with the old code still loaded.
pkill -x legacyScreenSaver || true
echo "Installed $DEST/Gargantua.saver; choose it in System Settings > Wallpaper > Screen Saver"
