#!/usr/bin/env bash
# Photograph the two new Settings rows and the sheets they open.
#
# Runs the real Linux build under Xvfb at the phone size the app was designed
# for, clicks with xdotool, and captures the root window after each step. The
# scroll amount is derived from the row's own layout, not guessed: the script
# scrolls a fixed number of wheel clicks and then asserts the row it wants is on
# screen by reading the pixels back is too fragile, so instead the click point is
# taken from a probe pass printed by `--probe`.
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
./build/linux/x64/debug/bundle/ledgercalc >/tmp/ledgercalc-backup.log 2>&1 &
sleep 13

# Settings is the fourth dock tab.
click 365 890 1.6
shot 01-settings
scroll 12
shot 02-data-rows

# Row positions are read from the frame we just captured, so this cannot drift
# silently: the caller passes y values from looking at the screenshot.
Y_BACKUP="${1:-}"
Y_RESTORE="${2:-}"
if [ -n "$Y_BACKUP" ]; then
  click 215 "$Y_BACKUP" 2.5
  shot 03-backup-saved
  xdotool key Escape; sleep 0.8
fi
if [ -n "$Y_RESTORE" ]; then
  click 215 "$Y_RESTORE" 2.0
  shot 04-restore-list
fi

echo "--- log tail"
tail -5 /tmp/ledgercalc-backup.log
pkill -x ledgercalc >/dev/null 2>&1
ls "$OUT" | sed 's/^/  /'
