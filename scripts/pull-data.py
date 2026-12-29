#!/usr/bin/env python3
"""
pull-data.py — copy the app's live SwiftData store off the iPhone for local
read-only analysis (sqlite3 / scripts). Works over WiFi via the same
devicectl tunnel deploy.py uses; the store lives in the app-group container.

Usage:
  python3 scripts/pull-data.py                 # pull to PHONE_DATA_DIR, else ./phone-data/
  python3 scripts/pull-data.py --out DIR       # pull elsewhere
  python3 scripts/pull-data.py --summary       # pull + print session summary

The copy is a snapshot; nothing on the phone is modified.
"""

import argparse
import os
import sqlite3
import subprocess
import sys

from local_settings import require, setting

GROUP = "group.com.moshechen.workoutapp"
FILES = ["WorkoutApp.sqlite", "WorkoutApp.sqlite-shm", "WorkoutApp.sqlite-wal"]


def pull(out_dir: str, device: str) -> str:
    os.makedirs(out_dir, exist_ok=True)
    for f in FILES:
        cmd = [
            "xcrun", "devicectl", "device", "copy", "from",
            "--device", device,
            "--domain-type", "appGroupDataContainer",
            "--domain-identifier", GROUP,
            "--source", f,
            "--destination", os.path.join(out_dir, f),
        ]
        r = subprocess.run(cmd, capture_output=True, text=True)
        if r.returncode != 0:
            sys.exit(f"copy failed for {f}:\n{r.stderr.strip()[-400:]}")
    return os.path.join(out_dir, FILES[0])


def summary(db_path: str) -> None:
    con = sqlite3.connect(db_path)
    con.execute("PRAGMA wal_checkpoint;")
    q = """
      SELECT ZWORKOUTNAME,
             datetime(ZDATE + 978307200, 'unixepoch', 'localtime'),
             ZISCOMPLETE
      FROM ZWORKOUTSESSION ORDER BY ZDATE DESC LIMIT 20
    """
    print(f"\n{'session':44} {'started':20} state")
    print("-" * 76)
    for name, date, complete in con.execute(q):
        state = "complete" if complete else "IN PROGRESS"
        print(f"{(name or '?')[:43]:44} {date:20} {state}")
    (n_sets,) = con.execute("SELECT COUNT(*) FROM ZLOGGEDSET").fetchone()
    has_legacy_entries = con.execute("""
      SELECT COUNT(*) FROM sqlite_master
      WHERE type = 'table' AND name = 'ZEXERCISEENTRY'
    """).fetchone()[0] > 0
    n_entries = con.execute("SELECT COUNT(*) FROM ZEXERCISEENTRY").fetchone()[0] if has_legacy_entries else 0
    (n_cardio,) = con.execute("SELECT COUNT(*) FROM ZCARDIOSESSIONLOG").fetchone()
    print(f"\nlogged sets: {n_sets} · legacy exercise entries: {n_entries} · cardio logs: {n_cardio}")
    con.close()


def main() -> None:
    p = argparse.ArgumentParser(description=__doc__,
                                formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("--out", default=os.path.expanduser(setting("PHONE_DATA_DIR") or "phone-data"), help="destination directory")
    p.add_argument("--device", default=setting("PHONE_UDID") or None)
    p.add_argument("--summary", action="store_true", help="print session summary after pull")
    args = p.parse_args()
    args.device = args.device or require("PHONE_UDID")

    db = pull(args.out, args.device)
    print(f"pulled → {db}")
    if args.summary:
        summary(db)


if __name__ == "__main__":
    main()
