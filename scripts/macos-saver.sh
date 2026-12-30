#!/bin/sh
# Builds Gargantua.saver and SolarSystem.saver, screen savers that run without the app, and installs them for this user.
# Usage: scripts/macos-saver.sh [--no-install]
set -eu
ROOT=$(cd "$(dirname "$0")/.." && pwd)
OUT="$ROOT/apps/macos/build"
DEST="$HOME/Library/Screen Savers"
cd "$ROOT/apps/macos"
HOST=Sources/FocusDesk/Host

# build <module> <name shown> [swiftc flag]...
# Each saver is its own module: macOS loads both into one process, and equal class names would clash.
build() {
  NAME=$1 TITLE=$2
  shift 2
  SAVER="$OUT/$NAME.saver"
  rm -rf "$SAVER"
  mkdir -p "$SAVER/Contents/MacOS"
  xcrun swiftc -O -wmo -swift-version 6 -target arm64-apple-macos26.0 -module-name "$NAME" "$@" -emit-library -Xlinker -bundle \
    -o "$SAVER/Contents/MacOS/$NAME" Saver/SkySaverView.swift \
    "$HOST/SkyRenderer.swift" "$HOST/SkyShader.swift" "$HOST/BlackHole.swift" "$HOST/SolarSystem.swift" "$HOST/Surface.swift" "$HOST/MilkyWay.swift"
  cat >"$SAVER/Contents/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleIdentifier</key><string>dev.pocketdesk.$(echo "$NAME" | tr '[:upper:]' '[:lower:]')</string>
  <key>CFBundleName</key><string>$TITLE</string>
  <key>CFBundleExecutable</key><string>$NAME</string>
  <key>CFBundlePackageType</key><string>BNDL</string>
  <key>CFBundleShortVersionString</key><string>1.0</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>LSMinimumSystemVersion</key><string>26.0</string>
  <key>NSPrincipalClass</key><string>$NAME.SkySaverView</string>
</dict>
</plist>
EOF
  codesign --force --sign - "$SAVER"
  echo "Built $SAVER"
}
build Gargantua Gargantua
build SolarSystem "Solar System" -D SOLAR_SYSTEM

[ "${1:-}" = "--no-install" ] && exit 0
mkdir -p "$DEST"
for NAME in Gargantua SolarSystem; do
  rm -rf "$DEST/$NAME.saver"
  ditto "$OUT/$NAME.saver" "$DEST/$NAME.saver"
done
# It outlives the screen saver with the old code still loaded.
pkill -x legacyScreenSaver || true
echo "Installed to $DEST; choose one in System Settings > Wallpaper > Screen Saver > Other > Show All"
