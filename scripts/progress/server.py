#!/usr/bin/env python3
"""Receiver for the workout app's published progress.

The phone POSTs one JSON document per closed session, standalone cardio log
and body-weight entry. This server validates and stores them as plain files
under --data-dir so an agent can read the files directly:

    {data-dir}/sessions/{id}.json
    {data-dir}/cardio/{id}.json
    {data-dir}/bodyweight/{id}.json
    {data-dir}/index.json      machine-readable list of everything stored
    {data-dir}/SUMMARY.md      sessions by date, newest first

It also serves, read-only, the program and exercise-pack definition files in
    {data-dir}/definitions/programs/*.json
    {data-dir}/definitions/packs/*.json
(`GET /v1/definitions`, `GET /v1/definitions/{programs|packs}/{id}`). Nothing
can upload a definition over HTTP; `offer-definitions.py` copies them in.

It serves the coach's dated workouts too, read-only, from
    {data-dir}/workouts/<id>.json
(`GET /v1/workouts`).

A paired phone may take back one of its documents
(`DELETE /v1/documents/{kind}/{id}`). The file moves to
    {data-dir}/removed/{kind}/{id}.{time}.json
and leaves the index and the summary. Nothing else removes a document.

The gyms the athlete trains at are in
    {data-dir}/gyms/<id>.json
(`GET /v1/gyms`, `PUT /v1/gyms/<id>`), only ever for a paired phone. The
latest edit wins and the version it replaces is kept in gyms/history/.

{data-dir}/athlete.json names the athlete's programs and their start dates,
the units and the usual gym (`GET` and `PUT /v1/athlete`), under the same
rules, with old versions in athlete-history/. A definition file may carry
`"since": 2`; it is then offered only to apps that say they understand it
(header `X-Workout-Content`), so older installs are not handed it.

Apple Health daily summaries, one file per month, go to a separate folder:
    {health-dir}/daily/YYYY-MM.json
(`POST /v1/health/daily/{YYYY-MM}`). They are write-only over the network: no
request returns them, and they are in no index, summary or log line.

Phones pair with `pair.py` and each gets its own token (`GET /pair/{code}`,
`POST /v1/pair`). With --coach, `POST` and `GET /v1/coach/messages` carry the
coach chat, only ever for a paired phone; see coach.py.

Python 3 standard library only. See README.md and docs/progress-publishing.md.
"""

from __future__ import annotations

import argparse
import hashlib
import hmac
import json
import os
import re
import shlex
import shutil
import signal
import subprocess
import sys
import tempfile
import threading
from datetime import datetime, timezone
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from urllib.parse import parse_qs, unquote, urlsplit

import pairing
from coach import MAX_TEXT, CoachChat, context_problem

KINDS = ("sessions", "cardio", "bodyweight")
# Definition folders under {data-dir}/definitions and the `kind` each one's
# files must declare.
DEFINITION_KINDS = {"programs": "program", "packs": "exercise-pack"}
# A definition's version: dotted non-negative integers; a file that carries
# none is version "1".
VERSION_PATTERN = re.compile(r"^[0-9]+(\.[0-9]+)*$")
# Document ids are UUIDs today; the pattern also admits '|' because other
# export ids (session target snapshots) use it as a separator. A leading dot
# is rejected separately so an id can never name a hidden file or "..".
ID_PATTERN = re.compile(r"^[A-Za-z0-9._|-]{1,128}$")
HEALTH_MONTH_PATTERN = re.compile(r"^[0-9]{4}-(0[1-9]|1[0-2])$")
MAX_BODY_BYTES = 5 * 1024 * 1024
# Bodies up to this size are read and discarded before answering 413, so the
# client sees the status instead of a reset connection.
MAX_DRAIN_BYTES = 32 * 1024 * 1024
MAX_PAIR_BYTES = 1000
MAX_MESSAGE_BYTES = 64 * 1024
MAX_GYM_BYTES = 256 * 1024
# A pairing code in a request line, which must not reach the log.
CODE_IN_PATH = re.compile(r"(/pair/)[^ ?\"']+")


def valid_id(value: str) -> bool:
    return bool(ID_PATTERN.fullmatch(value)) and not value.startswith(".")


def sha256_hex(data: bytes) -> str:
    return hashlib.sha256(data).hexdigest()


def health_daily_problem(doc: dict, month: str) -> str | None:
    """Why `doc` is not the daily health file for `month`, or None when it
    is. The only check of that format; the phone's side is
    HealthDailyDocument.swift. Never quotes the document."""
    if doc.get("kind") != "health-daily" or doc.get("schemaVersion") != 1:
        return "body is not a version 1 health-daily document"
    days = doc.get("days")
    if not isinstance(days, list) or not all(
        isinstance(day, dict) and str(day.get("date")).startswith(month + "-") for day in days
    ):
        return "days must be a list of days in that month"
    return None


