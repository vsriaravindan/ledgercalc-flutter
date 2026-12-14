#!/usr/bin/env bash
# The restore confirm sheet, photographed on the running app.
#
# Clicks the same points the previous script located by eye, and captures the
# sheet that appears after choosing a backup file. Kept separate so a step that
# needs two taps does not make the simpler captures depend on it.
set -u
cd "$(dirname "$0")/.." || exit 1
export DISPLAY=:98
[ -e /tmp/.X11-unix/X98 ] || { Xvfb :98 -screen 0 430x932x24 -nolisten tcp >/tmp/xvfb98.log 2>&1 & sleep 2; }
mkdir -p tool/shots/backup
OUT=tool/shots/backup

shot() { sleep "${2:-0.8}"; import -display :98 -window root "$OUT/$1.png"; echo "captured $1"; }
click() { xdotool mousemove "$1" "$2"; sleep 0.25; xdotool click 1; sleep "${3:-1.2}"; }
scroll() { xdotool mousemove 215 500; for _ in $(seq 1 "${1:-6}"); do xdotool click 5; sleep 0.08; done; sleep 1; }

pkill -x ledgercalc >/dev/null 2>&1
sleep 1
./build/linux/x64/debug/bundle/ledgercalc >/tmp/ledgercalc-restore.log 2>&1 &
sleep 13

click 365 890 1.6      # Settings tab
scroll 12
click 215 652 2.0      # Restore a backup
click 215 "${1:-700}" 2.0   # the backup file in the sheet
shot 05-restore-confirm

pkill -x ledgercalc >/dev/null 2>&1
ls "$OUT" | sed 's/^/  /'
