"""Tests for the progress receiver.

Run from the repo root: python3 scripts/progress/test_server.py
"""

import hashlib
import http.client
import importlib.util
import io
import json
import os
import shutil
import stat
import sys
import tempfile
import threading
import unittest
from contextlib import redirect_stderr
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import server  # noqa: E402

_spec = importlib.util.spec_from_file_location("offer_definitions", Path(__file__).resolve().parent / "offer-definitions.py")
offer_definitions = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(offer_definitions)

TOKEN = "test-token"


def session_doc(doc_id="s1", **overrides):
    doc = {
        "schemaVersion": 10,
        "id": doc_id,
        "date": "2026-11-06T21:20:00Z",
        "dayID": "priority-a",
        "dayName": "Priority A",
        "programID": "year-01",
        "endedEarly": False,
        "sets": [{"id": "a"}, {"id": "b"}],
    }
    doc.update(overrides)
    return doc


def encode(doc):
    return json.dumps(doc, sort_keys=True).encode()


class ServerTestCase(unittest.TestCase):
    token = None
    server_options: dict = {}

    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.data_dir = Path(self.tmp.name) / "data"
        self.health_dir = Path(self.tmp.name) / "health" / "apple-health"
        self.httpd = server.make_server(self.data_dir, self.health_dir, "127.0.0.1", 0, token=self.token, quiet=True,
                                        state_dir=Path(self.tmp.name) / "state", **self.server_options)
        self.port = self.httpd.server_address[1]
        self.thread = threading.Thread(target=self.httpd.serve_forever, daemon=True)
        self.thread.start()

    def tearDown(self):
        self.httpd.shutdown()
        self.httpd.server_close()
        self.thread.join(timeout=5)
        self.tmp.cleanup()

    def request(self, method, path, body=None, headers=None):
        conn = http.client.HTTPConnection("127.0.0.1", self.port, timeout=10)
        try:
            conn.request(method, path, body=body, headers=headers or {})
            response = conn.getresponse()
            return response.status, response.read()
        finally:
            conn.close()

    def post(self, kind, doc_id, body, sha=None, headers=None):
        merged = {
            "Content-Type": "application/json",
            "X-Content-SHA256": sha if sha is not None else hashlib.sha256(body).hexdigest(),
        }
        merged.update(headers or {})
        return self.request("POST", f"/v1/documents/{kind}/{doc_id}", body=body, headers=merged)

    def offer(self, folder, name, data):
        """Puts a definition file where the server offers from."""
        directory = self.data_dir / "definitions" / folder
        directory.mkdir(parents=True, exist_ok=True)
        (directory / name).write_bytes(data)

    def stored_files(self):
        return sorted(str(p.relative_to(self.data_dir)) for p in self.data_dir.rglob("*") if p.is_file())


class StoreTests(ServerTestCase):
    def test_new_document_is_stored_and_acknowledged_with_its_hash(self):
        body = encode(session_doc())
        status, data = self.post("sessions", "s1", body)
        self.assertEqual(status, 201)
        self.assertEqual(json.loads(data), {"id": "s1", "sha256": hashlib.sha256(body).hexdigest(), "stored": True})
        self.assertEqual((self.data_dir / "sessions" / "s1.json").read_bytes(), body)

    def test_identical_resend_reports_not_stored(self):
        body = encode(session_doc())
        self.post("sessions", "s1", body)
        status, data = self.post("sessions", "s1", body)
        self.assertEqual(status, 200)
        self.assertFalse(json.loads(data)["stored"])

    def test_changed_document_replaces_the_file_and_leaves_no_temp_files(self):
        self.post("sessions", "s1", encode(session_doc()))
        changed = encode(session_doc(endedEarly=True))
        status, data = self.post("sessions", "s1", changed)
        self.assertEqual(status, 200)
        self.assertTrue(json.loads(data)["stored"])
        self.assertEqual((self.data_dir / "sessions" / "s1.json").read_bytes(), changed)
        self.assertEqual(self.stored_files(), ["SUMMARY.md", "index.json", "sessions/s1.json"])

    def test_ids_with_a_pipe_are_accepted(self):
        status, _ = self.post("sessions", "a%7Cb", encode(session_doc("a|b")))
        self.assertEqual(status, 201)
        self.assertTrue((self.data_dir / "sessions" / "a|b.json").exists())


