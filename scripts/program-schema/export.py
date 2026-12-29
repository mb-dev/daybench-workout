#!/usr/bin/env python3
"""Build program.schema.json and, optionally, copy it and the validator out.

    scripts/program-schema/export.py              regenerate program.schema.json here
    scripts/program-schema/export.py --to DIR     also copy schema + validator into DIR

The structure comes from schema.template.json; the value lists (exercise
ids, categories, grips, ...) come from the app's own Swift types and packs
via `swift run validate-program --vocabulary`. Run it after changing the
program format or an exercise pack, then re-export to every program
repository that carries a copy.
"""
import argparse
import json
import shutil
import subprocess
from pathlib import Path

HERE = Path(__file__).resolve().parent
PACKAGE = HERE.parent.parent / "WorkoutCore"


def build(vocabulary):
    schema = json.loads((HERE / "schema.template.json").read_text())
    for name, values in vocabulary.items():
        schema["$defs"][name]["enum"] = values
    empty = [n for n, d in schema["$defs"].items() if d.get("enum") == []]
    if empty:
        raise SystemExit(f"no values for {empty}")
    return json.dumps(schema, indent=2, ensure_ascii=False) + "\n"


def main():
    parser = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    parser.add_argument("--to", type=Path, help="directory to copy the schema and validator into")
    parser.add_argument("--build-path", help="passed to swift run")
    args = parser.parse_args()
    command = ["swift", "run", "--quiet", "--package-path", str(PACKAGE)]
    if args.build_path:
        command += ["--build-path", args.build_path]
    output = subprocess.run(command + ["validate-program", "--vocabulary"], check=True, capture_output=True, text=True)
    (HERE / "program.schema.json").write_text(build(json.loads(output.stdout)))
    print(f"wrote {HERE / 'program.schema.json'}")
    if args.to:
        for name in ("program.schema.json", "validate_program.py"):
            shutil.copy(HERE / name, args.to / name)
            print(f"copied {name} to {args.to}")


if __name__ == "__main__":
    main()
