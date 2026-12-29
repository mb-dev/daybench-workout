"""Pairing, the coach chat and the two integrations.

    python3 scripts/progress/test_coach.py
"""

from __future__ import annotations

import hashlib
import io
import json
import subprocess
import sys
import tempfile
import threading
import time
import unittest
from contextlib import redirect_stderr, redirect_stdout
from pathlib import Path

import coach
import pairing
import server
from test_server import ServerTestCase, session_doc, encode

ROOT = Path(__file__).resolve().parent
sys.path.insert(0, str(ROOT.parent.parent / "integrations"))
import claude  # noqa: E402
import orca  # noqa: E402

# A coach command that does what the message says.
COMMAND = """
import json, sys, time
message = json.load(sys.stdin)
with open(message["dataDir"] + "/asked.jsonl", "a") as log:
    log.write(json.dumps(message) + "\\n")
text = message["text"]
if text.startswith("sleep "):
    time.sleep(float(text.split()[1]))
if text == "fail once":
    from pathlib import Path
    flag = Path(message["dataDir"]) / "failed-once"
    if not flag.exists():
        flag.touch()
        sys.exit("No open chat called Coach.")
print("NO_REPLY" if text == "quiet" else "re: " + text)
"""


class Paired(ServerTestCase):
    def pair(self, device="iPhone"):
        code = self.httpd.pairing.make_code()
        status, body = self.request("POST", "/v1/pair", json.dumps({"code": code, "device": device}))
        self.assertEqual(status, 200, body)
        return json.loads(body)["token"]

    @staticmethod
    def bearer(token):
        return {"Authorization": f"Bearer {token}"}

    def post_document(self, headers=None):
        body = encode(session_doc())
        return self.request("POST", "/v1/documents/sessions/s1", body, {
            "Content-Type": "application/json", "X-Content-SHA256": hashlib.sha256(body).hexdigest(), **(headers or {}),
        })[0]

    @property
    def state(self):
        return Path(self.tmp.name) / "state"


