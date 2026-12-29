#!/usr/bin/env python3
"""Answers a coach message with Claude Code (`claude -p`), for a computer
without Orca. One conversation is continued from message to message.

    server.py --coach "python3 integrations/claude.py"

It may read the training folder, and write only its `workouts` and
`week-plans`. It has no other tool: no shell, no network, no MCP servers, and
none of the settings that would allow more.
"""

from __future__ import annotations

import argparse
import json
import shutil
import subprocess
import sys
from pathlib import Path

WRITABLE = ("workouts", "week-plans")
FORMATS = Path(__file__).resolve().parent.parent / "docs" / "progress-publishing.md"
SECTIONS = ("## Week plans", "## Coach workouts")
INSTRUCTIONS = """You are the owner's training coach, answering in a small chat panel of their phone app.
Be brief and plain: a few sentences, no headings or tables.

The working folder is their training folder. What was actually done is only in `sessions/`, `cardio/`
and `bodyweight/` (start with SUMMARY.md); a schedule or plan is not evidence. Programs are in
`definitions/`. To change a day, write a coach workout to `workouts/<id>.json`; for a week, a plan in
`week-plans/`. Never write anywhere else. The formats follow. Nothing here can check a file, so follow
them exactly, and use only move and slot ids you have read in this folder."""


def formats() -> str:
    """The two file formats, from the same document people read."""
    try:
        text = FORMATS.read_text()
    except OSError:
        return ""
    parts = text.split("\n## ")
    return "\n\n".join("## " + part for part in parts[1:] if ("## " + part).startswith(SECTIONS))


def arguments(claude: str, data: Path, session: str | None, model: str | None) -> list[str]:
    command = [
        claude, "-p", "--output-format", "json",
        "--append-system-prompt", f"{INSTRUCTIONS}\n\n{formats()}",
        "--tools", "Read,Glob,Grep,Write,Edit",
        # Anything not allowed below is refused without asking. An Edit rule
        # covers every tool that writes files. `//` starts an absolute path.
        "--permission-mode", "dontAsk",
        "--allowedTools", f"Read(/{data}/**)", *[f"Edit(/{data}/{folder}/**)" for folder in WRITABLE],
        "--setting-sources", "", "--strict-mcp-config",
    ]
    if model:
        command += ["--model", model]
    if session:
        command += ["--resume", session]
    return command


def ask(command: list[str], prompt: str, data: Path) -> tuple[dict, str]:
    done = subprocess.run(command, input=prompt, capture_output=True, text=True, cwd=data)
    try:
        return json.loads(done.stdout), done.stderr.strip()
    except ValueError:
        return {}, done.stderr.strip() or done.stdout.strip()


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--claude", default=shutil.which("claude") or str(Path.home() / ".local/bin/claude"))
    parser.add_argument("--model", help="passed to claude; its own default without this")
    options = parser.parse_args()
    message = json.load(sys.stdin)
    data = Path(message["dataDir"]).resolve()
    for folder in WRITABLE:
        (data / folder).mkdir(exist_ok=True)
    session_file = data / "coach" / "claude-session"
    session = session_file.read_text().strip() if session_file.exists() else None

    result, error = ask(arguments(options.claude, data, session, options.model), message["prompt"], data)
    if session and "No conversation found" in error:
        result, error = ask(arguments(options.claude, data, None, options.model), message["prompt"], data)
    if result.get("session_id"):
        session_file.parent.mkdir(exist_ok=True)
        session_file.write_text(result["session_id"])
    if result.get("is_error") or not isinstance(result.get("result"), str):
        lines = (str(result.get("result") or "") or error or "Claude gave no answer").splitlines()
        print(f"Claude: {lines[-1]}", file=sys.stderr)
        return 1
    print(result["result"])
    return 0


if __name__ == "__main__":
    sys.exit(main())
