#!/usr/bin/env bash
# Photograph select mode on the running app: long-press a row, tick a second,
# and the confirmation. Coordinates are for the fixed 430x932 window.
set -u
cd "$(dirname "$0")/.." || exit 1
export DISPLAY=:98
[ -e /tmp/.X11-unix/X98 ] || { Xvfb :98 -screen 0 430x932x24 -nolisten tcp >/tmp/xvfb98.log 2>&1 & sleep 2; }
mkdir -p tool/shots/v74
OUT=tool/shots/v74

shot()  { sleep "${2:-0.9}"; import -display :98 -window root "$OUT/$1.png"; echo "captured $1"; }
click() { xdotool mousemove "$1" "$2"; sleep 0.25; xdotool click 1; sleep "${3:-1.0}"; }
hold()  { xdotool mousemove "$1" "$2"; sleep 0.3; xdotool mousedown 1; sleep "${3:-1.0}"; xdotool mouseup 1; sleep "${4:-1.0}"; }

pkill -x ledgercalc >/dev/null 2>&1
sleep 1
./build/linux/x64/debug/bundle/ledgercalc >/tmp/ledgercalc-v74.log 2>&1 &
sleep 14

shot 01-ledger

# Long-press the first entry -> select bar appears, nothing ticked.
hold 200 "${1:-470}" 1.0 1.2
shot 02-select-mode

# Tick that row, then the one below it.
click 200 "${1:-470}" 0.7
click 200 "${2:-560}" 0.7
shot 03-two-ticked

# Delete -> confirmation naming the count.
click 355 806 1.4
shot 04-confirm

pkill -x ledgercalc >/dev/null 2>&1
ls "$OUT" | sed 's/^/  /'
