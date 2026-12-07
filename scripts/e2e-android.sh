#!/bin/sh
# Connection e2e against a real phone over Wi-Fi/mDNS (USB forward off): pairing from scratch,
# screen-off reconnect, Wi-Fi toggle, hard process kill. Needs one adb device on the Mac's network.
# Usage: scripts/e2e-android.sh   (installs nothing; build and install the debug APK first)
set -u
cd "$(dirname "$0")/../core"
PKG=dev.pocketdesk.app
DIR=$(mktemp -d)
LOG="$DIR/hostd.log"
FAILED=0

cargo build -q -p pocketdesk-host --example hostd
HOSTD=target/debug/examples/hostd

connections() { grep -c '^Connected' "$LOG"; }
start_host() { "$HOSTD" --dir "$DIR/data" --no-usb "$@" >>"$LOG" 2>&1 & HOST_PID=$!; }
# wait_connected <count before> <label> <timeout s>
wait_connected() {
  t=0
  while [ "$t" -lt "$3" ]; do
    [ "$(connections)" -gt "$1" ] && { echo "PASS $2 (${t}s)"; return; }
    sleep 1; t=$((t + 1))
  done
  echo "FAIL $2 (no connection in $3 s)"; FAILED=1
}
cleanup() { kill "$HOST_PID" 2>/dev/null; rm -rf "$DIR"; }
trap cleanup EXIT

adb shell pm clear "$PKG" >/dev/null
adb shell pm grant "$PKG" android.permission.POST_NOTIFICATIONS 2>/dev/null
adb shell am start -n "$PKG/dev.pocketdesk.MainActivity" >/dev/null
sleep 4

start_host --pair
sleep 3
INVITE=$(grep -A1 '^invite' "$LOG" | tail -1)
adb shell am start -n "$PKG/dev.pocketdesk.MainActivity" --es invite "'$INVITE'" >/dev/null
wait_connected 0 "pair from scratch over Wi-Fi" 30

adb shell input keyevent KEYCODE_HOME; adb shell input keyevent KEYCODE_SLEEP; sleep 2
kill "$HOST_PID"; sleep 1
n=$(connections); start_host
wait_connected "$n" "host restart, phone screen off and app in background" 30

n=$(connections)
adb shell svc wifi disable; sleep 8; adb shell svc wifi enable
wait_connected "$n" "Wi-Fi off and on" 60

n=$(connections)
adb shell am crash "$PKG"
wait_connected "$n" "phone process killed, service restarts the listener" 60

adb shell input keyevent KEYCODE_WAKEUP
[ "$FAILED" -eq 0 ] && echo "ALL PASS" || { echo "SOME FAILED"; exit 1; }