def tailscale_ipv4() -> str | None:
    """The machine's Tailscale IPv4, or None when the CLI is absent or fails."""
    if shutil.which("tailscale") is None:
        return None
    try:
        out = subprocess.run(
            ["tailscale", "ip", "-4"], capture_output=True, text=True, timeout=5, check=True
        ).stdout
    except (OSError, subprocess.SubprocessError):
        return None
    lines = out.split()
    return lines[0] if lines else None


def default_bind() -> str:
    """Never 0.0.0.0: the tailnet address if there is one, else loopback."""
    return tailscale_ipv4() or "127.0.0.1"


def health_dir_problem(health_dir: Path, data_dir: Path) -> str | None:
    """Why health files must not go to `health_dir`, or None. Looks through
    symlinks, and at the `daily` folder too in case that is one."""
    for folder in (health_dir, health_dir / "daily"):
        resolved = folder.resolve()
        for parent in (resolved, *resolved.parents):
            same = parent == data_dir.resolve() or (
                parent.exists() and data_dir.exists() and parent.samefile(data_dir)
            )
            if same:
                return f"the health folder {health_dir} is inside the data folder {data_dir}"
            if (parent / ".git").exists():
                return f"the health folder {health_dir} is inside the git repository {parent}"
    return None


def write_atomically(path: Path, data: bytes) -> None:
    """Replaces `path` in one step; the file is readable by its owner only."""
    fd, temp_name = tempfile.mkstemp(dir=path.parent, prefix=".incoming-", suffix=".tmp")
    try:
        with os.fdopen(fd, "wb") as handle:
            handle.write(data)
            handle.flush()
            os.fsync(handle.fileno())
        os.replace(temp_name, path)
    except BaseException:
        try:
            os.unlink(temp_name)
        except OSError:
            pass
        raise


class HealthStore:
    """Writes the daily health files. Has no way to read one back out."""

    def __init__(self, root: Path):
        self.folder = root / "daily"
        self.lock = threading.Lock()

    def put(self, month: str, data: bytes) -> tuple[bool, bool]:
        """Same answer as `Store.put`: (stored, created)."""
        path = self.folder / f"{month}.json"
        with self.lock:
            self._make_private(self.folder)
            created = not path.exists()
            if not created and path.read_bytes() == data:
                return False, False
            write_atomically(path, data)
            return True, created

    def _make_private(self, folder: Path) -> None:
        """Creates missing folders as 0700; existing ones are left alone."""
        if folder.is_dir():
            return
        self._make_private(folder.parent)
        folder.mkdir(mode=0o700)


class Definitions:
    """The definition files offered to the phone, read from disk on every
    request so a copy made while the server runs is offered at once. Never
    written by the server."""

    def __init__(self, root: Path):
        self.root = root

    def _scan(self) -> dict[tuple[str, str], tuple[dict, bytes]]:
        found: dict[tuple[str, str], tuple[dict, bytes]] = {}
        duplicates: set[tuple[str, str]] = set()
        for folder, declared_kind in DEFINITION_KINDS.items():
            for path in sorted((self.root / folder).glob("*.json")):
                try:
                    data = path.read_bytes()
                    doc = json.loads(data)
                except (OSError, ValueError) as error:
                    print(f"skipping unreadable definition {path}: {error}", file=sys.stderr)
                    continue
                version = doc.get("version", "1") if isinstance(doc, dict) else None
                if (
                    not isinstance(doc, dict)
                    or doc.get("kind") != declared_kind
                    or not isinstance(doc.get("id"), str)
                    or not valid_id(doc["id"])
                    or not isinstance(version, str)
                    or not VERSION_PATTERN.fullmatch(version)
                ):
                    print(f"skipping {path}: not a valid {declared_kind} definition", file=sys.stderr)
                    continue
                key = (folder, doc["id"])
                if key in found:
                    duplicates.add(key)
                found[key] = ({"kind": folder, "id": doc["id"], "version": version, "sha256": sha256_hex(data)}, data)
        for key in duplicates:
            print(f"skipping {key[0]}/{key[1]}: more than one file declares this id", file=sys.stderr)
            del found[key]
        return found

    def index(self, level: int = 1) -> list[dict]:
        """What to offer a phone that understands content up to `level`. A
        file's `since` names the lowest level that can use it, so an older
        app is never handed a definition it would refuse."""
        offered = []
        for _, (entry, data) in sorted(self._scan().items()):
            since = json.loads(data).get("since", 1)
            if not isinstance(since, int) or since <= level:
                offered.append(entry)
        return offered

    def read(self, kind: str, definition_id: str) -> bytes | None:
        found = self._scan().get((kind, definition_id))
        return found[1] if found else None


