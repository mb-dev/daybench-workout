#!/usr/bin/env python3
"""Mirror content/ (authoring source) into the app bundle copy.

    scripts/sync-content.py          copy content/ -> Bundled/, deleting strays
    scripts/sync-content.py --check  exit 1 if the two trees differ in any way

Bundled/ must be byte-identical to content/: no exemptions, no extra files
(the bundle is a `.copy` resource, so every file there ships).
"""
import argparse
import filecmp
import shutil
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
SOURCE = ROOT / "content"
BUNDLED = ROOT / "WorkoutCore/Sources/WorkoutCore/Content/Bundled"


def files(base: Path) -> set[Path]:
    return {p.relative_to(base) for p in base.rglob("*") if p.is_file()}


def drift() -> list[str]:
    src, dst = files(SOURCE), files(BUNDLED)
    problems = [f"missing from Bundled: {p}" for p in sorted(src - dst)]
    problems += [f"only in Bundled: {p}" for p in sorted(dst - src)]
    problems += [
        f"differs: {p}"
        for p in sorted(src & dst)
        if not filecmp.cmp(SOURCE / p, BUNDLED / p, shallow=False)
    ]
    return problems


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    parser.add_argument("--check", action="store_true", help="report drift, change nothing")
    args = parser.parse_args()

    if args.check:
        problems = drift()
        for line in problems:
            print(line, file=sys.stderr)
        return 1 if problems else 0

    if BUNDLED.exists():
        shutil.rmtree(BUNDLED)
    shutil.copytree(SOURCE, BUNDLED)
    print(f"synced {len(files(BUNDLED))} files into {BUNDLED.relative_to(ROOT)}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