class ValidationTests(ServerTestCase):
    def test_unknown_kind_is_rejected(self):
        status, _ = self.post("workouts", "s1", encode(session_doc()))
        self.assertEqual(status, 400)

    def test_bad_and_traversing_ids_are_rejected_and_nothing_is_written(self):
        for bad in ["..", ".hidden", "%2e%2e", "a%2Fb", "a%20b", "x" * 129]:
            with self.subTest(id=bad):
                status, _ = self.post("sessions", bad, encode(session_doc()))
                self.assertIn(status, (400, 404))
        self.assertEqual(self.stored_files(), ["SUMMARY.md", "index.json"])
        self.assertEqual(list(Path(self.tmp.name).glob("*.json")), [], "nothing escaped the data dir")

    def test_hash_mismatch_is_rejected(self):
        status, _ = self.post("sessions", "s1", encode(session_doc()), sha="0" * 64)
        self.assertEqual(status, 400)
        self.assertFalse((self.data_dir / "sessions" / "s1.json").exists())

    def test_missing_hash_header_is_rejected(self):
        status, _ = self.post("sessions", "s1", encode(session_doc()), sha="")
        self.assertEqual(status, 400)

    def test_body_id_must_match_url_id(self):
        status, _ = self.post("sessions", "s1", encode(session_doc("other")))
        self.assertEqual(status, 400)

    def test_non_json_body_is_rejected(self):
        status, _ = self.post("sessions", "s1", b"not json")
        self.assertEqual(status, 400)

    def test_oversized_body_is_rejected_before_storing(self):
        body = encode(session_doc(padding="x" * (server.MAX_BODY_BYTES + 1)))
        status, _ = self.post("sessions", "s1", body)
        self.assertEqual(status, 413)
        self.assertFalse((self.data_dir / "sessions" / "s1.json").exists())


class TokenTests(ServerTestCase):
    token = TOKEN

    def test_missing_or_wrong_token_is_refused_and_the_right_one_accepted(self):
        body = encode(session_doc())
        self.assertEqual(self.post("sessions", "s1", body)[0], 401)
        self.assertEqual(self.post("sessions", "s1", body, headers={"Authorization": "Bearer nope"})[0], 401)
        self.assertEqual(self.request("GET", "/v1/index")[0], 401)
        self.assertFalse((self.data_dir / "sessions" / "s1.json").exists())
        status, _ = self.post("sessions", "s1", body, headers={"Authorization": f"Bearer {TOKEN}"})
        self.assertEqual(status, 201)

    def test_healthz_needs_no_token(self):
        self.assertEqual(self.request("GET", "/healthz")[0], 200)


class RemovalTests(ServerTestCase):
    def setUp(self):
        super().setUp()
        self.paired = {"Authorization": "Bearer " + self.httpd.pairing.redeem(self.httpd.pairing.make_code(), "Test phone")}

    def remove(self, path, headers=None):
        return self.request("DELETE", f"/v1/documents/{path}", headers=headers)

    def test_a_removed_document_is_kept_aside_and_leaves_the_index_and_summary(self):
        body = encode({"id": "w1", "date": "2026-11-06T08:00:00Z", "weight": {"value": 181.5, "unit": "lbs"}})
        self.post("bodyweight", "w1", body)
        self.post("sessions", "s1", encode(session_doc()))
        status, data = self.remove("bodyweight/w1", self.paired)
        self.assertEqual((status, json.loads(data)), (200, {"id": "w1", "removed": True}))
        _, index = self.request("GET", "/v1/index")
        self.assertEqual([entry["id"] for entry in json.loads(index)], ["s1"])
        self.assertNotIn("181.5", (self.data_dir / "SUMMARY.md").read_text())
        self.assertNotIn("w1", (self.data_dir / "index.json").read_text())
        kept = list((self.data_dir / "removed" / "bodyweight").iterdir())
        self.assertEqual([path.read_bytes() for path in kept], [body])
        self.assertEqual(self.request("GET", "/v1/documents/bodyweight/w1")[0], 404)
        self.assertEqual(server.Store(self.data_dir).index(), json.loads(index), "it stays away after a restart")

    def test_removing_twice_or_something_unknown_changes_nothing(self):
        self.post("sessions", "s1", encode(session_doc()))
        self.remove("sessions/s1", self.paired)
        for path in ("sessions/s1", "cardio/never"):
            status, data = self.remove(path, self.paired)
            self.assertEqual((status, json.loads(data)["removed"]), (200, False))

    def test_the_same_document_removed_twice_keeps_both_copies(self):
        for _ in range(2):
            self.post("sessions", "s1", encode(session_doc()))
            self.remove("sessions/s1", self.paired)
        self.assertEqual(len(list((self.data_dir / "removed" / "sessions").iterdir())), 2)

    def test_only_a_paired_phone_may_remove(self):
        self.post("sessions", "s1", encode(session_doc()))
        for headers in (None, {"Authorization": "Bearer wrong"}):
            self.assertEqual(self.remove("sessions/s1", headers)[0], 401)
        self.assertTrue((self.data_dir / "sessions" / "s1.json").exists())

    def test_nothing_but_a_document_can_be_removed(self):
        for path in ("programs/x", "sessions/..", "sessions/.x"):
            self.assertEqual(self.remove(path, self.paired)[0], 400, path)
        self.assertEqual(self.request("DELETE", "/v1/athlete", headers=self.paired)[0], 404)


class EmptiedFolderTests(ServerTestCase):
    def test_files_gone_from_the_disk_leave_the_index_and_can_be_sent_again(self):
        body = encode(session_doc())
        self.post("sessions", "s1", body)
        shutil.rmtree(self.data_dir)
        self.assertEqual(json.loads(self.request("GET", "/v1/index")[1]), [])
        self.assertEqual(self.post("sessions", "s1", body)[0], 201)
        self.assertEqual((self.data_dir / "sessions" / "s1.json").read_bytes(), body)