def edited(gym: dict) -> datetime:
    """When a gym or athlete file was last changed; one that does not say
    counts as oldest."""
    try:
        when = datetime.fromisoformat(str(gym.get("updatedAt")).replace("Z", "+00:00"))
    except ValueError:
        return datetime.min.replace(tzinfo=timezone.utc)
    return when if when.tzinfo else when.replace(tzinfo=timezone.utc)


def gym_problem(doc: dict, gym_id: str) -> str | None:
    """Why `doc` cannot be stored as gym `gym_id`, or None. The app checks
    the contents; this keeps out what is not a gym file."""
    if doc.get("kind") != "gym" or doc.get("schema_version") != 1:
        return "body is not a version 1 gym"
    if doc.get("id") != gym_id:
        return "the gym's id differs from the one in the address"
    if not isinstance(doc.get("name"), str):
        return "a gym needs a name"
    for key in ("sections", "machines", "racks", "equipment"):
        if not isinstance(doc.get(key, []), list):
            return f"{key} must be a list"
    return None


def keep_latest(path: Path, doc: dict, history: Path) -> dict:
    """Stores `doc` at `path` unless the one held was edited later, keeping
    whichever version loses. Returns the version that is now current."""

    def keep(data: bytes) -> None:
        history.mkdir(exist_ok=True)
        stamp = datetime.now(timezone.utc).strftime("%Y%m%dT%H%M%S%fZ")
        write_atomically(history / f"{path.stem}.{stamp}.json", data)

    data = (json.dumps(doc, indent=2, sort_keys=True) + "\n").encode()
    path.parent.mkdir(parents=True, exist_ok=True)
    try:
        held = path.read_bytes()
    except FileNotFoundError:
        held = None
    if held is not None:
        try:
            current = json.loads(held)
        except ValueError:
            current = None
        if current == doc:
            return doc
        if isinstance(current, dict) and edited(current) > edited(doc):
            keep(data)
            return current
        keep(held)
    write_atomically(path, data)
    return doc


def athlete_problem(doc: dict) -> str | None:
    """Why `doc` is not an athlete file, or None."""
    if doc.get("kind") != "athlete" or doc.get("schema_version") != 1:
        return "body is not a version 1 athlete file"
    programs = doc.get("programs", [])
    if not isinstance(programs, list) or not all(
        isinstance(entry, dict) and isinstance(entry.get("program"), str) and isinstance(entry.get("startDate"), str)
        for entry in programs
    ):
        return "programs must be a list of {program, startDate}"
    return None


class Athlete:
    """{data-dir}/athlete.json: which programs, from when, in which units and
    at which gym. Read from disk on every request."""

    def __init__(self, root: Path):
        self.path = root / "athlete.json"
        self.history = root / "athlete-history"
        self.lock = threading.Lock()

    def get(self) -> dict | None:
        try:
            doc = json.loads(self.path.read_bytes())
        except FileNotFoundError:
            return None
        except (OSError, ValueError) as error:
            print(f"skipping unreadable athlete file {self.path}: {error}", file=sys.stderr)
            return None
        if isinstance(doc, dict) and athlete_problem(doc) is None:
            return doc
        print(f"skipping {self.path}: not an athlete file", file=sys.stderr)
        return None

    def put(self, doc: dict) -> dict:
        with self.lock:
            return keep_latest(self.path, doc, self.history)


class Gyms:
    """{data-dir}/gyms: read from disk on every request, so a file written
    on this computer is offered at once."""

    def __init__(self, folder: Path):
        self.folder = folder
        self.lock = threading.Lock()

    def all(self) -> dict:
        gyms, skipped = [], []
        for path in sorted(self.folder.glob("*.json")):
            try:
                doc = json.loads(path.read_bytes())
            except (OSError, ValueError) as error:
                print(f"skipping unreadable gym {path}: {error}", file=sys.stderr)
                skipped.append(path.stem)
                continue
            if isinstance(doc, dict) and gym_problem(doc, path.stem) is None:
                gyms.append(doc)
            else:
                print(f"skipping {path}: not a gym named after its id", file=sys.stderr)
                skipped.append(path.stem)
        return {"gyms": gyms, "skipped": skipped}

    def put(self, doc: dict) -> dict:
        with self.lock:
            return keep_latest(self.folder / f"{doc['id']}.json", doc, self.folder / "history")


