#!/usr/bin/env bash
# Launch the app on :97 and drive it: click a dock tab, screenshot.
#   ./tool/drive.sh <name> <tabIndex 0-3> [wait]
set -u
cd "$(dirname "$0")/.." || exit 1
export DISPLAY=:97
if [ ! -e /tmp/.X11-unix/X97 ]; then
  Xvfb :97 -screen 0 430x932x24 -nolisten tcp >/tmp/xvfb97.log 2>&1 &
  sleep 2
fi
pkill -x ledgercalc >/dev/null 2>&1
sleep 1
./build/linux/x64/debug/bundle/ledgercalc >/tmp/ledgercalc-run.log 2>&1 &
sleep "${3:-14}"
mkdir -p tool/shots
# dock tab centres (window 430x932 at 0,0; dock inset 16px, 4 equal tabs)
X=$((16 + 50 + 99 * ${2:-0}))
Y=895
xdotool mousemove "$X" "$Y"
sleep 0.2
xdotool click 1
sleep 3
import -display :97 -window root "tool/shots/$1.png"
identify "tool/shots/$1.png"