class IndexAndSummaryTests(ServerTestCase):
    def test_index_lists_documents_newest_first_with_their_metadata(self):
        self.post("sessions", "old", encode(session_doc("old", date="2026-11-02T18:00:00Z", dayID="bonus-c", dayName="Bonus C")))
        self.post("sessions", "new", encode(session_doc("new")))
        status, data = self.request("GET", "/v1/index")
        index = json.loads(data)
        self.assertEqual(status, 200)
        self.assertEqual([e["id"] for e in index], ["new", "old"])
        self.assertEqual(index[0]["kind"], "sessions")
        self.assertEqual(index[0]["dayID"], "priority-a")
        self.assertEqual(index[0]["programID"], "year-01")
        self.assertEqual(index[0]["sha256"], hashlib.sha256((self.data_dir / "sessions" / "new.json").read_bytes()).hexdigest())
        self.assertEqual(json.loads((self.data_dir / "index.json").read_text()), index)

    def test_get_document_returns_stored_bytes(self):
        body = encode(session_doc())
        self.post("sessions", "s1", body)
        self.assertEqual(self.request("GET", "/v1/documents/sessions/s1"), (200, body))
        self.assertEqual(self.request("GET", "/v1/documents/sessions/missing")[0], 404)

    def test_summary_lists_sessions_newest_first_with_sets_and_early_flag(self):
        self.post("sessions", "a", encode(session_doc("a", date="2026-11-02T18:00:00Z", dayName="Bonus C", sets=[{}], endedEarly=True)))
        self.post("sessions", "b", encode(session_doc("b", dayName="Priority A")))
        rows = [line for line in (self.data_dir / "SUMMARY.md").read_text().splitlines() if line.startswith("| 2026")]
        self.assertEqual(len(rows), 2)
        self.assertIn("Priority A", rows[0])
        self.assertIn("| 2 | no |", rows[0])
        self.assertIn("Bonus C", rows[1])
        self.assertIn("| 1 | yes |", rows[1])

    def test_index_is_rebuilt_from_files_on_restart(self):
        self.post("sessions", "s1", encode(session_doc()))
        self.assertEqual([e["id"] for e in server.Store(self.data_dir).index()], ["s1"])

    def test_healthz(self):
        self.assertEqual(self.request("GET", "/healthz")[0], 200)

    def test_week_plans_are_served_whole_and_bad_files_skipped(self):
        status, data = self.request("GET", "/v1/week-plans")
        self.assertEqual((status, json.loads(data)), (200, []))
        directory = self.data_dir / "week-plans"
        directory.mkdir(parents=True)
        plan = {"kind": "week-plan", "schemaVersion": 1, "programID": "p", "weekStart": "2026-11-16",
                "days": {}, "daysOff": {"2026-11-20": "Flying"}}
        (directory / "p-2026-11-16.json").write_text(json.dumps(plan))
        (directory / "junk.json").write_text("{not json")
        (directory / "other.json").write_text(json.dumps({"kind": "program"}))
        status, data = self.request("GET", "/v1/week-plans")
        self.assertEqual(status, 200)
        self.assertEqual(json.loads(data), [plan])

    def test_summary_and_index_show_a_substitute_session_and_the_program_version(self):
        self.post("sessions", "home", encode(session_doc(
            "home", dayID="home-bonus-c", dayName="Home · Bonus C",
            standsInForDayID="wednesday", programVersion="1.1",
        )))
        entry = json.loads(self.request("GET", "/v1/index")[1])[0]
        self.assertEqual((entry["standsInForDayID"], entry["programVersion"]), ("wednesday", "1.1"))
        row = next(line for line in (self.data_dir / "SUMMARY.md").read_text().splitlines() if line.startswith("| 2026"))
        self.assertIn("Home · Bonus C (stands in for wednesday)", row)
        self.assertIn("year-01 v1.1", row)


def program_def(definition_id="prog-a", version=None, **extra):
    doc = {"schema_version": 1, "kind": "program", "id": definition_id}
    if version is not None:
        doc["version"] = version
    doc.update(extra)
    return encode(doc)


def pack_def(definition_id="pack-a", version=None):
    doc = {"schema_version": 2, "kind": "exercise-pack", "id": definition_id, "exercises": []}
    if version is not None:
        doc["version"] = version
    return encode(doc)


