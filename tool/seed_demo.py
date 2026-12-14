#!/usr/bin/env python3
"""Seed the desktop debug database with a realistic month of entries so the UI
can be screenshot with content. This is a DEVELOPMENT tool: it writes to the
app's own SQLite file, it is never shipped, and the app itself starts empty.

    python3 tool/seed_demo.py            # wipe and reseed
    python3 tool/seed_demo.py --keep     # add to what is there
"""
import datetime as dt
import os
import random
import sqlite3
import sys

DB = os.path.expanduser("~/.local/share/com.aistudio.ledgercalc/ledger_v1.db")
KEEP = "--keep" in sys.argv

random.seed(7)
now = dt.datetime.now().replace(hour=19, minute=30, second=0, microsecond=0)


def month_start(d: dt.datetime) -> dt.datetime:
    return d.replace(day=1, hour=0, minute=0)


def shift_months(d: dt.datetime, months: int) -> dt.datetime:
    y, m = d.year, d.month + months
    while m <= 0:
        y, m = y - 1, m + 12
    while m > 12:
        y, m = y + 1, m - 12
    return dt.datetime(y, m, 1)


con = sqlite3.connect(DB)
cur = con.cursor()

gid = cur.execute(
    "SELECT id FROM ledger_group ORDER BY sort_order, created_at LIMIT 1"
).fetchone()
if not gid:
    gid = ("g1",)
    cur.execute(
        "INSERT INTO ledger_group(id,name,color_hex,created_at,sort_order) VALUES(?,?,?,?,?)",
        ("g1", "Personal", 0xFF7C5CFF, int(now.timestamp() * 1000), 0),
    )
gid = gid[0]

if not KEEP:
    cur.execute("DELETE FROM ledger_entry WHERE group_id = ?", (gid,))
    cur.execute("DELETE FROM calc_tape")
    cur.execute("DELETE FROM budget")

rows = []
counter = [0]


def add(when: dt.datetime, typ: str, rupees: float, cat: str, note: str, expr: str = "", rec: str = "none"):
    counter[0] += 1
    ts = int(when.timestamp() * 1000)
    rows.append(
        (
            f"e{ts}{counter[0]:03d}",
            gid,
            typ,
            int(round(rupees * 100)),
            cat,
            note,
            expr,
            ts,
            rec,
        )
    )


# ---- five complete past months: salary, rent, groceries, commute, a little fun
PAST = [
    # (months_ago, income, rent, groceries, commute, fun, health)
    (5, 185000, 32000, 24800, 9600, 7200, 2400),
    (4, 185000, 32000, 26400, 8800, 12400, 1800),
    (3, 192000, 32000, 23900, 10200, 5600, 6400),
    (2, 185000, 32000, 27600, 9400, 15800, 1200),
    (1, 196000, 32000, 25200, 8600, 9800, 3200),
]
for ago, income, rent, groceries, commute, fun, health in PAST:
    base = shift_months(month_start(now), -ago)
    add(base + dt.timedelta(days=0, hours=10), "income", income, "salary", "Salary credited", f"{income}", "monthly")
    add(base + dt.timedelta(days=2, hours=9), "expense", rent, "home", "Rent share", f"{rent}", "monthly")
    add(base + dt.timedelta(days=5, hours=18), "expense", groceries, "food", "Groceries — month start", f"{groceries}", "none")
    add(base + dt.timedelta(days=8, hours=8), "expense", commute, "transport", "Metro card + autos", f"{commute}", "none")
    add(base + dt.timedelta(days=12, hours=20), "expense", fun, "fun", "Dinner and a film", f"{fun}", "none")
    if health:
        add(base + dt.timedelta(days=18, hours=11), "expense", health, "health", "Pharmacy", f"{health}", "none")
    add(base + dt.timedelta(days=21, hours=19), "expense", round(groceries * 0.6), "food", "Mid-month top-up", "", "none")

# ---- this month, dated relative to today
m0 = month_start(now)
add(m0 + dt.timedelta(hours=9), "income", 196000, "salary", "Salary credited", "196000", "monthly")
add(m0 + dt.timedelta(days=1, hours=9), "expense", 32000, "home", "Rent share", "3200*10", "monthly")
add(m0 + dt.timedelta(days=2, hours=19), "expense", 4820, "food", "Groceries — weekly shop", "4820", "none")
add(m0 + dt.timedelta(days=3, hours=9), "expense", 2650, "bills", "Electricity and water", "2650", "monthly")
add(m0 + dt.timedelta(days=3, hours=13), "expense", 340, "transport", "Auto to office", "340", "none")
add(m0 + dt.timedelta(days=5, hours=20), "expense", 1290, "fun", "Cinema — two tickets", "645*2", "none")
add(m0 + dt.timedelta(days=6, hours=18), "expense", 3620, "shopping", "Running shoes", "4200-580", "none")
add(m0 + dt.timedelta(days=8, hours=11), "expense", 620, "health", "Pharmacy", "620", "none")
add(m0 + dt.timedelta(days=9, hours=10), "income", 7500, "refund", "Flight refund", "7500", "none")
add(m0 + dt.timedelta(days=10, hours=21), "expense", 1840, "food", "Dinner out", "1840", "none")
if now.day >= 12:
    add(m0 + dt.timedelta(days=11, hours=16), "expense", 2100, "home", "Kitchen shelf", "2100", "none")

cur.executemany(
    "INSERT INTO ledger_entry(id,group_id,type,amount_cents,category_id,note,expression,occurred_at,recurrence)"
    " VALUES (?,?,?,?,?,?,?,?,?)",
    rows,
)

key = now.year * 100 + now.month
cur.executemany(
    "INSERT INTO budget(id,category_id,limit_cents,month_key,created_at) VALUES (?,?,?,?,?)",
    [
        ("b-food", "food", 1800000, key, int(now.timestamp() * 1000)),
        ("b-fun", "fun", 600000, key, int(now.timestamp() * 1000)),
        ("b-transport", "transport", 800000, key, int(now.timestamp() * 1000)),
    ],
)

cur.executemany(
    "INSERT INTO calc_tape(id,expression,result_cents,at) VALUES (?,?,?,?)",
    [
        ("t3", "2650+340", 299000, int(now.timestamp() * 1000) - 60000),
        ("t2", "196000/12", 1633333, int(now.timestamp() * 1000) - 240000),
        ("t1", "645*2", 129000, int(now.timestamp() * 1000) - 420000),
    ],
)

con.commit()
print("entries:", cur.execute("SELECT COUNT(*) FROM ledger_entry WHERE group_id=?", (gid,)).fetchone()[0])
print(
    "this month in/out:",
    cur.execute(
        "SELECT type, SUM(amount_cents)/100.0 FROM ledger_entry"
        " WHERE group_id=? AND deleted_at IS NULL AND strftime('%Y%m', occurred_at/1000, 'unixepoch', 'localtime')=?"
        " GROUP BY type",
        (gid, str(key)),
    ).fetchall(),
)
print("months covered:", [r[0] for r in cur.execute(
    "SELECT DISTINCT strftime('%Y-%m', occurred_at/1000, 'unixepoch', 'localtime') FROM ledger_entry ORDER BY 1").fetchall()])
con.close()