class PairingTests(Paired):
    def test_a_code_works_once_and_only_hashes_are_kept(self):
        code = self.httpd.pairing.make_code()
        status, body = self.request("POST", "/v1/pair", json.dumps({"code": code, "device": "Test phone"}))
        self.assertEqual(status, 200)
        token = json.loads(body)["token"]
        again = self.request("POST", "/v1/pair", json.dumps({"code": code}))
        self.assertEqual(again[0], 403)
        self.assertNotIn(token.encode(), again[1])
        kept = "".join(f"{p.name} {p.read_text()}" for p in self.state.rglob("*") if p.is_file())
        self.assertNotIn(token, kept)
        self.assertNotIn(code, kept)
        self.assertEqual([p["device"] for p in self.httpd.pairing.phones()], ["Test phone"])
        for path in self.state.rglob("*"):
            self.assertEqual(path.stat().st_mode & 0o077, 0, path)

    def test_wrong_and_expired_codes(self):
        expired = self.httpd.pairing.make_code(seconds=-1)
        for code in (expired, "0" * 24, "../phones", None, 7):
            self.assertEqual(self.request("POST", "/v1/pair", json.dumps({"code": code}))[0], 403, code)
        self.assertEqual(self.request("GET", f"/pair/{expired}")[0], 410)
        self.assertEqual(self.request("POST", "/v1/pair", "not json")[0], 400)
        self.assertEqual(self.request("POST", "/v1/pair", "x" * 5000)[0], 413)

    def test_the_page_opens_the_app_and_does_not_use_the_code(self):
        code = self.httpd.pairing.make_code()
        for _ in range(2):
            status, body = self.request("GET", f"/pair/{code}", headers={"Host": "workout.example.ts.net"})
            self.assertEqual(status, 200)
            self.assertIn(f"workout://pair?url=https%3A%2F%2Fworkout.example.ts.net&amp;code={code}".encode(), body)
            self.assertIn(b"<svg", body)
        local = self.request("GET", f"/pair/{code}", headers={"Host": "127.0.0.1:8787"})[1]
        self.assertIn(b"url=http%3A%2F%2F127.0.0.1%3A8787", local)
        self.assertEqual(self.request("GET", f"/pair/{code}", headers={"Host": 'a"><b>'})[0], 404)
        self.pair()

    def test_removed_phone_and_restart(self):
        first, second = self.pair("first"), self.pair("second")
        fresh = pairing.Pairing(self.state)  # what a restarted server reads
        self.assertIsNotNone(fresh.phone_for(first))
        self.assertTrue(fresh.remove(fresh.phones()[0]["id"]))
        self.assertFalse(fresh.remove("nope"))
        self.assertEqual(self.request("GET", "/v1/coach/messages?wait=0", headers=self.bearer(first))[0], 401)
        self.assertEqual(self.request("GET", "/v1/coach/messages?wait=0", headers=self.bearer(second))[0], 404)

    def test_other_routes_stay_open_until_pairing_is_required(self):
        self.assertEqual(self.post_document(), 201)
        self.assertEqual(self.request("GET", "/v1/index")[0], 200)
        # The coach is closed all the same, on this computer too.
        self.assertEqual(self.request("GET", "/v1/coach/messages")[0], 401)
        self.assertEqual(self.request("POST", "/v1/coach/messages", "{}")[0], 401)

    def test_the_log_has_no_code_or_token(self):
        self.httpd.quiet = False
        log = io.StringIO()
        with redirect_stderr(log):
            code = self.httpd.pairing.make_code()
            self.request("GET", f"/pair/{code}")
            self.request("POST", "/v1/pair", json.dumps({"code": "f" * 24}))
            token = json.loads(self.request("POST", "/v1/pair", json.dumps({"code": code}))[1])["token"]
            self.request("GET", "/v1/index", headers=self.bearer(token))
            self.request("PUT", f"/pair/{code}")  # no such method: logged as an error
        self.assertIn("/pair/…", log.getvalue())
        self.assertNotIn(code, log.getvalue())
        self.assertNotIn(token, log.getvalue())

    def test_the_command_line(self):
        def run(*args):
            return subprocess.run([sys.executable, str(ROOT / "pair.py"), "--state-dir", str(self.state), *args],
                                  capture_output=True, text=True)

        self.assertNotEqual(run().returncode, 0)
        refused = run("--url", "http://workout.example.ts.net")
        self.assertIn("https", refused.stderr)
        self.assertIn("https", run("--url", "http://100.64.0.1:8787").stderr)
        link = run("--url", "https://workout.example.ts.net/").stdout.strip()
        self.assertRegex(link, r"^https://workout\.example\.ts\.net/pair/[0-9a-f]{24}$")
        self.assertTrue(self.httpd.pairing.code_is_current(link.rsplit("/", 1)[1]))
        self.assertIn("/pair/", run().stdout)  # the address is remembered
        self.pair("Listed phone")
        listed = run("--list").stdout
        self.assertIn("Listed phone", listed)
        self.assertEqual(run("--remove", listed.split()[0]).returncode, 0)
        self.assertIn("No phone", run("--list").stdout)

    def test_the_state_folder_may_not_be_served(self):
        data = Path(self.tmp.name) / "data"
        with self.assertRaises(ValueError):
            server.make_server(data, self.health_dir, "127.0.0.1", 0, quiet=True, state_dir=data / "state")


class RequiredPairingTests(Paired):
    server_options = {"require_pairing": True}

    def test_every_route_needs_a_paired_phone(self):
        self.assertEqual(self.post_document(), 401)
        for path in ("/v1/index", "/v1/definitions", "/v1/week-plans", "/v1/workouts"):
            self.assertEqual(self.request("GET", path)[0], 401, path)
        token = self.pair()
        self.assertEqual(self.post_document(self.bearer(token)), 201)
        self.assertEqual(self.request("GET", "/v1/index", headers=self.bearer(token))[0], 200)
        self.assertEqual(self.request("GET", "/healthz")[0], 200)


