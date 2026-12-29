#!/usr/bin/env python3
"""Plans how the server starts at login and is reached over Tailscale.

    server_job.py                       show the plan; changes nothing
    server_job.py --write               also write the launchd file
    server_job.py --write --require-pairing --coach claude

Only --write changes anything, and only that one file. Every other step is
printed as a command to run, with the command that undoes it.
"""

from __future__ import annotations

import argparse
import json
import plistlib
import shlex
import shutil
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[3]
LABEL = "local.daybench-workout"
MAC_TAILSCALE = "/Applications/Tailscale.app/Contents/MacOS/Tailscale"
# Folders macOS keeps background programs out of.
GUARDED = ("Desktop", "Documents", "Downloads", "Library/Mobile Documents")


def coach_command(coach: str, python: str, bot: str, chat: str) -> str:
    if coach == "claude":
        claude = shutil.which("claude")
        options = ["--claude", claude] if claude else []
    else:
        options = ["--bot", bot, "--chat", chat]
    return shlex.join([python, str(ROOT / "integrations" / f"{coach}.py"), *options])


def search_path(python: str) -> str:
    """launchd gives a bare PATH; a coach command may start other programs."""
    tools = [python, *filter(None, map(shutil.which, ("claude", "orca", "node")))]
    folders = [str(Path(tool).parent) for tool in tools] + ["/opt/homebrew/bin", "/usr/local/bin", "/usr/bin", "/bin"]
    return ":".join(dict.fromkeys(folders))


def job(args: argparse.Namespace, python: str) -> dict:
    command = [
        python, str(ROOT / "scripts/progress/server.py"),
        "--data-dir", str(args.data_dir), "--state-dir", str(args.state_dir),
        "--bind", "127.0.0.1", "--port", str(args.port),
    ]
    if args.health_dir:
        command += ["--health-dir", str(args.health_dir)]
    if args.require_pairing:
        command.append("--require-pairing")
    if args.coach:
        command += ["--coach", coach_command(args.coach, python, args.bot, args.chat)]
    log = str(Path.home() / "Library/Logs/daybench-workout.log")
    return {
        "Label": args.label,
        "ProgramArguments": command,
        "EnvironmentVariables": {"PATH": search_path(python)},
        "RunAtLoad": True, "KeepAlive": True, "ThrottleInterval": 10,
        "StandardOutPath": log, "StandardErrorPath": log,
    }


def tailscale_json(tailscale: str, *arguments: str) -> dict:
    try:
        done = subprocess.run([tailscale, *arguments, "--json"], capture_output=True, text=True, timeout=15)
        return json.loads(done.stdout)
    except (OSError, ValueError, subprocess.SubprocessError):
        return {}


def serve_plan(status: dict, serving: dict, port: int) -> tuple[int, str] | None:
    """(https port, address) for this computer: the port already pointing at
    the server, else a free one, so nothing served today is replaced."""
    name = (status.get("Self") or {}).get("DNSName", "").rstrip(".")
    if not name or status.get("BackendState") != "Running":
        return None
    target = f"http://127.0.0.1:{port}"
    mine = [
        int(host.rsplit(":", 1)[1]) for host, site in (serving.get("Web") or {}).items()
        if ((site.get("Handlers") or {}).get("/") or {}).get("Proxy") == target
    ]
    taken = {int(used) for used in serving.get("TCP") or {}}
    free = [https for https in (443, 8443, 10443, *range(8444, 8500)) if https not in taken]
    https = (mine or free)[0]
    return https, f"https://{name}" + ("" if https == 443 else f":{https}")


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    folder = lambda text: Path(text).expanduser().absolute()  # noqa: E731
    parser.add_argument("--data-dir", type=folder, default=folder("~/workout-progress"))
    parser.add_argument("--state-dir", type=folder, default=folder("~/.config/workout-progress"))
    parser.add_argument("--health-dir", type=folder, help="only if Apple Health files should not go to the server's default")
    parser.add_argument("--port", type=int, default=8787)
    parser.add_argument("--label", default=LABEL)
    parser.add_argument("--out", type=folder, help="default: ~/Library/LaunchAgents/<label>.plist")
    parser.add_argument("--require-pairing", action="store_true", help="answer only paired phones; after the phone is paired")
    parser.add_argument("--coach", choices=("claude", "orca"))
    parser.add_argument("--bot", default="workout", help="the Orca bot that coaches")
    parser.add_argument("--chat", default="Coach", help="its chat")
    parser.add_argument("--write", action="store_true", help="write the launchd file")
    args = parser.parse_args()

    out = args.out or Path.home() / "Library/LaunchAgents" / f"{args.label}.plist"
    python = shutil.which("python3") or sys.executable
    for path in (ROOT, args.data_dir):
        if any(path.is_relative_to(Path.home() / name) for name in GUARDED):
            print(f"WARNING: macOS keeps background programs out of {path}. Move it to your home folder first.\n")

    text = plistlib.dumps(job(args, python), sort_keys=False)
    where, service = shlex.quote(str(out)), f"gui/$(id -u)/{args.label}"
    if args.write:
        out.parent.mkdir(parents=True, exist_ok=True)
        out.write_bytes(text)
        print(f"Wrote {out}\n")
    else:
        print(f"Would write {out}:\n\n{text.decode()}")

    print("Start at login, and now (run the first line only if it is already running):")
    print(f"  launchctl bootout {service}")
    print(f"  launchctl bootstrap gui/$(id -u) {where}")
    print(f"  curl http://127.0.0.1:{args.port}/healthz")
    print(f"Undo:\n  launchctl bootout {service}; rm {where}\n")

    tailscale = shutil.which("tailscale") or (MAC_TAILSCALE if Path(MAC_TAILSCALE).exists() else None)
    plan = None
    if tailscale:
        serving = tailscale_json(tailscale, "serve", "status")
        plan = serve_plan(tailscale_json(tailscale, "status"), serving, args.port)
    if not plan:
        print("Tailscale is not installed or not signed in on this computer; the phone needs it to reach the server.")
        return 0
    https, address = plan
    command = shlex.quote(tailscale)
    print(f"Offer it to your own devices at {address} (kept after a restart):")
    print(f"  {command} serve --bg --https={https} http://127.0.0.1:{args.port}")
    print(f"Undo:\n  {command} serve --https={https} off\n")
    state = "" if args.state_dir == folder("~/.config/workout-progress") else f" --state-dir {shlex.quote(str(args.state_dir))}"
    print(f"Pairing link:\n  python3 {shlex.quote(str(ROOT / 'scripts/progress/pair.py'))}{state} --url {address}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
