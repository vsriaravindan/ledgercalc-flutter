#!/usr/bin/env bash
# All-months view and the back button, on the running app.
set -u
cd "$(dirname "$0")/.." || exit 1
export DISPLAY=:98
[ -e /tmp/.X11-unix/X98 ] || { Xvfb :98 -screen 0 430x932x24 -nolisten tcp >/tmp/xvfb98.log 2>&1 & sleep 2; }
mkdir -p tool/shots/v74
OUT=tool/shots/v74

shot()  { sleep "${2:-0.9}"; import -display :98 -window root "$OUT/$1.png"; echo "captured $1"; }
click() { xdotool mousemove "$1" "$2"; sleep 0.25; xdotool click 1; sleep "${3:-1.2}"; }

pkill -x ledgercalc >/dev/null 2>&1
sleep 1
./build/linux/x64/debug/bundle/ledgercalc >/tmp/ledgercalc-v74b.log 2>&1 &
sleep 14

# All months chip (leftmost of the month strip).
click 55 600 1.8
shot 05-all-months

# Insights tab, then one back press must land on the Ledger.
click 265 890 1.6
shot 06-insights
xdotool key Escape 2>/dev/null || true
# The Android back button on desktop is a window-level pop; simulate through the
# accessibility escape path the shell listens on.
xdotool key alt+Left 2>/dev/null || true
sleep 1.2
shot 07-after-back

pkill -x ledgercalc >/dev/null 2>&1
ls "$OUT" | sed 's/^/  /'
