#!/usr/bin/env python3
"""Offer the repo's definition files to the phone.

    scripts/progress/offer-definitions.py [--data-dir ~/workout-progress]

Copies content/programs/*.json and content/packs/*.json into
{data-dir}/definitions/programs and {data-dir}/definitions/packs, where the
progress receiver (server.py) serves them read-only. The phone downloads a
definition only when its `version` is higher than the one it has active, so
bump `version` in the file (e.g. "1.1" -> "1.2") before offering an edit.

Each file is checked first: it must be a JSON object of the right `kind` with
a safe `id` and a dotted-number `version` (absent means "1"). One bad file
stops the run and nothing is copied. A definition already offered is only
replaced by an equal-or-higher version unless --allow-downgrade is given, so
offering a stale checkout cannot quietly pull an edition back. Files in the
data dir that the repo no longer has are left alone; delete them by hand to
withdraw an offer.

Python 3 standard library only.
"""

from __future__ import annotations

import argparse
import json
import os
import re
import shutil
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent.parent
FOLDERS = {"programs": "program", "packs": "exercise-pack"}
ID_PATTERN = re.compile(r"^[A-Za-z0-9._|-]{1,128}$")
VERSION_PATTERN = re.compile(r"^[0-9]+(\.[0-9]+)*$")


def version_key(text: str) -> tuple[int, ...]:
    """Components compared numerically, trailing zeros ignored ("1" == "1.0")."""
    parts = [int(part) for part in text.split(".")]
    while len(parts) > 1 and parts[-1] == 0:
        parts.pop()
    return tuple(parts)


def read_definition(path: Path, declared_kind: str) -> tuple[str, str]:
    """(id, version) of a definition file, or raises ValueError saying why not."""
    try:
        doc = json.loads(path.read_bytes())
    except (OSError, ValueError) as error:
        raise ValueError(f"{path}: not readable JSON ({error})") from error
    if not isinstance(doc, dict) or doc.get("kind") != declared_kind:
        raise ValueError(f"{path}: kind must be \"{declared_kind}\"")
    definition_id = doc.get("id")
    if not isinstance(definition_id, str) or not ID_PATTERN.fullmatch(definition_id) or definition_id.startswith("."):
        raise ValueError(f"{path}: id is missing or not safe to serve")
    version = doc.get("version", "1")
    if not isinstance(version, str) or not VERSION_PATTERN.fullmatch(version):
        raise ValueError(f"{path}: version \"{version}\" must be dotted numbers such as \"1.1\"")
    return definition_id, version


def offer(content_dir: Path, data_dir: Path, allow_downgrade: bool = False) -> list[str]:
    """Copies every definition file; returns one line per file copied.
    Raises ValueError, having copied nothing, if any file is unfit."""
    plan: list[tuple[Path, Path, str]] = []
    seen: dict[tuple[str, str], Path] = {}
    for folder, declared_kind in FOLDERS.items():
        for source in sorted((content_dir / folder).glob("*.json")):
            definition_id, version = read_definition(source, declared_kind)
            if (folder, definition_id) in seen:
                raise ValueError(f"{source}: id \"{definition_id}\" is also declared by {seen[(folder, definition_id)]}")
            seen[(folder, definition_id)] = source
            target = data_dir / "definitions" / folder / source.name
            if target.exists() and not allow_downgrade:
                _, offered = read_definition(target, declared_kind)
                if version_key(version) < version_key(offered):
                    raise ValueError(
                        f"{source}: version {version} is older than {offered}, which is already offered "
                        "(use --allow-downgrade to replace it)"
                    )
            plan.append((source, target, f"{folder}/{definition_id} {version}"))
    if not plan:
        raise ValueError(f"no definition files under {content_dir}/programs or {content_dir}/packs")

    copied = []
    for source, target, label in plan:
        target.parent.mkdir(parents=True, exist_ok=True)
        fd, temp_name = tempfile.mkstemp(dir=target.parent, prefix=".incoming-", suffix=".tmp")
        os.close(fd)
        try:
            shutil.copyfile(source, temp_name)
            os.replace(temp_name, target)
        except BaseException:
            try:
                os.unlink(temp_name)
            except OSError:
                pass
            raise
        copied.append(label)
    return copied


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--data-dir", type=Path, default=Path("~/workout-progress").expanduser())
    parser.add_argument("--content-dir", type=Path, default=ROOT / "content", help="default: the repo's content/")
    parser.add_argument("--allow-downgrade", action="store_true")
    args = parser.parse_args()
    try:
        for line in offer(args.content_dir, args.data_dir.expanduser(), args.allow_downgrade):
            print(f"offered {line}")
    except ValueError as error:
        print(f"nothing copied: {error}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