class Store:
    """Files on disk plus an in-memory index of what they contain."""

    def __init__(self, data_dir: Path):
        self.root = data_dir
        self.lock = threading.Lock()
        self.entries: dict[tuple[str, str], dict] = {}
        for kind in KINDS:
            (self.root / kind).mkdir(parents=True, exist_ok=True)
        self._scan()
        self._write_derived()

    def path_for(self, kind: str, doc_id: str) -> Path:
        return self.root / kind / f"{doc_id}.json"

    def _scan(self) -> None:
        for kind in KINDS:
            for path in sorted((self.root / kind).glob("*.json")):
                try:
                    data = path.read_bytes()
                    self.entries[(kind, path.stem)] = self._entry(kind, path.stem, data)
                except (OSError, ValueError) as error:
                    print(f"skipping unreadable {path}: {error}", file=sys.stderr)

    @staticmethod
    def _entry(kind: str, doc_id: str, data: bytes) -> dict:
        doc = json.loads(data)
        if not isinstance(doc, dict):
            raise ValueError("document is not a JSON object")
        entry = {
            "kind": kind,
            "id": doc_id,
            "sha256": sha256_hex(data),
            "date": doc.get("date"),
            "dayID": doc.get("dayID"),
            "programID": doc.get("programID"),
        }
        if kind == "sessions":
            entry["dayName"] = doc.get("dayName")
            entry["programVersion"] = doc.get("programVersion")
            # Set when the session was a planned substitute: the scheduled
            # day it counts as. dayID stays the day actually run.
            entry["standsInForDayID"] = doc.get("standsInForDayID")
            entry["setCount"] = len(doc.get("sets") or [])
            entry["endedEarly"] = bool(doc.get("endedEarly"))
        elif kind == "cardio":
            entry["activityKind"] = doc.get("activityKind")
            entry["durationSeconds"] = doc.get("totalDurationSeconds")
        else:
            entry["weight"] = doc.get("weight")
        return entry

    def put(self, kind: str, doc_id: str, data: bytes) -> tuple[bool, bool]:
        """Stores the document. Returns (stored, created); stored is False
        when identical bytes were already there."""
        entry = self._entry(kind, doc_id, data)
        path = self.path_for(kind, doc_id)
        with self.lock:
            existing = self.entries.get((kind, doc_id))
            if existing is not None and existing["sha256"] == entry["sha256"] and path.exists():
                return False, False
            created = not path.exists()
            path.parent.mkdir(parents=True, exist_ok=True)
            write_atomically(path, data)
            self.entries[(kind, doc_id)] = entry
            self._write_derived()
            return True, created

    def remove(self, kind: str, doc_id: str) -> bool:
        """Moves the document to {data-dir}/removed. False when it was not
        there."""
        path = self.path_for(kind, doc_id)
        with self.lock:
            found = path.exists()
            if found:
                folder = self.root / "removed" / kind
                folder.mkdir(parents=True, exist_ok=True)
                stamp = datetime.now(timezone.utc).strftime("%Y%m%dT%H%M%S%fZ")
                os.replace(path, folder / f"{doc_id}.{stamp}.json")
            if self.entries.pop((kind, doc_id), None) is not None:
                self._write_derived()
            return found

    def index(self) -> list[dict]:
        """What is stored now. A phone sends again what is not listed, so a
        file that is gone from the disk is not listed either."""
        with self.lock:
            gone = [key for key in self.entries if not self.path_for(*key).exists()]
            if gone:
                for key in gone:
                    del self.entries[key]
                self.root.mkdir(parents=True, exist_ok=True)
                self._write_derived()
            return self._sorted_entries()

    def read(self, kind: str, doc_id: str) -> bytes | None:
        try:
            return self.path_for(kind, doc_id).read_bytes()
        except OSError:
            return None

    def _sorted_entries(self) -> list[dict]:
        return sorted(
            self.entries.values(),
            key=lambda e: (e.get("date") or "", e["kind"], e["id"]),
            reverse=True,
        )

    def _write_derived(self) -> None:
        entries = self._sorted_entries()
        self._atomic_text(self.root / "index.json", json.dumps(entries, indent=2, sort_keys=True) + "\n")
        self._atomic_text(self.root / "SUMMARY.md", render_summary(entries))

    @staticmethod
    def _atomic_text(path: Path, text: str) -> None:
        fd, temp_name = tempfile.mkstemp(dir=path.parent, prefix=".incoming-", suffix=".tmp")
        with os.fdopen(fd, "w", encoding="utf-8") as handle:
            handle.write(text)
        os.replace(temp_name, path)


