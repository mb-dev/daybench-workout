#!/usr/bin/env python3
"""Answers a coach message with an Orca chat, so the same conversation can be
read in Orca.

    server.py --coach "python3 integrations/orca.py --bot workout --chat Coach"

Reads the message as JSON on standard input (see scripts/progress/coach.py),
sends it to the bot's chat of that title, waits for the turn that took it and
prints that turn's final message.

The request id of each send is kept in {dataDir}/coach/orca-sends.json until
the message is settled, so trying a message again (after a slow answer or a
server restart) waits on the first send instead of sending it twice.
"""

from __future__ import annotations

import argparse
import json
import os
import shutil
import subprocess
import sys
import time
from pathlib import Path

PREFIX = "orca_session_id:"
APP_ORCA = "/Applications/Orca.app/Contents/Resources/bin/orca"
# What makes a command speak for the chat it was started from.
CALLER = ("ORCA_AGENT_SESSION_ID", "ORCA_TERMINAL_HANDLE", "ORCA_AGENT_SESSION_SPAWN_TOKEN", "ORCA_STRUCTURED_SESSION")


class Failed(Exception):
    """`settled` says the send will never be answered, so a retry may send again."""

    def __init__(self, reason: str, settled: bool = True):
        super().__init__(reason)
        self.settled = settled


class Orca:
    def __init__(self, command: str):
        self.command = command
        self.env = {key: value for key, value in os.environ.items() if key not in CALLER}

    def __call__(self, *arguments: str, timeout: float = 90) -> dict:
        """The `result` of one command. Arguments are passed as they are,
        never through a shell."""
        try:
            done = subprocess.run(
                [self.command, *arguments, "--json"], capture_output=True, text=True, timeout=timeout, env=self.env
            )
            reply = json.loads(done.stdout)
        except (OSError, subprocess.SubprocessError, ValueError):
            raise Failed("Orca could not be reached. Is it running on your computer?", settled=False)
        if not reply.get("ok"):
            # Says nothing about a message already sent, so that is kept.
            message = (reply.get("error") or {}).get("message", "the command failed")
            raise Failed(f"Orca: {message}".splitlines()[0], settled=False)
        return reply["result"]


def find_chat(orca: Orca, bot: str, title: str) -> str:
    chats = orca("bot", "chats", "--bot", bot)["chats"]
    named = [chat for chat in chats if chat.get("title") == title and not chat.get("closed")]
    if not named:
        raise Failed(f"No open chat called {title}. Open it in Orca, then try again.")
    return PREFIX + max(named, key=lambda chat: chat.get("lastActivityAt") or 0)["id"].removeprefix(PREFIX)


def wait(orca: Orca, request: str, deadline: float) -> None:
    """Returns once the turn that took the message answered. A turn that is
    still queued or running is waited on again; nothing is sent again."""
    while True:
        left = int(deadline - time.monotonic())
        if left <= 0:
            raise Failed("The coach is still working. Retry to keep waiting.", settled=False)
        result = orca("agent", "wait", request, "--timeout", str(min(left, 600)), timeout=min(left, 600) + 60)
        status = result.get("status")
        if status == "done":
            if result.get("outcome") != "success":
                stopped = "was stopped" if result.get("outcome") == "cancellation" else "failed"
                raise Failed(f"The coach's turn {stopped} before answering.")
            return
        if status == "timed_out":
            if blocked := result.get("blockedOn"):
                raise Failed(f"The coach is waiting for you to answer a {blocked} in Orca. Answer it, then retry.",
                             settled=False)
            continue
        if status == "refused":
            raise Failed(f"The coach refused the message: {result.get('message') or result.get('reason')}")
        if status == "fenced":
            raise Failed("The coach chat was cleared before it answered.")
        raise Failed("Orca can't tell whether the coach answered. Check the chat in Orca before retrying.")


def final_message(entries: list[dict], marker: str) -> str:
    """The last thing the coach said in the turn that took the message: after
    the message in the history and before whatever opened the next turn."""
    ours = [i for i, e in enumerate(entries) if e.get("role") == "user" and marker in (e.get("text") or "")]
    if ours:
        start = ours[-1] + 1
    elif not any(e.get("role") == "user" for e in entries):
        start = 0  # a turn longer than the page: all of it is this turn
    else:
        raise Failed("The answer could not be read. Look for it in the chat in Orca.")
    said = ""
    for entry in entries[start:]:
        if entry.get("role") == "user":
            break
        if entry.get("role") == "assistant" and (entry.get("text") or "").strip():
            said = entry["text"].strip()
    if not said:
        raise Failed("The coach ended its turn without saying anything. Look in the chat in Orca.")
    return said


class Sends:
    """message id -> the chat and request id of its send."""

    def __init__(self, path: Path):
        self.path = path
        try:
            self.entries = json.loads(path.read_text())
        except (OSError, ValueError):
            self.entries = {}

    def save(self, message_id: str, send: dict | None) -> None:
        self.entries.pop(message_id, None)
        if send:
            self.entries[message_id] = send
        self.path.parent.mkdir(parents=True, exist_ok=True)
        temp = self.path.with_suffix(".tmp")
        temp.write_text(json.dumps(self.entries))
        os.replace(temp, self.path)


def answer(message: dict, orca: Orca, bot: str, title: str, sends: Sends, seconds: float) -> str:
    key = message["id"]
    send = sends.entries.get(key)
    if not send:
        chat = find_chat(orca, bot, title)
        result = orca("agent", "send", chat, "--text", message["prompt"])
        if result.get("status") != "accepted":
            raise Failed(f"The coach refused the message: {result.get('message') or result.get('code')}")
        send = {"chat": chat, "request": result["receipt"]["requestId"]}
        sends.save(key, send)
    try:
        wait(orca, send["request"], time.monotonic() + seconds)
        entries = orca("agent", "read", send["chat"], "--limit", "100")["entries"]
        reply = final_message(entries, f"(message {key})")
    except Failed as failure:
        if failure.settled:
            sends.save(key, None)
        raise
    sends.save(key, None)
    return reply


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--bot", required=True, help="the bot whose chat answers")
    parser.add_argument("--chat", default="Coach", help="the chat's title")
    parser.add_argument("--orca", default=shutil.which("orca") or APP_ORCA)
    parser.add_argument("--wait", type=float, default=840, help="seconds to wait for an answer before giving up for now")
    options = parser.parse_args()
    message = json.load(sys.stdin)
    sends = Sends(Path(message["dataDir"]) / "coach" / "orca-sends.json")
    try:
        print(answer(message, Orca(options.orca), options.bot, options.chat, sends, options.wait))
    except Failed as failure:
        print(failure, file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