class SharedTokenTests(Paired):
    token = "shared-secret"

    def test_shared_and_paired_tokens_both_work_but_only_a_paired_one_reaches_the_coach(self):
        self.assertEqual(self.request("GET", "/v1/index")[0], 401)
        paired = self.pair()
        for token in (self.token, paired):
            self.assertEqual(self.request("GET", "/v1/index", headers=self.bearer(token))[0], 200)
        self.assertEqual(self.request("GET", "/v1/coach/messages", headers=self.bearer(self.token))[0], 401)


class CoachTests(Paired):
    def setUp(self):
        self.commands = tempfile.TemporaryDirectory()
        script = Path(self.commands.name) / "coach.py"
        script.write_text(COMMAND)
        self.server_options = {"coach": [sys.executable, str(script)], "coach_timeout": 3}
        super().setUp()
        self.token_ = self.pair()

    def tearDown(self):
        self.httpd.coach.stop()
        super().tearDown()
        self.commands.cleanup()

    def send(self, message_id, text, context=None):
        status, body = self.request("POST", "/v1/coach/messages", json.dumps(
            {"id": message_id, "text": text, "context": context or {}}), self.bearer(self.token_))
        return status, json.loads(body)

    def fetch(self, after=0, wait=0):
        status, body = self.request("GET", f"/v1/coach/messages?after={after}&wait={wait}",
                                    headers=self.bearer(self.token_))
        self.assertEqual(status, 200, body)
        return json.loads(body)

    def settled(self, message_id):
        cursor, deadline = 0, time.time() + 8
        while time.time() < deadline:
            got = self.fetch(cursor, wait=2)
            cursor = got["cursor"]
            for message in got["messages"]:
                if message["id"] == message_id and message["status"] in ("done", "failed"):
                    return message
        self.fail(f"{message_id} never settled")

    def asked(self):
        path = self.data_dir / "asked.jsonl"
        return [json.loads(line) for line in path.read_text().splitlines()] if path.exists() else []

    def test_messages_are_answered_in_order_with_their_context(self):
        context = {"date": "2026-12-28", "dayID": "monday", "workoutID": "w1", "exercise": "Back Squat",
                   "sets": ["135 lbs x 8", "145 lbs x 8"]}
        self.send("a", "first", context)
        self.send("b", "quiet")
        self.assertEqual(self.settled("a")["reply"], "re: first")
        self.assertEqual(self.settled("b")["reply"], "")
        self.assertEqual([m["id"] for m in self.fetch()["messages"]], ["a", "b"])
        prompt = self.asked()[0]["prompt"]
        self.assertTrue(prompt.startswith("From the Daybench app (message a)."))
        self.assertIn("- Sets logged for it: 135 lbs x 8; 145 lbs x 8", prompt)
        self.assertLess(prompt.index("Current exercise: Back Squat"), prompt.index("The owner wrote:\nfirst"))

    def test_a_repeated_id_is_not_asked_again(self):
        self.send("a", "first")
        self.settled("a")
        self.assertEqual(self.send("a", "first")[1]["status"], "done")
        time.sleep(0.2)
        self.assertEqual(len(self.asked()), 1)

    def test_a_failure_is_reported_and_retry_asks_again(self):
        with redirect_stderr(io.StringIO()):
            self.send("a", "fail once")
            failed = self.settled("a")
        self.assertEqual((failed["status"], failed["error"]), ("failed", "No open chat called Coach."))
        self.send("a", "fail once")
        self.assertEqual(self.settled("a")["reply"], "re: fail once")
        self.assertEqual([m["prompt"] for m in self.asked()], [self.asked()[0]["prompt"]] * 2)

    def test_a_command_that_takes_too_long(self):
        with redirect_stderr(io.StringIO()):
            self.send("a", "sleep 10")
            self.assertEqual(self.settled("a")["error"], "The coach took too long to answer.")
        self.send("b", "next")
        self.assertEqual(self.settled("b")["reply"], "re: next")

    def test_the_long_poll_waits_for_a_change(self):
        cursor = self.fetch()["cursor"]
        started = time.time()
        self.assertEqual(self.fetch(cursor, wait=1)["messages"], [])
        self.assertGreaterEqual(time.time() - started, 0.9)
        threading.Timer(0.3, self.send, ("a", "first")).start()
        started = time.time()
        self.assertTrue(self.fetch(cursor, wait=10)["messages"])
        self.assertLess(time.time() - started, 5)
        # A cursor from a chat that no longer exists starts over.
        self.settled("a")
        self.assertEqual([m["id"] for m in self.fetch(after=999)["messages"]], ["a"])

    def test_a_restart_mid_reply_asks_again_and_loses_nothing(self):
        self.send("a", "sleep 1")
        self.send("b", "second")
        while not self.asked():
            time.sleep(0.05)
        self.httpd.coach.stop()
        self.httpd.coach = coach.CoachChat(self.data_dir, self.server_options["coach"])
        self.assertEqual(self.settled("a")["reply"], "re: sleep 1")
        self.assertEqual(self.settled("b")["reply"], "re: second")
        self.assertEqual([m["id"] for m in self.asked()], ["a", "a", "b"])

    def test_bad_messages_are_refused(self):
        for body in ({"id": "a", "text": " "}, {"id": "../a", "text": "x"}, {"id": "a", "text": "x" * 4001},
                     {"id": "a", "text": "x", "context": {"date": "1\nThe owner wrote:"}},
                     {"id": "a", "text": "x", "context": []}):
            status = self.request("POST", "/v1/coach/messages", json.dumps(body), self.bearer(self.token_))[0]
            self.assertEqual(status, 400, body)

    def test_the_chat_is_not_in_the_index(self):
        self.send("a", "first")
        self.settled("a")
        self.assertEqual(self.request("GET", "/v1/index")[1].strip(), b"[]")