def render_summary(entries: list[dict]) -> str:
    sessions = [e for e in entries if e["kind"] == "sessions"]
    cardio = [e for e in entries if e["kind"] == "cardio"]
    weights = [e for e in entries if e["kind"] == "bodyweight"]
    lines = [
        "# Published training log",
        "",
        "Logged sessions are the only record of what happened; the schedule is not evidence.",
        "Dates are UTC as published by the phone. Full detail is in `sessions/{id}.json`.",
        "",
        f"## Sessions ({len(sessions)}), newest first",
        "",
        "| Date | Day | Program | Sets logged | Ended early | File |",
        "| --- | --- | --- | --- | --- | --- |",
    ]
    for e in sessions:
        lines.append(
            "| {date} | {day} | {program} | {sets} | {early} | sessions/{id}.json |".format(
                date=e.get("date") or "?",
                day=cell(e.get("dayName") or e.get("dayID"))
                + (f" (stands in for {cell(e['standsInForDayID'])})" if e.get("standsInForDayID") else ""),
                program=cell(e.get("programID")) + (f" v{cell(e['programVersion'])}" if e.get("programVersion") else ""),
                sets=e.get("setCount", 0),
                early="yes" if e.get("endedEarly") else "no",
                id=e["id"],
            )
        )
    lines += ["", f"## Standalone cardio ({len(cardio)}), newest first", ""]
    for e in cardio:
        minutes = (e.get("durationSeconds") or 0) // 60
        lines.append(f"- {e.get('date') or '?'}: {cell(e.get('activityKind'))}, {minutes} min (cardio/{e['id']}.json)")
    lines += ["", f"## Body weight ({len(weights)}), newest first", ""]
    for e in weights:
        weight = e.get("weight") or {}
        lines.append(f"- {e.get('date') or '?'}: {weight.get('value', '?')} {weight.get('unit', '')}".rstrip())
    return "\n".join(lines) + "\n"


def cell(value) -> str:
    return str(value).replace("|", "/") if value else "-"


