#!/usr/bin/env bash
# Drive the app through a named flow and screenshot each step.
#   ./tool/flow.sh <ledger|calc|entry|insights|settings|search>
# Keypad geometry measured from tool/shots/04-calculator.png on a 430x932 window.
set -u
cd "$(dirname "$0")/.." || exit 1
export DISPLAY=:97
[ -e /tmp/.X11-unix/X97 ] || { Xvfb :97 -screen 0 430x932x24 -nolisten tcp >/tmp/xvfb97.log 2>&1 & sleep 2; }
mkdir -p tool/shots
pkill -x ledgercalc >/dev/null 2>&1; sleep 1
./build/linux/x64/debug/bundle/ledgercalc >/tmp/ledgercalc-run.log 2>&1 &
sleep "${WAIT:-12}"

shot()  { import -display :97 -window root "tool/shots/$1.png"; identify "tool/shots/$1.png" | sed 's/^/  /'; }
click() { xdotool mousemove "$1" "$2"; sleep 0.22; xdotool click 1; sleep "${3:-1.0}"; }
dock()  { click $((68 + 99 * $1)) 893 "${2:-1.5}"; }

R1=296; R2=364; R3=432; R4=500; R5=570; R6=637
C1=67;  C2=165; C3=264; C4=362

case "${1:-ledger}" in
  ledger)  shot 01-ledger ;;
  calc)
    dock 1 1.6
    shot 04-calculator
    click $C1 $R4 0.25; click $C2 $R4 0.25; click $C3 $R4 0.25
    click $C4 $R2 0.25; click $C1 $R3 0.9
    shot 05-calculator-typed
    click 290 $R6 1.4
    shot 06-calculator-equals
    ;;
  entry)
    click 339 89 1.8
    click 200 553 0.6
    xdotool type --delay 70 "1234.56"; sleep 0.7
    click 215 757 0.5
    xdotool type --delay 55 "E2E probe entry"; sleep 0.7
    shot 03-entry-sheet-filled
    ;;
  insights) dock 2 1.8; shot 07-insights ;;
  settings) dock 3 1.8; shot 08-settings ;;
  search)
    click 398 58 1.2
    xdotool type --delay 60 "rent"; sleep 1.6
    shot 09-search
    ;;
esac
pkill -x ledgercalc >/dev/null 2>&1
