#!/bin/sh
# Builds PocketDesk.app (Rust core linked statically) and installs it to /Applications.
# Usage: scripts/macos-app.sh [--no-install]
set -eu
ROOT=$(cd "$(dirname "$0")/.." && pwd)
OUT="$ROOT/apps/macos/build"
APP="$OUT/PocketDesk.app"
# `--match 'v*'` skips the core-ffi-v* release tags, which otherwise win `describe` and land in the
# app's version. CFBundleShortVersionString takes 1–3 integers only, so the suffix goes to the build.
DESCRIBE=$(git -C "$ROOT" describe --tags --match 'v*' 2>/dev/null || echo v0.1.0)
VERSION=$(printf %s "${DESCRIBE#v}" | cut -d- -f1)
BUILD=$(git -C "$ROOT" rev-list --count HEAD 2>/dev/null || echo 1)

# Without this cargo targets the build machine's macOS and ld warns the app may not launch on 26.
export MACOSX_DEPLOYMENT_TARGET=26.0
# With a deployment target set, rustc's default strip makes proc-macro dylibs fail dlopen ("mis-aligned LINKEDIT") on the macOS 27 linker.
export CARGO_PROFILE_RELEASE_STRIP=none
"$ROOT/scripts/macos-core.sh"
cd "$ROOT/apps/macos"
swift build -c release
BIN=$(swift build -c release --show-bin-path)

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN/FocusDesk" "$APP/Contents/MacOS/PocketDesk"
# The agent surface ships with the app so Settings can register it without a Rust toolchain.
cargo build --release --manifest-path "$ROOT/core/Cargo.toml" -p pocketdesk-cli
cp "$ROOT/core/target/release/deskctl" "$APP/Contents/MacOS/deskctl"
# Bundle.module looks in Bundle.main.resourceURL first.
cp -R "$BIN/FocusDesk_FocusDesk.bundle" "$BIN/FocusDesk_SoundKit.bundle" "$APP/Contents/Resources/"
# SwiftUI looks strings up in Bundle.main, not in the SwiftPM resource bundle, so the catalog is compiled next to the executable.
xcrun xcstringstool compile Sources/FocusDesk/Localizable.xcstrings --output-directory "$APP/Contents/Resources"

SET="$OUT/AppIcon.iconset"
rm -rf "$SET" && mkdir -p "$SET"
for s in 16 32 128 256 512; do
  sips -z $s $s Sources/FocusDesk/Resources/AppIcon.png --out "$SET/icon_${s}x${s}.png" >/dev/null
  sips -z $((s * 2)) $((s * 2)) Sources/FocusDesk/Resources/AppIcon.png --out "$SET/icon_${s}x${s}@2x.png" >/dev/null
done
iconutil -c icns "$SET" -o "$APP/Contents/Resources/AppIcon.icns"
rm -rf "$SET"

cat >"$APP/Contents/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleDevelopmentRegion</key><string>vi</string>
  <key>CFBundleIdentifier</key><string>dev.pocketdesk.mac</string>
  <key>CFBundleName</key><string>PocketDesk</string>
  <key>CFBundleDisplayName</key><string>PocketDesk</string>
  <key>CFBundleExecutable</key><string>PocketDesk</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>$VERSION</string>
  <key>CFBundleVersion</key><string>$BUILD</string>
  <key>CFBundleGetInfoString</key><string>$DESCRIBE</string>
  <key>CFBundleURLTypes</key><array><dict>
    <key>CFBundleURLName</key><string>dev.pocketdesk.mac</string>
    <key>CFBundleURLSchemes</key><array><string>pocketdesk</string><string>soundbar</string></array>
  </dict></array>
  <key>LSMinimumSystemVersion</key><string>26.0</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSLocalNetworkUsageDescription</key><string>PocketDesk nói chuyện với điện thoại đã ghép trong cùng mạng Wi-Fi.</string>
  <key>NSBonjourServices</key><array><string>_pocketdesk._tcp</string></array>
</dict>
</plist>
EOF

# Ad-hoc signature: enough for SMAppService and for running on this Mac, not for distribution.
codesign --force --sign - "$APP"
echo "Built $APP"

[ "${1:-}" = "--no-install" ] && exit 0
osascript -e 'quit app id "dev.pocketdesk.mac"' 2>/dev/null || true
# quit is async; removing the bundle while the app still runs leaves a half-deleted install.
for _ in $(seq 50); do pgrep -qx PocketDesk || break; sleep 0.2; done
rm -rf /Applications/PocketDesk.app
ditto "$APP" /Applications/PocketDesk.app
echo "Installed /Applications/PocketDesk.app"
