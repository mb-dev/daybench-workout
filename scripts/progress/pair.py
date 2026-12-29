#!/usr/bin/env python3
"""Pairs a phone with this computer.

    pair.py --url https://workout.<tailnet>.ts.net   a new link (the address is remembered)
    pair.py                                          another link
    pair.py --list                                   the paired phones
    pair.py --remove <id>                            stop one phone

A link holds a code that works once, for ten minutes. Never paste it anywhere
but the phone being paired.
"""

from __future__ import annotations

import argparse
import sys
from datetime import datetime
from pathlib import Path

from pairing import DEFAULT_STATE_DIR, Pairing, address_problem


def day(stamp: float | None) -> str:
    return datetime.fromtimestamp(stamp).strftime("%Y-%m-%d %H:%M") if stamp else "never"


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--state-dir", type=Path, default=DEFAULT_STATE_DIR, help="the server's --state-dir")
    parser.add_argument("--url", help="the https address phones reach the server at")
    parser.add_argument("--list", action="store_true", help="show the paired phones")
    parser.add_argument("--remove", metavar="ID", help="remove a paired phone")
    args = parser.parse_args()
    pairing = Pairing(args.state_dir.expanduser())

    if args.list:
        phones = pairing.phones()
        for phone in phones:
            print(f"{phone['id']}  {phone.get('device')}  paired {day(phone.get('paired'))}, last seen {day(phone['seen'])}")
        if not phones:
            print("No phone is paired.")
        return 0
    if args.remove:
        if not pairing.remove(args.remove):
            print(f"No paired phone has the id {args.remove}.", file=sys.stderr)
            return 1
        print(f"Removed {args.remove}.")
        return 0

    url = (args.url or pairing.url or "").rstrip("/")
    if not url:
        parser.error("give the server's address once with --url https://…")
    if problem := address_problem(url):
        parser.error(problem)
    pairing.url = url
    print(f"{url}/pair/{pairing.make_code()}")
    print("Open it on the phone, or on this computer to get a QR code. It works once, for ten minutes.", file=sys.stderr)
    return 0


if __name__ == "__main__":
    sys.exit(main())
