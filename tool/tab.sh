#!/usr/bin/env bash
# Screenshot one tab from a cold start.
#   ./tool/tab.sh <0|1|2|3> <name> [settle_seconds]
#
# Two traps this exists to avoid:
#  * `import -window root` grabs whatever is on the display, including a window
#    from a previous run that has not died yet, so the old app is killed and
#    waited on before a new one starts.
#  * boot takes ~18s here; screenshotting before the window exists captures a
#    half-drawn or absent window, which looks like a stale image.
set -u
cd "$(dirname "$0")/.." || exit 1
export DISPLAY=:97
[ -e /tmp/.X11-unix/X97 ] || { Xvfb :97 -screen 0 430x932x24 -nolisten tcp >/tmp/xvfb97.log 2>&1 & sleep 2; }
mkdir -p tool/shots

pkill -x ledgercalc >/dev/null 2>&1
for _ in $(seq 1 20); do pgrep -x ledgercalc >/dev/null || break; sleep 0.3; done

./build/linux/x64/debug/bundle/ledgercalc >/tmp/ledgercalc-run.log 2>&1 &
APP=$!

# Wait for the real window rather than guessing a sleep.
WIN=""
for _ in $(seq 1 90); do
  WIN=$(xdotool search --onlyvisible --pid "$APP" 2>/dev/null | head -1)
  [ -n "$WIN" ] && break
  sleep 0.5
done
if [ -z "$WIN" ]; then echo "no window after 45s"; pkill -x ledgercalc; exit 1; fi

sleep "${3:-6}"   # let the first frames paint and fonts load

if [ "$1" != "0" ]; then
  xdotool mousemove $((68 + 99 * $1)) 893
  sleep 0.4
  xdotool click 1
  sleep 2.5
fi

import -display :97 -window root "tool/shots/$2.png"
identify "tool/shots/$2.png" | sed 's/^/  /'
pkill -x ledgercalc >/dev/null 2>&1
