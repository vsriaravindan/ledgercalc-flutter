#!/usr/bin/env bash
# Probe: activate the window, click one coordinate, screenshot twice.
#   ./tool/tap_probe.sh <x> <y>
set -u
cd "$(dirname "$0")/.." || exit 1
export DISPLAY=:98
[ -e /tmp/.X11-unix/X98 ] || { Xvfb :98 -screen 0 430x932x24 -nolisten tcp >/tmp/xvfb98.log 2>&1 & sleep 2; }
mkdir -p tool/shots
shot() { import -display :98 -window root "tool/shots/$1.png"; echo "  $1 -> $(identify -format '%wx%h %b' "tool/shots/$1.png")"; }

pkill -x ledgercalc >/dev/null 2>&1
sleep 1
./build/linux/x64/debug/bundle/ledgercalc >/tmp/ledgercalc-flow.log 2>&1 &
sleep "${WAIT:-13}"

# The Flutter view is one GTK window; without focus a click reaches the root
# window and nothing happens, which is what made the first probe look inert.
WIN=$(xdotool search --name '^LedgerCalc$' | tail -1)
xdotool windowactivate --sync "$WIN" 2>/dev/null || xdotool windowfocus "$WIN"
sleep 0.6
shot flow-0-start
xdotool mousemove "$1" "$2"; sleep 0.3
xdotool click 1
sleep 2.5
shot flow-1-tapped
pkill -x ledgercalc >/dev/null 2>&1