class DefinitionRouteTests(ServerTestCase):
    def get_index(self):
        status, data = self.request("GET", "/v1/definitions")
        self.assertEqual(status, 200)
        return json.loads(data)

    def test_index_lists_kind_id_version_and_the_sha_of_the_served_bytes(self):
        v3 = program_def("prog-a", "1.10")
        self.offer("programs", "a.json", v3)
        self.offer("packs", "core.json", pack_def("pack-a", "2"))
        self.assertEqual(self.get_index(), [
            {"kind": "packs", "id": "pack-a", "version": "2", "sha256": hashlib.sha256(pack_def("pack-a", "2")).hexdigest()},
            {"kind": "programs", "id": "prog-a", "version": "1.10", "sha256": hashlib.sha256(v3).hexdigest()},
        ])

    def test_a_file_without_a_version_is_offered_as_version_one(self):
        self.offer("programs", "a.json", program_def("prog-a"))
        self.assertEqual(self.get_index()[0]["version"], "1")

    def test_fetch_returns_the_exact_bytes_by_id_not_by_file_name(self):
        body = program_def("prog-a", "1.1", name="Program A")
        self.offer("programs", "renamed-on-disk.json", body)
        self.assertEqual(self.request("GET", "/v1/definitions/programs/prog-a"), (200, body))
        self.assertEqual(self.request("GET", "/v1/definitions/programs/missing")[0], 404)
        self.assertEqual(self.request("GET", "/v1/definitions/packs/prog-a")[0], 404)

    def test_index_is_empty_when_nothing_is_offered_and_picks_up_files_added_later(self):
        self.assertEqual(self.get_index(), [])
        self.offer("programs", "a.json", program_def())
        self.assertEqual([e["id"] for e in self.get_index()], ["prog-a"])

    def test_unfit_files_are_never_offered(self):
        self.offer("programs", "not-json.json", b"nope")
        self.offer("programs", "wrong-kind.json", pack_def("pack-in-programs", "1"))
        self.offer("programs", "bad-version.json", program_def("bad-version", "1.x"))
        self.offer("programs", "numeric-version.json", encode({"kind": "program", "id": "num", "version": 2}))
        self.offer("programs", "unsafe-id.json", program_def("../escape", "1"))
        self.offer("programs", "good.json", program_def("good", "1"))
        self.assertEqual([e["id"] for e in self.get_index()], ["good"])

    def test_two_files_claiming_one_id_offer_neither(self):
        self.offer("programs", "one.json", program_def("dup", "1"))
        self.offer("programs", "two.json", program_def("dup", "2"))
        self.offer("programs", "other.json", program_def("other", "1"))
        self.assertEqual([e["id"] for e in self.get_index()], ["other"])
        self.assertEqual(self.request("GET", "/v1/definitions/programs/dup")[0], 404)

    def test_bad_kind_or_id_is_rejected_and_there_is_no_write_route(self):
        self.assertEqual(self.request("GET", "/v1/definitions/workouts/x")[0], 400)
        self.assertEqual(self.request("GET", "/v1/definitions/programs/a%2Fb")[0], 400)
        body = program_def()
        status, _ = self.request("POST", "/v1/definitions/programs/prog-a", body=body, headers={
            "Content-Type": "application/json", "X-Content-SHA256": hashlib.sha256(body).hexdigest(),
        })
        self.assertEqual(status, 404)
        self.assertFalse((self.data_dir / "definitions").exists() and any((self.data_dir / "definitions").rglob("*.json")))


class WorkoutRouteTests(ServerTestCase):
    token = TOKEN

    def get(self, token=TOKEN):
        headers = {"Authorization": f"Bearer {token}"} if token else {}
        return self.request("GET", "/v1/workouts", headers=headers)

    def test_a_missing_folder_is_not_found(self):
        self.assertEqual(self.get()[0], 404)

    def test_the_route_needs_the_token(self):
        (self.data_dir / "workouts").mkdir()
        self.assertEqual(self.get(token=None)[0], 401)
        self.assertEqual(self.get(token="wrong")[0], 401)
        self.assertEqual(self.get()[0], 200)

    def test_workouts_are_served_and_unreadable_files_are_named_as_skipped(self):
        directory = self.data_dir / "workouts"
        directory.mkdir()
        self.assertEqual(json.loads(self.get()[1]), {"workouts": [], "skipped": []})
        workout = {"schemaVersion": 1, "kind": "workout", "id": "2026-12-29-push", "date": "2026-12-29"}
        (directory / "2026-12-29-push.json").write_bytes(encode(workout))
        (directory / "broken.json").write_text("{not json")
        (directory / "renamed.json").write_bytes(encode(workout))
        (directory / "other-kind.json").write_bytes(encode({"kind": "week-plan", "id": "other-kind"}))
        status, data = self.get()
        self.assertEqual(status, 200)
        self.assertEqual(json.loads(data), {"workouts": [workout], "skipped": ["broken", "other-kind", "renamed"]})


class DefinitionTokenTests(ServerTestCase):
    token = TOKEN

    def test_both_definition_routes_need_the_token(self):
        self.offer("programs", "a.json", program_def())
        self.assertEqual(self.request("GET", "/v1/definitions")[0], 401)
        self.assertEqual(self.request("GET", "/v1/definitions/programs/prog-a")[0], 401)
        auth = {"Authorization": f"Bearer {TOKEN}"}
        self.assertEqual(self.request("GET", "/v1/definitions", headers=auth)[0], 200)
        self.assertEqual(self.request("GET", "/v1/definitions/programs/prog-a", headers=auth)[0], 200)



class OfferDefinitionsTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.content = Path(self.tmp.name) / "content"
        self.data = Path(self.tmp.name) / "data"
        (self.content / "programs").mkdir(parents=True)
        (self.content / "packs").mkdir(parents=True)

    def tearDown(self):
        self.tmp.cleanup()

    def write(self, folder, name, data):
        (self.content / folder / name).write_bytes(data)

    def offered(self, folder, name):
        return (self.data / "definitions" / folder / name).read_bytes()

    def test_copies_programs_and_packs_byte_for_byte_into_the_served_folders(self):
        self.write("programs", "a.json", program_def("prog-a", "1.1"))
        self.write("packs", "core.json", pack_def("pack-a", "1.1"))
        lines = offer_definitions.offer(self.content, self.data)
        self.assertEqual(sorted(lines), ["packs/pack-a 1.1", "programs/prog-a 1.1"])
        self.assertEqual(self.offered("programs", "a.json"), program_def("prog-a", "1.1"))
        self.assertEqual(self.offered("packs", "core.json"), pack_def("pack-a", "1.1"))

    def test_one_bad_file_copies_nothing(self):
        self.write("programs", "a.json", program_def("prog-a", "1.1"))
        self.write("packs", "bad.json", pack_def("pack-b", "one"))
        with self.assertRaises(ValueError):
            offer_definitions.offer(self.content, self.data)
        self.assertFalse((self.data / "definitions").exists())

    def test_a_stale_checkout_cannot_pull_an_offered_edition_back(self):
        self.write("programs", "a.json", program_def("prog-a", "1.2"))
        offer_definitions.offer(self.content, self.data)
        self.write("programs", "a.json", program_def("prog-a", "1.1"))
        with self.assertRaises(ValueError):
            offer_definitions.offer(self.content, self.data)
        self.assertEqual(self.offered("programs", "a.json"), program_def("prog-a", "1.2"))
        offer_definitions.offer(self.content, self.data, allow_downgrade=True)
        self.assertEqual(self.offered("programs", "a.json"), program_def("prog-a", "1.1"))

    def test_versions_compare_per_component_not_as_text(self):
        self.write("programs", "a.json", program_def("prog-a", "1.9"))
        offer_definitions.offer(self.content, self.data)
        self.write("programs", "a.json", program_def("prog-a", "1.10"))
        offer_definitions.offer(self.content, self.data)
        self.assertEqual(self.offered("programs", "a.json"), program_def("prog-a", "1.10"))

    def test_the_repos_own_content_is_offerable_and_the_server_serves_it(self):
        repo_content = Path(__file__).resolve().parent.parent.parent / "content"
        lines = offer_definitions.offer(repo_content, self.data)
        self.assertTrue(any(line.startswith("programs/bodybuilding-starter ") for line in lines))
        offered = {(e["kind"], e["id"]) for e in server.Definitions(self.data / "definitions").index(level=2)}
        self.assertEqual(len(offered), len(lines), "every offered file is one the server will index")


def health_doc(month="2026-11", **overrides):
    """A made-up month in the phone's format."""
    day = {
        "date": f"{month}-03",
        "timeZone": "America/Los_Angeles",
        "partial": False,
        "sleep": {"asleepMinutes": None, "bedtime": None, "wakeTime": None},
        "restingHeartRate": 58.0,
        "heartRateVariability": None,
        "steps": 7654321,
        "exerciseMinutes": 36,
        "activeEnergy": 512.4,
        "vo2Max": None,
        "bodyWeight": None,
    }
    doc = {"schemaVersion": 1, "kind": "health-daily", "id": month, "units": {"steps": "count"}, "days": [day]}
    doc.update(overrides)
    return doc


def athlete_doc(**overrides):
    doc = {"schema_version": 1, "kind": "athlete", "updatedAt": "2026-03-01T10:00:00Z", "usualGym": "home",
           "programs": [{"program": "made-up", "startDate": "2026-03-02"}]}
    doc.update(overrides)
    return doc


def gym_doc(gym_id="home", updated="2026-03-01T10:00:00Z", **overrides):
    doc = {"schema_version": 1, "kind": "gym", "id": gym_id, "name": "Home", "updatedAt": updated,
           "equipment": ["dumbbell"]}
    doc.update(overrides)
    return doc


