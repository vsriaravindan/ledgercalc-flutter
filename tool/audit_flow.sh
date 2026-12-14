#!/usr/bin/env bash
# Click through every screen and button and capture each step, so "is it
# working?" is answered by looking at the result rather than the code.
#   ./tool/audit_flow.sh
# Coordinates are for the fixed 430x932 window in linux/runner/my_application.cc.
set -u
cd "$(dirname "$0")/.." || exit 1
export DISPLAY=:98
[ -e /tmp/.X11-unix/X98 ] || { Xvfb :98 -screen 0 430x932x24 -nolisten tcp >/tmp/xvfb98.log 2>&1 & sleep 2; }
mkdir -p tool/shots/audit
OUT=tool/shots/audit

shot()  { sleep "${2:-0.6}"; import -display :98 -window root "$OUT/$1.png"; }
click() { xdotool mousemove "$1" "$2"; sleep 0.25; xdotool click 1; sleep "${3:-1.2}"; }
tap()   { xdotool mousemove "$1" "$2"; sleep 0.15; xdotool click 1; sleep "${3:-0.4}"; }
scroll(){ xdotool mousemove 215 500; for i in $(seq 1 "${1:-6}"); do xdotool click 5; sleep 0.08; done; sleep 1; }

boot() {
  pkill -x ledgercalc >/dev/null 2>&1
  sleep 1
  ./build/linux/x64/debug/bundle/ledgercalc >/tmp/ledgercalc-audit.log 2>&1 &
  sleep "${1:-13}"
}
dock() { click $((68 + 99 * $1)) 890 1.6; }

boot 13
shot 01-ledger

echo "ledger -> calculator"
dock 1
shot 02-calc-empty
# 7 x 8 =
tap 47 483; tap 122 483; tap 276 480; tap 199 560
shot 03-calc-typing
click 290 637 1.6
shot 04-calc-equals
# an unfinished sum must show NO warning now
tap 47 415; tap 276 480
shot 05-calc-unfinished
dock 0

echo "ledger -> add entry"
click 339 89 1.6
shot 06-entry-sheet
click 200 553 0.5
xdotool type --delay 60 "777.25"; sleep 0.6
shot 07-entry-typed
if [ -n "${SKIP_SAVE:-}" ]; then :; fi
dock 0

echo "ledger -> insights"
dock 2
shot 08-insights
scroll 6
shot 09-insights-lower

echo "ledger -> settings"
dock 3
shot 10-settings
scroll 7
shot 11-settings-share
scroll 6
shot 12-settings-data

echo "settings -> save folder dialog"
# the Save location row sits above Export CSV once scrolled here
click 215 330 1.4
shot 13-folder-dialog
xdotool key Escape; sleep 0.6

echo "settings -> about (version text)"
scroll 8
shot 14-settings-about

echo "back to ledger -> group picker"
dock 0
click 120 90 1.4
shot 15-group-picker
xdotool key Escape; sleep 0.6

echo "ledger -> search"
click 394 39 1.2
xdotool type --delay 60 "rent"; sleep 1.2
shot 16-search
click 394 39 1.0
shot 17-search-cleared

pkill -x ledgercalc >/dev/null 2>&1
echo "--- captured:"
ls "$OUT" | sed 's/^/  /'