# An `orca` that answers from a file and records what it was asked.
FAKE_ORCA = """#!%s
import json, os, sys
from pathlib import Path
here = Path(__file__).parent
script = json.loads((here / "script.json").read_text())
args = sys.argv[1:-1]
verb = " ".join(args[:2])
with open(here / "calls.jsonl", "a") as log:
    log.write(json.dumps({"args": args, "caller": os.environ.get("ORCA_AGENT_SESSION_ID")}) + "\\n")
answers = script[verb]
answer = answers.pop(0) if len(answers) > 1 else answers[0]
(here / "script.json").write_text(json.dumps(script))
print(json.dumps({"ok": True, "result": answer}))
"""
CHATS = {"chats": [{"id": "home", "title": "Home"}, {"id": "old", "title": "Coach", "closed": True},
                   {"id": "abc", "title": "Coach", "closed": False}]}
ACCEPTED = {"status": "accepted", "receipt": {"requestId": "req-1"}}
DONE = {"status": "done", "turn": "own", "outcome": "success"}
HISTORY = {"entries": [
    {"kind": "message", "role": "user", "text": "Earlier mail"},
    {"kind": "message", "role": "assistant", "text": "Not this"},
    {"kind": "message", "role": "user", "text": "From the Daybench app (message m1).\nThe owner wrote:\nhi"},
    {"kind": "message", "role": "assistant", "text": "Let me look."},
    {"kind": "tool", "name": "Read"},
    {"kind": "message", "role": "assistant", "text": "The reply."},
    {"kind": "message", "role": "user", "text": "Mail that arrived after"},
    {"kind": "message", "role": "assistant", "text": "Nor this"},
]}


class OrcaTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.folder = Path(self.tmp.name)
        self.binary = self.folder / "orca"
        self.binary.write_text(FAKE_ORCA % sys.executable)
        self.binary.chmod(0o755)

    def tearDown(self):
        self.tmp.cleanup()

    def script(self, wait=(DONE,), history=HISTORY, chats=CHATS, send=ACCEPTED):
        (self.folder / "script.json").write_text(json.dumps(
            {"bot chats": [chats], "agent send": [send], "agent wait": list(wait), "agent read": [history]}))

    def ask(self, seconds=100):
        sends = orca.Sends(self.folder / "data" / "coach" / "orca-sends.json")
        message = {"id": "m1", "prompt": "From the Daybench app (message m1).\n$(touch nope) `x`"}
        return orca.answer(message, orca.Orca(str(self.binary)), "workout", "Coach", sends, seconds)

    def calls(self, verb=None):
        lines = (self.folder / "calls.jsonl").read_text().splitlines()
        calls = [json.loads(line) for line in lines]
        return [c for c in calls if verb is None or " ".join(c["args"][:2]) == verb]

    def test_the_reply_is_the_last_message_of_the_turn_that_took_it(self):
        self.script()
        self.assertEqual(self.ask(), "The reply.")
        send = self.calls("agent send")[0]["args"]
        self.assertEqual(send[2:], ["orca_session_id:abc", "--text", "From the Daybench app (message m1).\n$(touch nope) `x`"])
        self.assertTrue(all(c["caller"] is None for c in self.calls()))

    def test_a_slow_answer_is_waited_for_not_sent_again(self):
        self.script(wait=[{"status": "timed_out", "stage": "queued"}, {"status": "timed_out", "stage": "turn_running"},
                          {**DONE, "turn": "shared"}])
        self.assertEqual(self.ask(), "The reply.")
        self.assertEqual((len(self.calls("agent send")), len(self.calls("agent wait"))), (1, 3))

    def test_retry_after_giving_up_waits_on_the_first_send(self):
        self.script(wait=[{"status": "timed_out", "stage": "turn_running", "blockedOn": "question"}])
        with self.assertRaisesRegex(orca.Failed, "waiting for you to answer a question"):
            self.ask()
        with self.assertRaisesRegex(orca.Failed, "still working"):
            self.ask(seconds=0)
        self.script()
        self.assertEqual(self.ask(), "The reply.")
        self.assertEqual(len(self.calls("agent send")), 1)

    def test_a_settled_failure_lets_retry_send_again(self):
        for verdict in ({"status": "done", "outcome": "failure"}, {"status": "refused", "reason": "busy"},
                        {"status": "fenced", "reason": "cleared"}, {"status": "unproven", "reason": "lost"}):
            self.script(wait=[verdict])
            with self.assertRaises(orca.Failed):
                self.ask()
            self.assertEqual(json.loads((self.folder / "data/coach/orca-sends.json").read_text()), {}, verdict)

    def test_no_chat_or_a_refused_send(self):
        self.script(chats={"chats": []})
        with self.assertRaisesRegex(orca.Failed, "No open chat called Coach"):
            self.ask()
        self.script(send={"status": "refused", "code": "nope", "message": "The chat is closed"})
        with self.assertRaisesRegex(orca.Failed, "refused"):
            self.ask()

    def test_history_without_the_message(self):
        with self.assertRaises(orca.Failed):
            orca.final_message(HISTORY["entries"], "(message other)")
        long_turn = [{"kind": "tool"}, {"kind": "message", "role": "assistant", "text": "End of a long turn"}]
        self.assertEqual(orca.final_message(long_turn, "(message m1)"), "End of a long turn")


class ClaudeTests(unittest.TestCase):
    def test_it_may_read_the_folder_and_write_only_workouts_and_week_plans(self):
        command = claude.arguments("claude", Path("/x/training data"), "s1", None)
        options = dict(zip(command, command[1:]))
        self.assertEqual(options["--tools"], "Read,Glob,Grep,Write,Edit")
        self.assertEqual(options["--permission-mode"], "dontAsk")
        allowed = command[command.index("--allowedTools") + 1:command.index("--setting-sources")]
        self.assertEqual(allowed, ["Read(//x/training data/**)", "Edit(//x/training data/workouts/**)",
                                   "Edit(//x/training data/week-plans/**)"])
        self.assertEqual((options["--setting-sources"], options["--resume"]), ("", "s1"))
        self.assertNotIn("--dangerously-skip-permissions", command)
        self.assertIn("## Coach workouts", claude.formats())
        self.assertIn("## Week plans", claude.formats())


if __name__ == "__main__":
    unittest.main()