class GymRouteTests(ServerTestCase):
    def pair(self):
        code = self.httpd.pairing.make_code()
        status, body = self.request("POST", "/v1/pair", body=encode({"code": code, "device": "test"}))
        self.assertEqual(status, 200)
        return {"Authorization": "Bearer " + json.loads(body)["token"]}

    def put(self, doc, headers, gym_id=None):
        return self.request("PUT", f"/v1/gyms/{gym_id or doc['id']}", body=encode(doc), headers=headers)

    def held(self, headers):
        status, body = self.request("GET", "/v1/gyms", headers=headers)
        self.assertEqual(status, 200)
        return json.loads(body)

    def test_gyms_always_need_a_paired_phone(self):
        self.assertEqual(self.request("GET", "/v1/gyms")[0], 401)
        self.assertEqual(self.put(gym_doc(), {})[0], 401)
        self.assertEqual(self.held(self.pair()), {"gyms": [], "skipped": []})

    def test_a_gym_is_stored_and_served_back(self):
        phone = self.pair()
        status, body = self.put(gym_doc(), phone)
        self.assertEqual((status, json.loads(body)), (200, gym_doc()))
        self.assertEqual(self.held(phone)["gyms"], [gym_doc()])
        self.assertNotIn("home", json.dumps(json.loads((self.data_dir / "index.json").read_text())))

    def test_the_latest_edit_wins_and_the_other_version_is_kept(self):
        phone = self.pair()
        self.put(gym_doc(), phone)
        newer = gym_doc(updated="2026-03-02T10:00:00.500Z", name="Garage")
        self.assertEqual(json.loads(self.put(newer, phone)[1]), newer)
        older = gym_doc(updated="2026-02-01T10:00:00Z", name="Shed")
        self.assertEqual(json.loads(self.put(older, phone)[1]), newer)
        self.assertEqual(self.held(phone)["gyms"], [newer])
        kept = [json.loads(path.read_text())["name"] for path in (self.data_dir / "gyms" / "history").glob("*.json")]
        self.assertEqual(sorted(kept), ["Home", "Shed"])

    def test_sending_the_same_gym_again_keeps_no_copy(self):
        phone = self.pair()
        self.put(gym_doc(), phone)
        self.put(gym_doc(), phone)
        self.assertFalse((self.data_dir / "gyms" / "history").exists())

    def test_a_gym_written_without_an_edit_time_gives_way(self):
        phone = self.pair()
        self.put(gym_doc(updated=None), phone)
        self.assertEqual(json.loads(self.put(gym_doc(name="Garage"), phone)[1])["name"], "Garage")

    def test_what_is_not_a_gym_is_refused(self):
        phone = self.pair()
        for doc, gym_id in [
            (gym_doc(kind="workout"), "home"),
            (gym_doc(), "other"),
            (gym_doc(machines={}), "home"),
            (gym_doc(name=None), "home"),
        ]:
            self.assertEqual(self.put(doc, phone, gym_id)[0], 400)
        self.assertEqual(self.put(gym_doc(".hidden"), phone)[0], 400)
        self.assertEqual(self.held(phone)["gyms"], [])

    def test_a_file_that_is_not_a_gym_is_named_as_skipped(self):
        folder = self.data_dir / "gyms"
        folder.mkdir(parents=True)
        (folder / "broken.json").write_text("{")
        self.assertEqual(self.held(self.pair()), {"gyms": [], "skipped": ["broken"]})


class ContentLevelTests(ServerTestCase):
    def test_a_definition_is_only_offered_to_an_app_new_enough_for_it(self):
        self.offer("packs", "old.json", encode({"kind": "exercise-pack", "id": "old"}))
        self.offer("packs", "new.json", encode({"kind": "exercise-pack", "id": "new", "since": 2}))

        def offered(headers):
            return [entry["id"] for entry in json.loads(self.request("GET", "/v1/definitions", headers=headers)[1])]

        self.assertEqual(offered({}), ["old"])
        self.assertEqual(offered({"X-Workout-Content": "2"}), ["new", "old"])


class AthleteRouteTests(ServerTestCase):
    pair = GymRouteTests.pair

    def put(self, doc, headers):
        return self.request("PUT", "/v1/athlete", body=encode(doc), headers=headers)

    def test_the_athlete_file_always_needs_a_paired_phone(self):
        self.assertEqual(self.request("GET", "/v1/athlete")[0], 401)
        self.assertEqual(self.put(athlete_doc(), {})[0], 401)
        self.assertEqual(self.request("GET", "/v1/athlete", headers=self.pair())[0], 404)

    def test_the_latest_edit_wins_and_the_other_version_is_kept(self):
        phone = self.pair()
        self.assertEqual(json.loads(self.put(athlete_doc(), phone)[1]), athlete_doc())
        newer = athlete_doc(updatedAt="2026-03-02T10:00:00.500Z", usualGym="garage")
        self.assertEqual(json.loads(self.put(newer, phone)[1]), newer)
        older = athlete_doc(updatedAt="2026-02-01T10:00:00Z", usualGym="shed")
        self.assertEqual(json.loads(self.put(older, phone)[1]), newer)
        self.assertEqual(json.loads(self.request("GET", "/v1/athlete", headers=phone)[1]), newer)
        kept = [json.loads(path.read_text())["usualGym"] for path in (self.data_dir / "athlete-history").glob("*.json")]
        self.assertEqual(sorted(kept), ["home", "shed"])

    def test_what_is_not_an_athlete_file_is_refused(self):
        phone = self.pair()
        for doc in [athlete_doc(kind="gym"), athlete_doc(programs={}), athlete_doc(programs=[{"program": "a"}])]:
            self.assertEqual(self.put(doc, phone)[0], 400)
        self.assertFalse((self.data_dir / "athlete.json").exists())