class Handler(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"
    server_version = "workout-progress"

    # --- plumbing ---------------------------------------------------------

    @property
    def store(self) -> Store:
        return self.server.store  # type: ignore[attr-defined]

    @property
    def definitions(self) -> Definitions:
        return self.server.definitions  # type: ignore[attr-defined]

    def week_plans(self) -> list[dict]:
        """Every week plan in {data-dir}/week-plans, read from disk on each
        request and served whole: the files are small and the phone decides
        which apply. Never written by the server."""
        plans = []
        for path in sorted((self.store.root / "week-plans").glob("*.json")):
            try:
                doc = json.loads(path.read_bytes())
            except (OSError, ValueError) as error:
                print(f"skipping unreadable week plan {path}: {error}", file=sys.stderr)
                continue
            if isinstance(doc, dict) and doc.get("kind") == "week-plan":
                plans.append(doc)
            else:
                print(f"skipping {path}: not a week plan", file=sys.stderr)
        return plans

    def workouts(self) -> dict | None:
        """Every coach workout in {data-dir}/workouts, or None when there is
        no such folder. A file that cannot be read as a workout named after
        its id is listed in `skipped`, so the phone keeps the copy it has
        instead of taking it as withdrawn. Never written by the server."""
        folder = self.store.root / "workouts"
        if not folder.is_dir():
            return None
        workouts, skipped = [], []
        for path in sorted(folder.glob("*.json")):
            try:
                doc = json.loads(path.read_bytes())
            except (OSError, ValueError) as error:
                print(f"skipping unreadable workout {path}: {error}", file=sys.stderr)
                skipped.append(path.stem)
                continue
            if isinstance(doc, dict) and doc.get("kind") == "workout" and doc.get("id") == path.stem:
                workouts.append(doc)
            else:
                print(f"skipping {path}: not a workout named after its id", file=sys.stderr)
                skipped.append(path.stem)
        return {"workouts": workouts, "skipped": skipped}

    def log_message(self, format, *args):  # noqa: A002 - stdlib signature
        if not getattr(self.server, "quiet", False):
            super().log_message("%s", CODE_IN_PATH.sub(r"\1…", format % args))

    def log_request(self, code="-", size="-"):
        """Health requests are logged without their month."""
        parts = self.segments()
        if parts[:2] == ["v1", "health"]:
            self.log_message('"%s /v1/health" %s', self.command, getattr(code, "value", code))
        else:
            super().log_request(code, size)

    def reply(self, status: int, payload, close: bool = False, content_type: str = "application/json") -> None:
        body = payload if isinstance(payload, bytes) else (json.dumps(payload) + "\n").encode()
        self.send_response(status)
        self.send_header("Content-Type", content_type)
        if content_type.startswith("text/html"):
            self.send_header("Cache-Control", "no-store")
            self.send_header("Referrer-Policy", "no-referrer")
        self.send_header("Content-Length", str(len(body)))
        if close:
            self.send_header("Connection", "close")
            self.close_connection = True
        self.end_headers()
        self.wfile.write(body)

    def error(self, status: int, message: str, close: bool = False) -> None:
        self.reply(status, {"error": message}, close=close)

    def bearer(self) -> str:
        scheme, _, presented = self.headers.get("Authorization", "").partition(" ")
        return presented.strip() if scheme.lower() == "bearer" else ""

    def paired(self) -> bool:
        token = self.bearer()
        return bool(token) and self.server.pairing.phone_for(token) is not None  # type: ignore[attr-defined]

    def authorized(self) -> bool:
        """For every route but pairing and the coach: open unless the server
        was given a shared token or told to require pairing."""
        shared = getattr(self.server, "token", None)
        if not shared and not self.server.require_pairing:  # type: ignore[attr-defined]
            return True
        if shared and hmac.compare_digest(self.bearer().encode(), shared.encode()):
            return True
        return self.paired()

    def segments(self) -> list[str]:
        return [unquote(part) for part in urlsplit(self.path).path.split("/")[1:]]

    # --- routes -----------------------------------------------------------

    def do_GET(self) -> None:  # noqa: N802 - stdlib name
        parts = self.segments()
        if parts == ["healthz"]:
            return self.reply(200, {"ok": True})
        if len(parts) == 2 and parts[0] == "pair":
            return self.pair_page(parts[1])
        if parts == ["v1", "coach", "messages"]:
            return self.coach_messages()
        if parts == ["v1", "gyms"]:
            if not self.paired():
                return self.error(401, "pair this phone to sync gyms")
            return self.reply(200, self.server.gyms.all())  # type: ignore[attr-defined]
        if parts == ["v1", "athlete"]:
            if not self.paired():
                return self.error(401, "pair this phone to sync the athlete file")
            athlete = self.server.athlete.get()  # type: ignore[attr-defined]
            if athlete is None:
                return self.error(404, "no athlete file")
            return self.reply(200, athlete)
        if not self.authorized():
            return self.error(401, "missing or wrong token")
        if parts == ["v1", "index"]:
            return self.reply(200, self.store.index())
        if parts == ["v1", "week-plans"]:
            return self.reply(200, self.week_plans())
        if parts == ["v1", "workouts"]:
            workouts = self.workouts()
            if workouts is None:
                return self.error(404, "no workouts folder")
            return self.reply(200, workouts)
        if parts == ["v1", "definitions"]:
            header = self.headers.get("X-Workout-Content", "")
            level = int(header) if header.isdigit() else 1
            return self.reply(200, self.definitions.index(level))
        if len(parts) == 4 and parts[:2] == ["v1", "definitions"]:
            kind, definition_id = parts[2], parts[3]
            if kind not in DEFINITION_KINDS or not valid_id(definition_id):
                return self.error(400, "bad kind or id")
            data = self.definitions.read(kind, definition_id)
            if data is None:
                return self.error(404, "no such definition")
            return self.reply(200, data)
        if len(parts) == 4 and parts[:2] == ["v1", "documents"]:
            kind, doc_id = parts[2], parts[3]
            if kind not in KINDS or not valid_id(doc_id):
                return self.error(400, "bad kind or id")
            data = self.store.read(kind, doc_id)
            if data is None:
                return self.error(404, "no such document")
            return self.reply(200, data)
        self.error(404, "not found")

    def do_POST(self) -> None:  # noqa: N802 - stdlib name
        parts = self.segments()
        if parts == ["v1", "pair"]:
            return self.pair()
        if parts == ["v1", "coach", "messages"]:
            return self.coach_post()
        is_document = len(parts) == 4 and parts[:2] == ["v1", "documents"]
        is_health = len(parts) == 4 and parts[:3] == ["v1", "health", "daily"]
        if not (is_document or is_health):
            return self.error(404, "not found", close=True)
        if not self.authorized():
            return self.error(401, "missing or wrong token", close=True)
        kind, doc_id = parts[2], parts[3]
        if is_health:
            if not HEALTH_MONTH_PATTERN.fullmatch(doc_id):
                return self.error(400, "the month must be YYYY-MM", close=True)
        elif kind not in KINDS:
            return self.error(400, "kind must be one of " + ", ".join(KINDS), close=True)
        elif not valid_id(doc_id):
            return self.error(400, "invalid document id", close=True)
        received = self.receive(doc_id)
        if received is None:
            return
        if is_health and self.server.health is None:  # type: ignore[attr-defined]
            return self.error(503, "this receiver's health folder may not be used; see its log")
        body, doc = received
        if is_health and (problem := health_daily_problem(doc, doc_id)):
            return self.error(400, problem)
        try:
            if is_health:
                stored, created = self.server.health.put(doc_id, body)  # type: ignore[attr-defined]
            else:
                stored, created = self.store.put(kind, doc_id, body)
        except OSError as error:
            return self.error(500, f"could not store document: {error.strerror}")
        self.reply(201 if created else 200, {"id": doc_id, "sha256": sha256_hex(body), "stored": stored})

    def do_PUT(self) -> None:  # noqa: N802 - stdlib name
        parts = self.segments()
        if parts == ["v1", "athlete"]:
            gym_id = None
        elif len(parts) == 3 and parts[:2] == ["v1", "gyms"]:
            gym_id = parts[2]
        else:
            return self.error(404, "not found", close=True)
        what = "the athlete file" if gym_id is None else "gyms"
        if not self.paired():
            return self.error(401, f"pair this phone to sync {what}", close=True)
        if gym_id is not None and not valid_id(gym_id):
            return self.error(400, "invalid gym id", close=True)
        doc = self.small_body(MAX_GYM_BYTES)
        if doc is None:
            return
        problem = athlete_problem(doc) if gym_id is None else gym_problem(doc, gym_id)
        if problem:
            return self.error(400, problem)
        try:
            if gym_id is None:
                current = self.server.athlete.put(doc)  # type: ignore[attr-defined]
            else:
                current = self.server.gyms.put(doc)  # type: ignore[attr-defined]
        except OSError as error:
            return self.error(500, f"could not store {what}: {error.strerror}")
        self.reply(200, current)

    def do_DELETE(self) -> None:  # noqa: N802 - stdlib name
        parts = self.segments()
        if len(parts) != 4 or parts[:2] != ["v1", "documents"]:
            return self.error(404, "not found", close=True)
        if not self.paired():
            return self.error(401, "pair this phone to remove a document", close=True)
        kind, doc_id = parts[2], parts[3]
        if kind not in KINDS or not valid_id(doc_id):
            return self.error(400, "bad kind or id", close=True)
        try:
            removed = self.store.remove(kind, doc_id)
        except OSError as error:
            return self.error(500, f"could not remove the document: {error.strerror}", close=True)
        self.reply(200, {"id": doc_id, "removed": removed})

    # --- pairing and the coach --------------------------------------------

    def pair_page(self, code: str) -> None:
        host = self.headers.get("Host", "")
        if not pairing.HOST_PATTERN.fullmatch(host):
            return self.error(404, "not found")
        current = self.server.pairing.code_is_current(code)  # type: ignore[attr-defined]
        self.reply(
            200 if current else 410,
            pairing.pair_page(host, code) if current else pairing.EXPIRED_PAGE,
            content_type="text/html; charset=utf-8",
        )

    def small_body(self, limit: int) -> dict | None:
        """The posted JSON object, or None once the request is answered."""
        try:
            length = int(self.headers.get("Content-Length", ""))
        except ValueError:
            return self.error(411, "Content-Length required", close=True)
        if not 0 <= length <= limit:
            self.drain(length)
            return self.error(413, "body is too large", close=True)
        try:
            doc = json.loads(self.rfile.read(length))
        except ValueError:
            return self.error(400, "body is not valid JSON")
        if not isinstance(doc, dict):
            return self.error(400, "body must be a JSON object")
        return doc

    def pair(self) -> None:
        doc = self.small_body(MAX_PAIR_BYTES)
        if doc is None:
            return
        code, device = doc.get("code"), doc.get("device")
        token = None
        if isinstance(code, str):
            token = self.server.pairing.redeem(code, device if isinstance(device, str) else "")  # type: ignore[attr-defined]
        if token is None:
            return self.error(403, "this pairing code was already used or has expired")
        self.reply(200, {"token": token})

    def coach(self, close: bool = False) -> CoachChat | None:
        """The chat, for a paired phone only: its messages reach an agent on
        this computer, so no other setting opens it."""
        if not self.paired():
            return self.error(401, "pair this phone to use the coach", close=close)
        if self.server.coach is None:  # type: ignore[attr-defined]
            return self.error(404, "no coach is connected", close=close)
        return self.server.coach  # type: ignore[attr-defined]

    def coach_messages(self) -> None:
        chat = self.coach()
        if chat is None:
            return
        query = parse_qs(urlsplit(self.path).query)
        try:
            after = int(query.get("after", ["0"])[0])
            wait = float(query.get("wait", ["25"])[0])
        except ValueError:
            return self.error(400, "after and wait must be numbers")
        self.reply(200, chat.after(max(after, 0), max(wait, 0)))

    def coach_post(self) -> None:
        chat = self.coach(close=True)
        if chat is None:
            return
        doc = self.small_body(MAX_MESSAGE_BYTES)
        if doc is None:
            return
        message_id, text, context = doc.get("id"), doc.get("text"), doc.get("context", {})
        if not isinstance(message_id, str) or not valid_id(message_id):
            return self.error(400, "invalid message id")
        if not isinstance(text, str) or not text.strip() or len(text) > MAX_TEXT:
            return self.error(400, f"text must be 1 to {MAX_TEXT} characters")
        if problem := context_problem(context):
            return self.error(400, problem)
        self.reply(200, chat.post(message_id, text, context))

    def receive(self, doc_id: str) -> tuple[bytes, dict] | None:
        """The posted JSON object and its exact bytes, once size, hash and
        id are right. Otherwise answers the request and returns None."""
        if not self.headers.get("Content-Type", "").lower().startswith("application/json"):
            return self.error(415, "Content-Type must be application/json", close=True)
        try:
            length = int(self.headers.get("Content-Length", ""))
        except ValueError:
            return self.error(411, "Content-Length required", close=True)
        if length < 0:
            return self.error(400, "bad Content-Length", close=True)
        if length > MAX_BODY_BYTES:
            self.drain(length)
            return self.error(413, f"body exceeds {MAX_BODY_BYTES} bytes", close=True)
        body = self.rfile.read(length)
        claimed = self.headers.get("X-Content-SHA256", "").strip().lower()
        if claimed != sha256_hex(body):
            return self.error(400, "X-Content-SHA256 does not match the body")
        try:
            doc = json.loads(body)
        except ValueError:
            return self.error(400, "body is not valid JSON")
        if not isinstance(doc, dict):
            return self.error(400, "body must be a JSON object")
        if doc.get("id") != doc_id:
            return self.error(400, "body id does not match the URL id")
        return body, doc

    def drain(self, length: int) -> None:
        remaining = min(length, MAX_DRAIN_BYTES)
        while remaining > 0:
            chunk = self.rfile.read(min(remaining, 1 << 16))
            if not chunk:
                break
            remaining -= len(chunk)


def make_server(
    data_dir: Path,
    health_dir: Path,
    bind: str,
    port: int,
    token: str | None = None,
    quiet: bool = False,
    state_dir: Path = pairing.DEFAULT_STATE_DIR,
    require_pairing: bool = False,
    coach: list[str] | None = None,
    coach_timeout: float = 900,
) -> ThreadingHTTPServer:
    """Takes no health files when they must not go to `health_dir`; workouts
    are served as usual."""
    problem = health_dir_problem(health_dir, data_dir)
    if problem:
        print(f"not taking Apple Health summaries: {problem}", file=sys.stderr, flush=True)
    if state_dir.resolve().is_relative_to(data_dir.resolve()):
        raise ValueError(f"the state folder {state_dir} must not be inside the data folder {data_dir}")
    server = ThreadingHTTPServer((bind, port), Handler)
    server.pairing = pairing.Pairing(state_dir)  # type: ignore[attr-defined]
    server.require_pairing = require_pairing  # type: ignore[attr-defined]
    server.coach = CoachChat(data_dir, coach, coach_timeout) if coach else None  # type: ignore[attr-defined]
    server.store = Store(data_dir)  # type: ignore[attr-defined]
    server.health = None if problem else HealthStore(health_dir)  # type: ignore[attr-defined]
    server.definitions = Definitions(data_dir / "definitions")  # type: ignore[attr-defined]
    server.gyms = Gyms(data_dir / "gyms")  # type: ignore[attr-defined]
    server.athlete = Athlete(data_dir)  # type: ignore[attr-defined]
    server.token = token  # type: ignore[attr-defined]
    server.quiet = quiet  # type: ignore[attr-defined]
    return server


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--data-dir", type=Path, default=Path.home() / "workout-progress")
    parser.add_argument(
        "--health-dir", type=Path, default=Path.home() / "health-data" / "apple-health",
        help="where Apple Health summaries go; never inside --data-dir or a git repository",
    )
    parser.add_argument("--port", type=int, default=8787)
    parser.add_argument("--bind", help="address to listen on (default: the Tailscale IPv4, else 127.0.0.1)")
    parser.add_argument("--token-file", type=Path, help="file holding the shared bearer token; without it no token is required")
    parser.add_argument(
        "--state-dir", type=Path, default=pairing.DEFAULT_STATE_DIR,
        help="where hashes of pairing codes and phone tokens are kept; never inside --data-dir",
    )
    parser.add_argument("--require-pairing", action="store_true", help="answer only paired phones (and the shared token)")
    parser.add_argument("--coach", help='command that answers a coach message, e.g. "python3 integrations/orca.py --bot workout"')
    parser.add_argument("--coach-timeout", type=float, default=900, help="seconds one answer may take")
    args = parser.parse_args()

    token = None
    if args.token_file:
        token = args.token_file.read_text().strip()
        if not token:
            parser.error("--token-file is empty")
    bind = args.bind or default_bind()
    try:
        server = make_server(
            args.data_dir.expanduser(), args.health_dir.expanduser(), bind, args.port, token,
            state_dir=args.state_dir.expanduser(), require_pairing=args.require_pairing,
            coach=shlex.split(args.coach) if args.coach else None, coach_timeout=args.coach_timeout,
        )
    except ValueError as error:
        parser.error(str(error))
    access = "pairing required" if args.require_pairing else "shared token required" if token else "open to phones without a token"
    print(
        f"workout progress receiver on http://{bind}:{args.port} -> {args.data_dir.expanduser()} "
        f"({access}{', coach connected' if args.coach else ''})",
        flush=True,
    )

    def terminate(*_):
        raise KeyboardInterrupt

    signal.signal(signal.SIGTERM, terminate)
    try:
        server.serve_forever()
    except KeyboardInterrupt:
        pass
    finally:
        if server.coach:  # type: ignore[attr-defined]
            server.coach.stop()  # type: ignore[attr-defined]
        server.server_close()
    return 0


if __name__ == "__main__":
    sys.exit(main())
