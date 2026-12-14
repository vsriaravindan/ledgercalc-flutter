#!/usr/bin/env bash
# Drive the export flow on the running desktop build and screenshot each step.
#   ./tool/export_flow.sh
# Used to prove the sheet, the save and the location line, not just that the
# button exists.
set -u
cd "$(dirname "$0")/.." || exit 1
export DISPLAY=:98
[ -e /tmp/.X11-unix/X98 ] || { Xvfb :98 -screen 0 430x932x24 -nolisten tcp >/tmp/xvfb98.log 2>&1 & sleep 2; }
mkdir -p tool/shots

shot()  { import -display :98 -window root "tool/shots/$1.png"; identify "tool/shots/$1.png" | sed 's/^/  /'; }
click() { xdotool mousemove "$1" "$2"; sleep 0.25; xdotool click 1; sleep "${3:-1.2}"; }

pkill -x ledgercalc >/dev/null 2>&1
sleep 1
./build/linux/x64/debug/bundle/ledgercalc >/tmp/ledgercalc-flow.log 2>&1 &
sleep "${WAIT:-13}"

# The share icon sits left of the search icon in the ledger header.
click 348 58 1.8
shot v71-export-menu

# First item in the sheet: PDF statement.
click 215 700 3.0
shot v71-export-done

pkill -x ledgercalc >/dev/null 2>&1
echo "--- files written"
ls -la ~/Downloads/ledgercalc 2>/dev/null || ls -la ~/Downloads 2>/dev/null | head
