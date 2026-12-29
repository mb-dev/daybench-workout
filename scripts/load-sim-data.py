#!/usr/bin/env python3
"""
Build the phone-only simulator app, load the iPhone SwiftData store into the
simulator app group, launch the app, and print idb commands for inspection.

Usage:
  python3 scripts/load-sim-data.py
  python3 scripts/load-sim-data.py --skip-pull
  python3 scripts/load-sim-data.py --skip-build
  python3 scripts/load-sim-data.py --no-launch
"""

import argparse
import os
import shutil
import subprocess
import sys
from pathlib import Path

from local_settings import require, setting

ROOT = Path(__file__).resolve().parents[1]
WORKOUT_APP = ROOT / "WorkoutApp"
PULL_DATA = ROOT / "scripts" / "pull-data.py"

DEFAULT_IDB = Path.home() / "Library" / "Python" / "3.9" / "bin" / "idb"

BUNDLE_ID = "com.moshechen.workoutapp.WorkoutApp"
GROUP_ID = "group.com.moshechen.workoutapp"
SCHEME = "WorkoutApp"
CONFIGURATION = "Debug"
DERIVED_DATA = Path("/tmp/workout-sim-data-build")
FILES = ["WorkoutApp.sqlite", "WorkoutApp.sqlite-shm", "WorkoutApp.sqlite-wal"]


def idb_path() -> str:
    candidate = os.environ.get("IDB")
    if candidate:
        return candidate
    found = shutil.which("idb")
    if found:
        return found
    return str(DEFAULT_IDB)


def run(cmd: list[str], cwd: Path = ROOT) -> None:
    print(f"$ {' '.join(cmd)}", flush=True)
    result = subprocess.run(cmd, cwd=cwd)
    if result.returncode != 0:
        sys.exit(result.returncode)


def output(cmd: list[str], cwd: Path = ROOT) -> str:
    result = subprocess.run(cmd, cwd=cwd, capture_output=True, text=True)
    if result.returncode != 0:
        print(result.stdout, end="")
        print(result.stderr, end="", file=sys.stderr)
        sys.exit(result.returncode)
    return result.stdout


def pull_phone_data(args: argparse.Namespace) -> None:
    cmd = [
        sys.executable,
        str(PULL_DATA),
        "--out",
        str(args.data_dir),
        "--device",
        args.phone,
        "--summary",
    ]
    run(cmd)


def build_sim_app(args: argparse.Namespace) -> Path:
    run(
        [
            "xcodebuild",
            "-project",
            "WorkoutApp.xcodeproj",
            "-scheme",
            SCHEME,
            "-destination",
            "generic/platform=iOS Simulator",
            "-configuration",
            CONFIGURATION,
            "-derivedDataPath",
            str(args.derived_data),
            "COMPILER_INDEX_STORE_ENABLE=NO",
            "build",
        ],
        cwd=WORKOUT_APP,
    )

    app = args.derived_data / "Build" / "Products" / f"{CONFIGURATION}-iphonesimulator" / "WorkoutApp.app"
    if not app.is_dir():
        sys.exit(f"Build succeeded but app bundle was not found at {app}")
    return app


def ensure_data_files(data_dir: Path) -> None:
    missing = [name for name in FILES if not (data_dir / name).exists()]
    if missing:
        names = ", ".join(missing)
        sys.exit(f"Missing phone data files in {data_dir}: {names}. Run without --skip-pull.")


