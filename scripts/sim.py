#!/usr/bin/env python3
"""
sim.py — CLI for driving the WorkoutApp iOS Simulator via idb.

Usage:
  python3 scripts/sim.py screenshot [file.png]
  python3 scripts/sim.py ls
  python3 scripts/sim.py tap <label>
  python3 scripts/sim.py tapxy <x> <y>
  python3 scripts/sim.py tab <Home|Session|Progress|Program>
  python3 scripts/sim.py start
  python3 scripts/sim.py launch
"""

import sys, os, json, subprocess, time, shutil

from local_settings import require

# ── Config ──────────────────────────────────────────────────────────────────
UDID       = require("SIM_UDID")
BUNDLE_ID  = "com.moshechen.workoutapp.WorkoutApp"
COMPANION  = "localhost:10883"
IDB        = shutil.which("idb") or os.path.expanduser("~/Library/Python/3.9/bin/idb")
IDB_C      = shutil.which("idb_companion") or "/opt/homebrew/bin/idb_companion"
GRPC_PORT  = 10883
SCREENSHOT_DIR = "/tmp"

# Tab bar y-center (determined empirically for iPhone 17 Pro / iOS 26)
TAB_Y = 832
# Tab x-centers at 402pt width / 4 tabs
TAB_X = {"home": 50, "session": 151, "progress": 251, "program": 351}

# ── Helpers ─────────────────────────────────────────────────────────────────

def idb(*args):
    if args and args[0] == "ui" and len(args) >= 2:
        cmd = [IDB, "ui", args[1], "--udid", UDID] + list(args[2:])
    else:
        cmd = [IDB] + list(args) + ["--udid", UDID]
    return subprocess.run(cmd, capture_output=True, text=True)

def simctl(*args):
    return subprocess.run(["xcrun", "simctl"] + list(args), capture_output=True, text=True)

def elements():
    r = idb("ui", "describe-all")
    return json.loads(r.stdout) if r.stdout.strip() else []

def center(el):
    f = el["frame"]
    return int(f["x"] + f["width"] / 2), int(f["y"] + f["height"] / 2)

# Screen is 402x874pt. Below SAFE_MAX_Y the floating tab bar intercepts
# touches even though rows are still visible through its translucent
# background; above SAFE_MIN_Y is status bar / dead space. Elements outside
# this band are reported by describe-all (off-screen rows aren't pruned) but
# can't actually be tapped without scrolling first.
SAFE_MIN_Y = 130
SAFE_MAX_Y = 780

def find_matches(query):
    els = elements()
    matches = [e for e in els if query in (e.get("AXLabel") or "").lower()
                                 or query in (e.get("title") or "").lower()]
    return matches, els

def scroll(direction):
    if direction == "down":
        idb("ui", "swipe", "200", "700", "200", "200", "--duration", "0.3")
    else:
        idb("ui", "swipe", "200", "300", "200", "700", "--duration", "0.3")
    time.sleep(0.4)

# ── Commands ─────────────────────────────────────────────────────────────────

def cmd_screenshot(args):
    name = args[0] if args else f"screen-{int(time.time())}.png"
    if not name.startswith("/"):
        name = f"{SCREENSHOT_DIR}/{name}"
    r = simctl("io", UDID, "screenshot", name)
    if r.returncode == 0:
        print(f"Screenshot → {name}")
    else:
        print(r.stderr)
    return name

def cmd_ls(args):
    els = elements()
    print(f"{'Type':20s}  {'Label':45s}  {'Pos':12s}  {'Size'}")
    print("─" * 90)
    for e in els:
        label = e.get("AXLabel") or e.get("title") or ""
        if not label:
            continue
        f = e["frame"]
        print(f"{e['type']:20s}  {label[:45]:45s}  ({f['x']:.0f},{f['y']:.0f}){'':<4}  {f['width']:.0f}×{f['height']:.0f}")

