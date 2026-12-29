#!/usr/bin/env python3
"""Drafts training files, checks them and puts them where the phone gets them.

    training.py start   DRAFT [--data-dir ~/workout-progress]
    training.py check   DRAFT
    training.py publish DRAFT [--data-dir ~/workout-progress]

`start` copies the plan files of the data folder (none the first time) into a
new folder DRAFT, which has the same layout. Edit them there. `check` runs the
app's own checks on the whole draft and prints the week. `publish` checks
again and copies what changed. It never touches logged training, and stops,
copying nothing, when the phone changed a file after the draft was started or
when an edited program or pack kept its version.
"""

from __future__ import annotations

import argparse
import json
import shutil
import subprocess
import sys
import tempfile
from datetime import date, datetime, timezone
from pathlib import Path

ROOT = Path(__file__).resolve().parents[3]
sys.path.insert(0, str(ROOT / "scripts" / "progress"))
offers = __import__("offer-definitions")
from server import edited, keep_latest, write_atomically  # noqa: E402

BUILD = Path(tempfile.gettempdir()) / "daybench-workout-validate"
# In the order a phone needs them: athlete.json last, since it names the rest.
FOLDERS = ("gyms", "definitions/packs", "definitions/programs", "week-plans", "workouts")
STARTED = ".started"  # the files as they were when the draft was made


def plan_files(folder: Path) -> list[Path]:
    """The plan files in `folder`, relative to it, in publishing order."""
    found = [path.relative_to(folder) for name in FOLDERS for path in sorted((folder / name).glob("*.json"))]
    return found + ([Path("athlete.json")] if (folder / "athlete.json").exists() else [])


def start(draft: Path, data: Path) -> None:
    if draft.exists() and any(draft.iterdir()):
        raise ValueError(f"{draft} already has files; name a new folder")
    for name in FOLDERS:
        (draft / name).mkdir(parents=True, exist_ok=True)
    (draft / STARTED).mkdir()
    for path in plan_files(data):
        for target in (draft / path, draft / STARTED / path):
            target.parent.mkdir(parents=True, exist_ok=True)
            shutil.copyfile(data / path, target)
    print(f"{draft} holds {len(plan_files(draft))} plan files from {data}")


def check(draft: Path) -> None:
    """The structure of each program (which catches misspelt keys), then the
    whole folder the way the app takes it."""
    for path in plan_files(draft):
        try:
            json.loads((draft / path).read_text())
        except ValueError as error:
            raise ValueError(f"{path} is not valid JSON: {error}") from error
    packs = [argument for path in sorted((draft / "definitions/packs").glob("*.json")) for argument in ("--pack", str(path))]
    for program in sorted((draft / "definitions/programs").glob("*.json")):
        command = [sys.executable, str(ROOT / "scripts/program-schema/validate_program.py"), str(program), *packs]
        if subprocess.run(command, stdout=subprocess.DEVNULL).returncode:
            raise ValueError(f"{program.name} was refused")
    command = ["swift", "run", "--quiet", "--package-path", str(ROOT / "WorkoutCore"), "--build-path", str(BUILD)]
    if subprocess.run([*command, "validate-program", "--data-folder", str(draft)]).returncode:
        raise ValueError("the draft was refused")


def read(path: Path) -> dict | None:
    return json.loads(path.read_bytes()) if path.exists() else None


def picks(plan: dict) -> dict:
    """The exercises and rep ranges a week plan chooses, which the phone
    keeps as they are once the week has begun."""
    found = {}
    for day, assignment in (plan.get("days") or {}).items():
        if assignment.get("checkpoint") is not None:
            found[day] = assignment["checkpoint"]
        for slot, pick in (assignment.get("slots") or {}).items():
            chosen = {key: pick[key] for key in ("exerciseID", "reps") if pick.get(key) is not None}
            if chosen:
                found[f"{day}/{slot}"] = chosen
    return found


def publish(draft: Path, data: Path) -> None:
    changed = []
    for path in plan_files(draft):
        new, held, before = read(draft / path), read(data / path), read(draft / STARTED / path)
        if new == held:
            continue
        if held != before:
            raise ValueError(f"{path} changed after this draft was started (on the phone, perhaps); start a new draft")
        if path.parts[0] == "definitions" and held is not None:
            if offers.version_key(new.get("version", "1")) <= offers.version_key(held.get("version", "1")):
                raise ValueError(f"{path} changed but its version did not go up; the phone would keep the old one")
        if path.parts[0] == "week-plans" and held is not None and new["weekStart"] <= date.today().isoformat():
            if picks(new) != picks(held):
                raise ValueError(f"{path}: the week has begun, so its exercises and reps are fixed; use coach workouts")
        changed.append((path, new, held))
    removed = [path for path in plan_files(draft / STARTED) if not (draft / path).exists()]
    for path in removed:
        if path.parts[0] not in ("workouts", "week-plans"):
            raise ValueError(f"{path} is missing from the draft; programs, packs and gyms stay, since history uses them")
        if read(data / path) not in (None, read(draft / STARTED / path)):
            raise ValueError(f"{path} changed after this draft was started; start a new draft")

    now = datetime.now(timezone.utc)
    for path, new, held in changed:
        target = data / path
        target.parent.mkdir(parents=True, exist_ok=True)
        if path.parts[0] in ("gyms", "athlete.json"):
            # The later stamp wins between the phone and the computer.
            new["updatedAt"] = max(now, edited(held or {})).isoformat(timespec="milliseconds").replace("+00:00", "Z")
            history = target.parent / ("athlete-history" if path.name == "athlete.json" else "history")
            keep_latest(target, new, history)
        else:
            write_atomically(target, (draft / path).read_bytes())
        print(f"published {path}")
    for path in removed:
        (data / path).unlink(missing_ok=True)
        print(f"removed {path}")
    if not changed and not removed:
        print("nothing changed")


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("action", choices=("start", "check", "publish"))
    parser.add_argument("draft", type=Path)
    parser.add_argument("--data-dir", type=Path, default=Path("~/workout-progress"))
    args = parser.parse_args()
    draft, data = args.draft.expanduser().resolve(), args.data_dir.expanduser().resolve()
    try:
        if args.action == "start":
            start(draft, data)
            return 0
        if not (draft / STARTED).is_dir():
            raise ValueError(f"{draft} is not a draft; make one with `start`")
        check(draft)
        if args.action == "publish":
            publish(draft, data)
    except ValueError as error:
        print(f"{'nothing published' if args.action == 'publish' else 'stopped'}: {error}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
