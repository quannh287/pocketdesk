#!/bin/sh
# Refreshes apps/macos/Sources/FocusDesk/Localizable.xcstrings from the Swift sources.
# Run after adding or changing user-visible text; Xcode only does this on its own for app targets, not for SwiftPM.
set -eu
ROOT=$(cd "$(dirname "$0")/.." && pwd)
CATALOG="$ROOT/apps/macos/Sources/FocusDesk/Localizable.xcstrings"
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
mkdir -p "$TMP/mac" "$TMP/ios"
cd "$ROOT/apps/macos"

# Both builds are needed: `#if os(iOS)` code is invisible to the macOS compile and the reverse.
swift build --scratch-path "$TMP/mac-build" \
  -Xswiftc -emit-localized-strings -Xswiftc -emit-localized-strings-path -Xswiftc "$TMP/mac" >/dev/null
xcodebuild -scheme FocusDesk -destination 'generic/platform=iOS Simulator' -derivedDataPath "$TMP/ios-build" \
  CODE_SIGNING_ALLOWED=NO OTHER_SWIFT_FLAGS="-emit-localized-strings -emit-localized-strings-path $TMP/ios" build >/dev/null

# The generated FFI binding and SwiftPM's resource accessor carry no UI text.
DATA=$(ls "$TMP"/mac/*.stringsdata "$TMP"/ios/*.stringsdata | grep -v 'pocketdesk_host_ffi\|resource_bundle_accessor')
# shellcheck disable=SC2086
xcrun xcstringstool sync "$CATALOG" --stringsdata $DATA

# `compile` skips entries without a value, so the source language would get no vi.lproj; writing it out keeps one in every build.
/usr/bin/python3 -I - "$CATALOG" <<'EOF'
import json, sys
p = sys.argv[1]
c = json.load(open(p, encoding='utf-8'))
c['strings'].pop('', None)
for key, entry in c['strings'].items():
    unit = entry.setdefault('localizations', {}).setdefault('vi', {}).setdefault('stringUnit', {'value': key})
    unit['state'] = 'translated'
with open(p, 'w', encoding='utf-8') as f:
    json.dump(c, f, ensure_ascii=False, indent=2, separators=(',', ' : '))
    f.write('\n')
EOF
echo "Synced $CATALOG"