class HealthTestCase(ServerTestCase):
    def post_health(self, month, body, sha=None, headers=None):
        merged = {
            "Content-Type": "application/json",
            "X-Content-SHA256": sha if sha is not None else hashlib.sha256(body).hexdigest(),
        }
        merged.update(headers or {})
        return self.request("POST", f"/v1/health/daily/{month}", body=body, headers=merged)

    def health_files(self):
        return sorted(str(p.relative_to(self.health_dir)) for p in self.health_dir.rglob("*") if p.is_file())


class HealthStoreTests(HealthTestCase):
    def test_month_is_stored_exactly_and_acknowledged_with_its_hash(self):
        body = encode(health_doc())
        status, data = self.post_health("2026-11", body)
        self.assertEqual(status, 201)
        self.assertEqual(json.loads(data), {"id": "2026-11", "sha256": hashlib.sha256(body).hexdigest(), "stored": True})
        self.assertEqual((self.health_dir / "daily" / "2026-11.json").read_bytes(), body)

    def test_identical_resend_is_not_stored_and_a_change_replaces_the_month(self):
        self.post_health("2026-11", encode(health_doc()))
        status, data = self.post_health("2026-11", encode(health_doc()))
        self.assertEqual((status, json.loads(data)["stored"]), (200, False))
        changed = encode(health_doc(days=[]))
        status, data = self.post_health("2026-11", changed)
        self.assertEqual((status, json.loads(data)["stored"]), (200, True))
        self.assertEqual((self.health_dir / "daily" / "2026-11.json").read_bytes(), changed)
        self.assertEqual(self.health_files(), ["daily/2026-11.json"])

    def test_created_folders_and_files_are_private_whatever_the_umask(self):
        previous = os.umask(0)
        try:
            self.post_health("2026-11", encode(health_doc()))
        finally:
            os.umask(previous)
        for path, mode in [
            (self.health_dir.parent, 0o700), (self.health_dir, 0o700), (self.health_dir / "daily", 0o700),
            (self.health_dir / "daily" / "2026-11.json", 0o600),
        ]:
            self.assertEqual(stat.S_IMODE(path.stat().st_mode), mode, path)

    def test_existing_folders_and_other_contents_are_left_alone(self):
        self.health_dir.mkdir(parents=True)
        self.health_dir.parent.chmod(0o755)
        self.health_dir.chmod(0o750)
        other = self.health_dir / "other.txt"
        other.write_text("keep")
        other.chmod(0o644)
        self.post_health("2026-11", encode(health_doc()))
        self.assertEqual(stat.S_IMODE(self.health_dir.parent.stat().st_mode), 0o755)
        self.assertEqual(stat.S_IMODE(self.health_dir.stat().st_mode), 0o750)
        self.assertEqual((other.read_text(), stat.S_IMODE(other.stat().st_mode)), ("keep", 0o644))

    def test_starting_the_server_creates_no_health_folder(self):
        self.assertFalse(self.health_dir.parent.exists())


class HealthValidationTests(HealthTestCase):
    def test_bad_months_are_rejected(self):
        for bad in ["2026-13", "2026-00", "2026-1", "26-11", "2026-11-03", "..", "%2e%2e", "..%2F2026-11", "2026-11%0A"]:
            with self.subTest(month=bad):
                status, _ = self.post_health(bad, encode(health_doc(bad)))
                self.assertIn(status, (400, 404))
        self.assertFalse(self.health_dir.exists())

    def test_anything_but_a_matching_health_document_is_rejected(self):
        wrong_day = health_doc()["days"][0] | {"date": "2026-10-31"}
        for name, doc in {
            "another month": health_doc("2026-10"),
            "another kind": health_doc(kind="workout"),
            "no kind": {"id": "2026-11", "days": []},
            "another version": health_doc(schemaVersion=2),
            "no days": health_doc(days=None),
            "a day of another month": health_doc(days=[wrong_day]),
            "a session": session_doc("2026-11"),
        }.items():
            with self.subTest(name):
                self.assertEqual(self.post_health("2026-11", encode(doc))[0], 400)
        self.assertFalse(self.health_dir.exists())

    def test_hash_type_and_size_are_checked_as_for_documents(self):
        body = encode(health_doc())
        self.assertEqual(self.post_health("2026-11", body, sha="0" * 64)[0], 400)
        self.assertEqual(self.post_health("2026-11", b"[]")[0], 400)
        self.assertEqual(self.post_health("2026-11", b"nope")[0], 400)
        self.assertEqual(self.post_health("2026-11", body, headers={"Content-Type": "text/plain"})[0], 415)
        big = encode(health_doc(padding="x" * (server.MAX_BODY_BYTES + 1)))
        self.assertEqual(self.post_health("2026-11", big)[0], 413)
        self.assertFalse(self.health_dir.exists())

    def test_health_documents_are_not_accepted_as_ordinary_documents(self):
        self.assertEqual(self.post("health", "2026-11", encode(health_doc()))[0], 400)


