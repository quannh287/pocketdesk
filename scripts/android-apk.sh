#!/bin/sh
# Builds the debug APK and installs it on every attached adb device (none attached: just builds).
#   android-apk.sh            build + install
#   android-apk.sh --core     rebuild the Rust core first (needed after changes under core/)
#   android-apk.sh --release  assembleRelease instead of debug
set -eu
cd "$(dirname "$0")/.."
VARIANT=debug
for a in "$@"; do
  case "$a" in
    --core) scripts/android-core.sh ;;
    --release) VARIANT=release ;;
    *) echo "usage: $0 [--core] [--release]" >&2; exit 2 ;;
  esac
done
cd apps/android
# A local debug build must outrank whatever release the phone already has, or adb refuses it as a downgrade.
case "$VARIANT" in debug) ./gradlew assembleDebug -PversionCode=99999 ;; release) ./gradlew assembleRelease ;; esac
APK=$(ls -t app/build/outputs/apk/"$VARIANT"/*.apk | head -1)
echo "built $APK"

command -v adb >/dev/null || { echo "adb not on PATH, skipping install"; exit 0; }
# Column 1 of every line after the header is a serial; "device" filters out offline/unauthorized ones.
DEVICES=$(adb devices | awk 'NR > 1 && $2 == "device" { print $1 }')
[ -n "$DEVICES" ] || { echo "no adb device, skipping install"; exit 0; }
for d in $DEVICES; do
  echo "installing on $d"
  # -d: the installed build may carry a higher versionCode (CI release), which blocks a plain -r.
  adb -s "$d" install -r -d "$APK" ||
    echo "install failed on $d; a signature or ABI mismatch needs: adb -s $d uninstall dev.pocketdesk.app (wipes pairing)" >&2
done
