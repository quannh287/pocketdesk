#!/bin/sh
# Drives the Android app by test id (docs/ui-test-ids.md).
#   android-ui.sh dump              list ids on screen with their label/state
#   android-ui.sh tap <id>          tap the element
#   android-ui.sh type <id> <text>  tap the field, then type (no spaces: use %s)
set -eu
ADB="adb${ANDROID_SERIAL:+ -s $ANDROID_SERIAL}"
dump() { $ADB shell uiautomator dump /sdcard/ui.xml >/dev/null 2>&1 && $ADB exec-out cat /sdcard/ui.xml; }
find_center() { # prints "x y" for the element with this resource-id
  dump | python3 -I -c '
import re, sys
xml = sys.stdin.read()
for m in re.finditer(r"<node [^>]*>", xml):
    n = m.group(0)
    if re.search(r"resource-id=\"%s\"" % re.escape(sys.argv[1]), n):
        b = re.search(r"bounds=\"\[(\d+),(\d+)\]\[(\d+),(\d+)\]\"", n).groups()
        x1, y1, x2, y2 = map(int, b); print((x1 + x2) // 2, (y1 + y2) // 2); sys.exit(0)
sys.exit("no element with id " + sys.argv[1])' "$1"
}
case "${1:-}" in
  dump) dump | python3 -I -c '
import re, sys
for n in re.findall(r"<node [^>]*>", sys.stdin.read()):
    rid = re.search(r"resource-id=\"([^\"]*)\"", n).group(1)
    if "." in rid and not rid.startswith("android:"):
        d = re.search(r"content-desc=\"([^\"]*)\"", n).group(1)
        s = re.search(r"state-description=\"([^\"]*)\"", n)
        print(rid, "|", d, "|", s.group(1) if s else "")' ;;
  tap) set -- $(find_center "$2"); $ADB shell input tap "$1" "$2" ;;
  type) c=$(find_center "$2"); set -- $c "$3"; $ADB shell input tap "$1" "$2"; sleep 0.5; $ADB shell input text "$3" ;;
  *) echo "usage: $0 dump | tap <id> | type <id> <text>" >&2; exit 2 ;;
esac
