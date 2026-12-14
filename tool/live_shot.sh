#!/usr/bin/env bash
# Live capture with hard evidence: prints the window id, the frame size, and the
# md5 of the shot, so a stale image can never pass as a fresh one.
#   ./tool/live_shot.sh <tab> <name>
set -u
cd "$(dirname "$0")/.." || exit 1
export DISPLAY=:97
[ -e /tmp/.X11-unix/X97 ] || { Xvfb :97 -screen 0 430x932x24 -nolisten tcp >/tmp/xvfb97.log 2>&1 & sleep 2; }

pkill -x ledgercalc >/dev/null 2>&1
sleep 2
pgrep -x ledgercalc && { echo "old app still alive"; exit 1; }

TAB="${1:-0}"
NAME="${2:-shot}"

./build/linux/x64/debug/bundle/ledgercalc >/tmp/lc.log 2>&1 &
APP=$!
echo "started pid=$APP"

WIN=""
for i in $(seq 1 80); do
  WIN=$(xdotool search --onlyvisible --pid "$APP" 2>/dev/null | head -1)
  [ -n "$WIN" ] && { echo "window=$WIN after ${i} polls"; break; }
  sleep 0.5
done
[ -z "$WIN" ] && { echo "NO WINDOW"; pkill -x ledgercalc; exit 1; }

sleep 8
if [ "$TAB" != "0" ]; then
  xdotool mousemove $((68 + 99 * TAB)) 893
  sleep 0.5
  xdotool click 1
  sleep 3
fi

OUT="/tmp/live-$NAME.png"
import -display :97 -window root "$OUT"
echo "captured $OUT"
identify "$OUT"
md5sum "$OUT"
pkill -x ledgercalc >/dev/null 2>&1
