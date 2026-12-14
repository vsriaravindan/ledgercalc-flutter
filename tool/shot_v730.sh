#!/usr/bin/env bash
# Capture the Settings screen on the running Linux build at phone size.
set -u
cd "$(dirname "$0")/.." || exit 1
export DISPLAY=:97
[ -e /tmp/.X11-unix/X97 ] || { Xvfb :97 -screen 0 430x932x24 -nolisten tcp >/tmp/xvfb97.log 2>&1 & sleep 2; }
mkdir -p tool/shots/v730
OUT=tool/shots/v730

shot() { sleep "${2:-0.9}"; import -display :97 -window root "$OUT/$1.png"; echo "captured $1"; }
click() { xdotool mousemove "$1" "$2"; sleep 0.25; xdotool click 1; sleep "${3:-1.2}"; }
scroll() { xdotool mousemove 215 500; for _ in $(seq 1 "${1:-6}"); do xdotool click 5; sleep 0.08; done; sleep 1.2; }

pkill -x ledgercalc >/dev/null 2>&1
sleep 1
./build/linux/x64/debug/bundle/ledgercalc >/tmp/ledgercalc-v730.log 2>&1 &
sleep 14

shot 00-ledger
click 365 890 1.6   # dock: Settings is the fourth tab
shot 01-settings
scroll 8
shot 02-mid
scroll 12
shot 03-your-data
click 215 431 2.5   # "Back up now"
shot 04-backup-saved
xdotool key Escape; sleep 1
click 215 518 2.0   # "Restore a backup"
shot 05-restore-list
click 215 700 2.0   # first file in the list
shot 06-restore-confirm
click 215 703 3.0   # "Merge"
shot 07-restore-done
click 52 890 1.6    # dock: Ledger
shot 08-ledger-after
tail -5 /tmp/ledgercalc-v730.log
echo "--- sizes"
sha256sum "$OUT"/*.png
pkill -x ledgercalc >/dev/null 2>&1
