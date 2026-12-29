"""The coach chat: messages from the phone, answered one at a time by a command.

Kept in {data-dir}/coach/chat.json so that a restart loses nothing. The
command gets one message as JSON on standard input:

    {"id": ..., "text": ..., "context": {...}, "prompt": ..., "dataDir": ...}

`prompt` is the whole message as a coach should read it: marked as coming from
the app, with the context apart from the owner's words. It is the same every
time a message is tried. The command prints the reply and exits 0; a reply that
is only NO_REPLY is no text. Otherwise the last line of its standard error is
shown on the phone as why it failed.
"""

from __future__ import annotations

import json
import os
import signal
import subprocess
import sys
import threading
import time
from pathlib import Path

MAX_TEXT = 4000
MAX_CONTEXT_BYTES = 8000
MAX_WAIT = 25
CONTEXT_LABELS = (
    ("date", "Date"),
    ("dayID", "Program day"),
    ("dayName", "Day name"),
    ("workoutID", "Coach workout running or planned"),
    ("exercise", "Current exercise"),
    ("sets", "Sets logged for it"),
)


def context_problem(context) -> str | None:
    if not isinstance(context, dict):
        return "context must be an object"
    for key, value in context.items():
        values = value if key == "sets" and isinstance(value, list) else [value]
        if not all(isinstance(item, str) and "\n" not in item for item in values):
            return f"context {key} must be a line of text"
    if len(json.dumps(context).encode()) > MAX_CONTEXT_BYTES:
        return "context is too long"
    return None


def prompt(message_id: str, text: str, context: dict) -> str:
    lines = [f"From the Daybench app (message {message_id}).", "", "Context added by the app, not the owner's words:"]
    for key, label in CONTEXT_LABELS:
        if value := context.get(key):
            lines.append(f"- {label}: {'; '.join(value) if isinstance(value, list) else value}")
    lines += [
        "",
        "Your final message is shown in the app. Reply NO_REPLY to show nothing.",
        "",
        "The owner wrote:",
        text,
    ]
    return "\n".join(lines)


class CoachChat:
    def __init__(self, data_dir: Path, command: list[str], timeout: float = 900):
        self.data_dir = data_dir.resolve()
        self.command = command
        self.timeout = timeout
        self.path = self.data_dir / "coach" / "chat.json"
        self.path.parent.mkdir(mode=0o700, parents=True, exist_ok=True)
        self.changed = threading.Condition()
        self.process: subprocess.Popen | None = None
        self.stopping = False
        try:
            state = json.loads(self.path.read_text())
            self.seq, self.messages = state["seq"], state["messages"]
        except FileNotFoundError:
            self.seq, self.messages = 0, []
        # Anything the last run was answering is asked again, with the same id.
        with self.changed:
            for message in self.messages:
                if message["status"] == "working":
                    self._set(message, status="queued")
        threading.Thread(target=self._work, daemon=True).start()

    # --- state (callers hold self.changed) --------------------------------

    def _set(self, message: dict, **changes) -> None:
        self.seq += 1
        message.update(changes, seq=self.seq)
        self._save()

    def _save(self) -> None:
        temp = self.path.with_name(".chat.json.tmp")
        with os.fdopen(os.open(temp, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600), "w") as handle:
            json.dump({"seq": self.seq, "messages": self.messages}, handle)
        os.replace(temp, self.path)
        self.changed.notify_all()

    # --- what the server calls --------------------------------------------

    def post(self, message_id: str, text: str, context: dict) -> dict:
        """Queues a message. A repeated id is ignored, except that repeating
        a failed message tries it again."""
        with self.changed:
            for message in self.messages:
                if message["id"] == message_id:
                    if message["status"] == "failed":
                        self._set(message, status="queued", error=None)
                    return dict(message)
            message = {"id": message_id, "text": text, "context": context, "at": time.time(),
                       "reply": None, "error": None}
            self.messages.append(message)
            self._set(message, status="queued")
            return dict(message)

    def after(self, cursor: int, wait: float) -> dict:
        """Messages changed since `cursor`, waiting up to `wait` seconds for
        one. A cursor from a data folder that no longer exists starts over."""
        with self.changed:
            if cursor > self.seq:
                cursor = 0
            self.changed.wait_for(lambda: self.seq > cursor or self.stopping, timeout=min(wait, MAX_WAIT))
            return {"cursor": self.seq, "messages": [dict(m) for m in self.messages if m["seq"] > cursor]}

    def stop(self) -> None:
        """Ends a running command; its message stays to be asked again."""
        self.stopping = True
        self._kill()

    # --- the worker -------------------------------------------------------

    def _kill(self) -> None:
        process = self.process
        if process and process.poll() is None:
            try:
                os.killpg(process.pid, signal.SIGKILL)
            except OSError:
                pass

    def _work(self) -> None:
        while not self.stopping:
            with self.changed:
                self.changed.wait_for(lambda: any(m["status"] == "queued" for m in self.messages))
                message = next(m for m in self.messages if m["status"] == "queued")
                self._set(message, status="working")
                request = {key: message[key] for key in ("id", "text", "context")}
            request |= {"prompt": prompt(request["id"], request["text"], request["context"]),
                        "dataDir": str(self.data_dir)}
            reply, error = self._ask(request)
            with self.changed:
                if self.stopping:
                    return
                if error:
                    print(f"coach: message {request['id']} failed: {error}", file=sys.stderr, flush=True)
                    self._set(message, status="failed", error=error)
                else:
                    self._set(message, status="done", reply="" if reply == "NO_REPLY" else reply)

    def _ask(self, request: dict) -> tuple[str, str | None]:
        try:
            self.process = subprocess.Popen(
                self.command, stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.PIPE,
                text=True, start_new_session=True,
            )
        except OSError as error:
            return "", f"The coach command could not start: {error.strerror}"
        try:
            out, err = self.process.communicate(json.dumps(request), timeout=self.timeout)
        except subprocess.TimeoutExpired:
            self._kill()
            self.process.communicate()
            return "", "The coach took too long to answer."
        if self.process.returncode:
            lines = err.strip().splitlines()
            return "", lines[-1][:300] if lines else "The coach command failed."
        return out.strip(), None
