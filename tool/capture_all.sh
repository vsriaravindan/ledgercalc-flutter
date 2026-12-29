#!/usr/bin/env bash
# Full capture pass: every screen, plus one interaction each.
#   ./tool/capture_all.sh
set -u
cd "$(dirname "$0")/.." || exit 1
export DISPLAY=:97
if [ ! -e /tmp/.X11-unix/X97 ]; then
  Xvfb :97 -screen 0 430x932x24 -nolisten tcp >/tmp/xvfb97.log 2>&1 &
  sleep 2
fi
mkdir -p tool/shots
pkill -x ledgercalc >/dev/null 2>&1
sleep 1

boot() {
  pkill -x ledgercalc >/dev/null 2>&1
  sleep 0.8
  ./build/linux/x64/debug/bundle/ledgercalc >/tmp/ledgercalc-run.log 2>&1 &
  sleep "${1:-12}"
}
shot() { import -display :97 -window root "tool/shots/$1.png"; identify "tool/shots/$1.png" | sed 's/^/  /'; }
click() { xdotool mousemove "$1" "$2"; sleep 0.2; xdotool click 1; sleep "${3:-1.2}"; }
type_text() { xdotool type --delay 60 "$1"; sleep 0.5; }
key() { xdotool key "$1"; sleep 0.4; }
dock() { click $((68 + 99 * $1)) 893 "${2:-1.5}"; }

echo "1/7 ledger"
boot 13
shot 01-ledger

echo "2/7 ledger scrolled (activity list)"
xdotool mousemove 215 700
for i in 1 2 3 4 5 6; do xdotool click 5; sleep 0.12; done
sleep 1.2
shot 02-ledger-activity

echo "3/7 entry sheet + typing"
boot 12
click 215 817 1.8
click 200 300 0.8          # amount field
type_text "348.50"
click 120 520 1.0          # a category chip
shot 03-entry-sheet

echo "4/7 calculator"
boot 12
dock 1 1.6
shot 04-calculator
for k in 1 2 3 4 '*' 5; do :; done
click 45 545 0.3; click 122 545 0.3; click 199 545 0.3
click 199 483 0.3; click 276 482 0.3; click 199 483 0.3; click 45 482 0.3
shot 05-calculator-typed
click 300 800 1.4          # equals
shot 06-calculator-equals

echo "5/7 insights"
boot 12
dock 2 1.8
shot 07-insights

echo "6/7 settings"
boot 12
dock 3 1.8
shot 08-settings

echo "7/7 search"
boot 12
click 398 58 1.2
type_text "rent"
sleep 1.4
shot 09-search

pkill -x ledgercalc >/dev/null 2>&1
echo "done -> tool/shots"