def cmd_tap(args):
    if not args:
        print("Usage: tap <label>")
        sys.exit(1)
    query = " ".join(args).lower()

    matches, els = find_matches(query)
    if not matches:
        print(f"No element matching '{query}'")
        print("Available labels:", [e.get("AXLabel") for e in els if e.get("AXLabel")])
        sys.exit(1)
    el = matches[0]
    cx, cy = center(el)

    # Auto-scroll into the tappable band if the match is under the tab bar
    # or above the fold, then re-locate it since scrolling shifts every
    # element's y-coordinate.
    attempts = 0
    while not (SAFE_MIN_Y <= cy <= SAFE_MAX_Y) and attempts < 6:
        scroll("down" if cy > SAFE_MAX_Y else "up")
        matches, _ = find_matches(query)
        if not matches:
            print(f"Lost element '{query}' while scrolling it into view")
            sys.exit(1)
        el = matches[0]
        cx, cy = center(el)
        attempts += 1

    print(f"Tapping '{el.get('AXLabel')}' at ({cx}, {cy})")
    idb("ui", "tap", str(cx), str(cy))

def cmd_tapxy(args):
    if len(args) != 2:
        print("Usage: tapxy <x> <y>")
        sys.exit(1)
    x, y = args
    print(f"Tapping ({x}, {y})")
    idb("ui", "tap", x, y)

def cmd_tab(args):
    if not args:
        print("Usage: tab <home|session|progress|program>")
        sys.exit(1)
    name = args[0].lower()
    x = TAB_X.get(name)
    if x is None:
        print(f"Unknown tab '{name}'. Choose: {list(TAB_X)}")
        sys.exit(1)
    print(f"Tapping {name.title()} tab at ({x}, {TAB_Y})")
    idb("ui", "tap", str(x), str(TAB_Y))

def cmd_start(args):
    """Boot simulator, start idb companion, launch app."""
    # Boot
    print("Booting simulator...")
    simctl("boot", UDID)
    time.sleep(2)

    # Kill any existing companion on this port
    subprocess.run(["pkill", "-f", "idb_companion"], capture_output=True)
    time.sleep(1)

    # Start companion
    print(f"Starting idb_companion on port {GRPC_PORT}...")
    log = open("/tmp/idb-companion.log", "w")
    subprocess.Popen([IDB_C, "--udid", UDID, "--daemon", "--grpc-port", str(GRPC_PORT)],
                     stdout=log, stderr=log)
    time.sleep(3)

    # Connect
    print("Connecting idb...")
    r = subprocess.run([IDB, "connect", "localhost", str(GRPC_PORT)], capture_output=True, text=True)
    print(r.stdout.strip() or r.stderr.strip())

def cmd_launch(args):
    """Install latest build and launch the app."""
    build = subprocess.run(
        ["find", "/tmp/workout-build", "-name", "WorkoutApp.app", "-not", "-path", "*/WatchApp*"],
        capture_output=True, text=True
    ).stdout.strip().split("\n")[0]

    if not build:
        print("No build found at /tmp/workout-build. Run: xcodebuild first.")
        sys.exit(1)

    print(f"Installing {build}...")
    simctl("install", UDID, build)
    print("Launching...")
    simctl("launch", UDID, BUNDLE_ID)
    time.sleep(2)
    cmd_screenshot([])

# ── Dispatch ─────────────────────────────────────────────────────────────────

COMMANDS = {
    "screenshot": cmd_screenshot,
    "ss":         cmd_screenshot,
    "ls":         cmd_ls,
    "tap":        cmd_tap,
    "tapxy":      cmd_tapxy,
    "tab":        cmd_tab,
    "start":      cmd_start,
    "launch":     cmd_launch,
}

if __name__ == "__main__":
    if len(sys.argv) < 2 or sys.argv[1] not in COMMANDS:
        print(__doc__)
        sys.exit(0)

    os.environ["PATH"] = os.environ.get("PATH", "") + ":" + os.path.expanduser("~/Library/Python/3.9/bin")
    COMMANDS[sys.argv[1]](sys.argv[2:])
