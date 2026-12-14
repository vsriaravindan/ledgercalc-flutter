#!/usr/bin/env bash
# Screenshot the Linux desktop build at exactly the app window's size.
#
# The window is fixed at 430x932 (linux/runner/my_application.cc). Capturing a
# larger X screen leaves a band of empty desktop below the app, which reads as
# "the dock is floating" in a screenshot even when it is pinned — so the X
# screen is created at the window size and nothing else can appear in frame.
#   ./tool/phone_shot.sh <out-prefix> [width] [height]
set -u
cd "$(dirname "$0")/.." || exit 1
PREFIX="${1:-shot}"
W="${2:-430}"
H="${3:-932}"

export DISPLAY=:98
if [ ! -e /tmp/.X11-unix/X98 ]; then
  Xvfb :98 -screen 0 "${W}x${H}x24" -nolisten tcp >/tmp/xvfb98.log 2>&1 &
  sleep 2
fi

pkill -x ledgercalc >/dev/null 2>&1
sleep 1
./build/linux/x64/debug/bundle/ledgercalc >/tmp/ledgercalc-98.log 2>&1 &
sleep "${WAIT:-12}"
mkdir -p tool/shots
import -display :98 -window root "tool/shots/${PREFIX}.png"
identify "tool/shots/${PREFIX}.png" | sed 's/^/  /'
pkill -x ledgercalc >/dev/null 2>&1
