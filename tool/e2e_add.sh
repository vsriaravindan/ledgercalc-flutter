#!/usr/bin/env bash
# End-to-end check through real clicks: add an entry, then read it back.
set -u
cd "$(dirname "$0")/.." || exit 1
export DISPLAY=:97
[ -e /tmp/.X11-unix/X97 ] || { Xvfb :97 -screen 0 430x932x24 -nolisten tcp >/tmp/xvfb97.log 2>&1 & sleep 2; }
mkdir -p tool/shots
pkill -x ledgercalc >/dev/null 2>&1; sleep 1

BEFORE=$(python3 - <<'PY'
import sqlite3, os
db=os.path.expanduser('~/.local/share/com.aistudio.ledgercalc/ledger_v1.db')
c=sqlite3.connect(db); print(c.execute("select count(*) from ledger_entry").fetchone()[0])
PY
)
echo "entries before: $BEFORE"

./build/linux/x64/debug/bundle/ledgercalc >/tmp/ledgercalc-run.log 2>&1 &
sleep 13

xdotool mousemove 339 89; sleep 0.3; xdotool click 1; sleep 2.0
# amount field
xdotool mousemove 200 300; sleep 0.3; xdotool click 1; sleep 0.6
xdotool type --delay 70 "1234.56"; sleep 0.8
import -display :97 -window root tool/shots/e2e-01-amount.png
# note field
xdotool mousemove 215 640; sleep 0.2; xdotool click 1; sleep 0.5
xdotool type --delay 60 "E2E probe entry"; sleep 0.6
import -display :97 -window root tool/shots/e2e-02-note.png
