#!/usr/bin/env bash
# Launch the Linux debug build on the virtual display and screenshot it.
#   ./tool/shot.sh <name> [wait_seconds]
# Screenshots land in tool/shots/<name>.png at 460x1000 (a phone-shaped window).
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
APP_PID=$!
sleep "${2:-14}"

mkdir -p tool/shots
import -display :97 -window root "tool/shots/$1.png"
identify "tool/shots/$1.png"
echo "pid=$APP_PID log:"; tail -3 /tmp/ledgercalc-run.log