def install_and_load(args: argparse.Namespace, app: Path) -> None:
    idb = args.idb
    run([idb, "boot", args.sim])
    run([idb, "install", "--udid", args.sim, str(app)])
    subprocess.run([idb, "terminate", "--udid", args.sim, BUNDLE_ID], capture_output=True, text=True)

    # First launch creates the group container if this simulator has not run
    # this bundle before.
    run([idb, "launch", "--udid", args.sim, BUNDLE_ID])
    subprocess.run([idb, "terminate", "--udid", args.sim, BUNDLE_ID], capture_output=True, text=True)

    remote_files = [f"{GROUP_ID}/{name}" for name in FILES]
    subprocess.run(
        [idb, "file", "rm", "--udid", args.sim, "--group", *remote_files],
        capture_output=True,
        text=True,
    )
    run(
        [
            idb,
            "file",
            "push",
            "--udid",
            args.sim,
            "--group",
            *(str(args.data_dir / name) for name in FILES),
            GROUP_ID,
        ]
    )

    listing = output([idb, "file", "ls", "--udid", args.sim, "--group", GROUP_ID])
    loaded = [name for name in FILES if name in listing]
    if loaded != FILES:
        sys.exit(f"SQLite files were not all visible in {GROUP_ID}: {listing}")


def launch(args: argparse.Namespace) -> None:
    if args.no_launch:
        return
    run([args.idb, "launch", "--udid", args.sim, BUNDLE_ID])


def print_usage_note(args: argparse.Namespace) -> None:
    if args.no_launch:
        print("\nLoaded phone data into the simulator. Final launch skipped because --no-launch was used.")
    else:
        print("\nLoaded phone data into the simulator and launched Daybench.")
    print("\nUse idb directly:")
    print(f"  {args.idb} launch --udid {args.sim} {BUNDLE_ID}")
    print(f"  {args.idb} ui describe-all --udid {args.sim}")
    print(f"  {args.idb} screenshot --udid {args.sim} /tmp/workout.png")
    print(f"  {args.idb} ui tap --udid {args.sim} 251 832      # Progress tab")
    print(f"  {args.idb} ui tap --udid {args.sim} 200 735      # visible card/row")
    print(f"  {args.idb} ui swipe --udid {args.sim} 200 700 200 200 --duration 0.3")
    print("\nOr use the repo helper after the app is launched:")
    print("  python3 scripts/sim.py ls")
    print("  python3 scripts/sim.py tab progress")
    print("  python3 scripts/sim.py tap \"Zone-2\"")


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--sim", default=setting("SIM_UDID"), help="Simulator UDID")
    parser.add_argument("--phone", default=setting("PHONE_COREDEVICE_ID"), help="Physical iPhone device identifier for pull-data.py")
    parser.add_argument("--data-dir", type=Path, default=Path(setting("PHONE_DATA_DIR") or ROOT / "phone-data").expanduser(), help="Directory for WorkoutApp.sqlite files")
    parser.add_argument("--derived-data", type=Path, default=DERIVED_DATA, help="DerivedData directory for simulator build")
    parser.add_argument("--idb", default=idb_path(), help="Path to idb")
    parser.add_argument("--skip-pull", action="store_true", help="Reuse existing files in --data-dir")
    parser.add_argument("--skip-build", action="store_true", help="Reuse existing app in --derived-data")
    parser.add_argument("--no-launch", action="store_true", help="Load data but do not launch the app afterward")
    args = parser.parse_args()
    args.sim = args.sim or require("SIM_UDID")
    if not args.skip_pull:
        args.phone = args.phone or require("PHONE_COREDEVICE_ID")

    if not Path(args.idb).exists() and shutil.which(args.idb) is None:
        sys.exit(f"idb not found: {args.idb}")

    args.data_dir = args.data_dir.resolve()
    args.derived_data = args.derived_data.resolve()

    if not args.skip_pull:
        pull_phone_data(args)
    ensure_data_files(args.data_dir)

    app = (
        args.derived_data
        / "Build"
        / "Products"
        / f"{CONFIGURATION}-iphonesimulator"
        / "WorkoutApp.app"
    )
    if not args.skip_build:
        app = build_sim_app(args)
    elif not app.is_dir():
        sys.exit(f"No app found at {app}. Run without --skip-build.")

    install_and_load(args, app)
    launch(args)
    print_usage_note(args)


if __name__ == "__main__":
    main()