class HealthPrivacyTests(HealthTestCase):
    def test_no_request_returns_health_data_and_no_index_mentions_it(self):
        self.post("sessions", "s1", encode(session_doc()))
        self.post_health("2026-11", encode(health_doc()))
        for path in [
            "/v1/health/daily/2026-11", "/v1/health/daily", "/v1/health", "/v1/documents/health/2026-11",
            "/v1/documents/daily/2026-11", "/v1/documents/sessions/2026-11", "/v1/index", "/v1/week-plans",
            "/v1/workouts", "/v1/definitions", "/healthz",
        ]:
            with self.subTest(path=path):
                status, data = self.request("GET", path)
                self.assertNotIn(b"7654321", data)
                self.assertNotIn(b"2026-11.json", data)
                self.assertNotIn(b"health-daily", data)
                if "health/" in path or path.endswith("/health"):
                    self.assertIn(status, (400, 404))
        for path in self.data_dir.rglob("*"):
            if path.is_file():
                self.assertNotIn(b"health", path.read_bytes(), path)
        self.assertEqual(self.stored_files(), ["SUMMARY.md", "index.json", "sessions/s1.json"])

    def test_log_lines_name_neither_the_month_nor_any_value(self):
        self.httpd.quiet = False
        log = io.StringIO()
        with redirect_stderr(log):
            self.post_health("2026-11", encode(health_doc()))
            self.post_health("2026-11", encode(health_doc(kind="other")))
            self.request("GET", "/v1/health/daily/2026-11")
            self.request("GET", "/v1/%68ealth/daily/2026-11")
            self.request("GET", "/v1/index")
        lines = log.getvalue().splitlines()
        self.assertEqual(len(lines), 5)
        self.assertNotIn("2026-11", log.getvalue())
        self.assertNotIn("7654321", log.getvalue())
        self.assertIn('"POST /v1/health" 201', lines[0])
        self.assertIn("/v1/index", lines[4], "other requests are logged as before")


class HealthTokenTests(HealthTestCase):
    token = TOKEN

    def test_the_token_is_required(self):
        body = encode(health_doc())
        self.assertEqual(self.post_health("2026-11", body)[0], 401)
        self.assertEqual(self.post_health("2026-11", body, headers={"Authorization": "Bearer wrong"})[0], 401)
        self.assertFalse(self.health_dir.exists())
        self.assertEqual(self.post_health("2026-11", body, headers={"Authorization": f"Bearer {TOKEN}"})[0], 201)


class HealthFolderTests(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.root = Path(tmp.name)
        self.data = self.root / "data"

    def problem(self, health):
        return server.health_dir_problem(health, self.data)

    def test_separate_folders_are_fine_whether_or_not_they_exist(self):
        self.assertIsNone(self.problem(self.root / "health"))
        self.data.mkdir()
        (self.root / "health" / "daily").mkdir(parents=True)
        self.assertIsNone(self.problem(self.root / "health"))

    def test_the_data_folder_and_anything_in_it_is_refused(self):
        self.assertIn("data folder", self.problem(self.data))
        self.assertIn("data folder", self.problem(self.data / "a" / "b"))
        self.data.mkdir()
        (self.root / "link").symlink_to(self.data)
        self.assertIn("data folder", self.problem(self.root / "link" / "health"))

    def test_a_git_repository_or_worktree_is_refused(self):
        (self.root / "repo" / ".git").mkdir(parents=True)
        (self.root / "worktree").mkdir()
        (self.root / "worktree" / ".git").write_text("gitdir: elsewhere")
        self.assertIn("git repository", self.problem(self.root / "repo" / "health"))
        self.assertIn("git repository", self.problem(self.root / "worktree" / "a" / "b"))
        health = self.root / "health"
        health.mkdir()
        (health / "daily").symlink_to(self.root / "repo")
        self.assertIn("git repository", self.problem(health))

    def test_a_refused_folder_stops_health_but_not_workouts(self):
        health = self.data / "health"
        log = io.StringIO()
        with redirect_stderr(log):
            httpd = server.make_server(self.data, health, "127.0.0.1", 0, quiet=True, state_dir=self.root / "state")
        self.addCleanup(httpd.server_close)
        threading.Thread(target=httpd.serve_forever, daemon=True).start()
        self.addCleanup(httpd.shutdown)
        self.assertIn("inside the data folder", log.getvalue())

        def post(path, doc):
            body = encode(doc)
            connection = http.client.HTTPConnection("127.0.0.1", httpd.server_address[1], timeout=5)
            self.addCleanup(connection.close)
            connection.request("POST", path, body=body, headers={
                "Content-Type": "application/json", "X-Content-SHA256": hashlib.sha256(body).hexdigest(),
            })
            return connection.getresponse().status

        self.assertEqual(post("/v1/health/daily/2026-11", health_doc()), 503)
        self.assertFalse(health.exists())
        self.assertEqual(post("/v1/documents/sessions/s1", session_doc("s1")), 201)


if __name__ == "__main__":
    unittest.main()
