#!/usr/bin/env python3
"""The workout-program skill's scripts. The app's own check is left out here
(TrainingFolderCheckTests covers it), so this needs no Swift."""

import contextlib
import importlib.util
import io
import json
import plistlib
import re
import subprocess
import sys
import tempfile
import unittest
from datetime import date, timedelta
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
SKILL = ROOT / "skills" / "workout-program"


def load(name):
    spec = importlib.util.spec_from_file_location(name, SKILL / "scripts" / f"{name}.py")
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


training = load("training")
server_job = load("server_job")


class DraftTests(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.data, self.root = Path(temp.name) / "data", Path(temp.name)
        self.count = 0
        draft = self.start()
        self.write(draft, "gyms/shed.json", {"kind": "gym", "id": "shed", "name": "Shed"})
        self.write(draft, "definitions/programs/plan.json", {"kind": "program", "id": "plan", "version": "1", "name": "A"})
        self.write(draft, "week-plans/now.json", self.week_plan("8-10"))
        self.write(draft, "athlete.json", {"kind": "athlete", "programs": []})
        self.lines = self.publish(draft)

    def start(self):
        self.count += 1
        draft = self.root / f"draft{self.count}"
        with contextlib.redirect_stdout(io.StringIO()):
            training.start(draft, self.data)
        return draft

    def publish(self, draft):
        out = io.StringIO()
        with contextlib.redirect_stdout(out):
            training.publish(draft, self.data)
        return out.getvalue().splitlines()

    def write(self, folder, name, doc):
        (folder / name).write_text(json.dumps(doc))

    def read(self, folder, name):
        return json.loads((folder / name).read_text())

    def week_plan(self, reps, note=None):
        monday = date.today() - timedelta(days=date.today().weekday())
        return {"weekStart": monday.isoformat(), "note": note, "days": {"a": {"slots": {"s": {"reps": reps}}}}}

    def test_the_athlete_file_goes_last_and_edits_are_stamped(self):
        self.assertEqual(self.lines[0], "published gyms/shed.json")
        self.assertEqual(self.lines[-1], "published athlete.json")
        self.assertTrue(self.read(self.data, "athlete.json")["updatedAt"].endswith("Z"))
        self.assertEqual(self.publish(self.start()), ["nothing changed"])

    def test_a_replaced_gym_is_kept(self):
        draft = self.start()
        gym = self.read(draft, "gyms/shed.json")
        self.write(draft, "gyms/shed.json", dict(gym, name="Barn"))
        self.publish(draft)
        now = self.read(self.data, "gyms/shed.json")
        self.assertEqual(now["name"], "Barn")
        self.assertGreater(now["updatedAt"], gym["updatedAt"])
        self.assertEqual(len(list((self.data / "gyms/history").glob("*.json"))), 1)

    def test_an_edited_program_needs_a_higher_version(self):
        draft = self.start()
        program = dict(self.read(draft, "definitions/programs/plan.json"), name="B")
        self.write(draft, "definitions/programs/plan.json", program)
        with self.assertRaisesRegex(ValueError, "version did not go up"):
            self.publish(draft)
        self.write(draft, "definitions/programs/plan.json", dict(program, version="1.1"))
        self.assertEqual(self.publish(draft), ["published definitions/programs/plan.json"])

    def test_a_change_made_on_the_phone_meanwhile_is_not_overwritten(self):
        draft = self.start()
        self.write(draft, "gyms/shed.json", dict(self.read(draft, "gyms/shed.json"), name="Barn"))
        self.write(self.data, "gyms/shed.json", dict(self.read(self.data, "gyms/shed.json"), name="Loft"))
        with self.assertRaisesRegex(ValueError, "changed after this draft"):
            self.publish(draft)
        self.assertEqual(self.read(self.data, "gyms/shed.json")["name"], "Loft")

    def test_a_begun_week_keeps_its_picks_but_not_its_note(self):
        draft = self.start()
        self.write(draft, "week-plans/now.json", self.week_plan("8-10", "Easy week"))
        self.publish(draft)
        draft = self.start()
        self.write(draft, "week-plans/now.json", self.week_plan("5"))
        with self.assertRaisesRegex(ValueError, "week has begun"):
            self.publish(draft)

    def test_only_dated_files_can_be_removed(self):
        draft = self.start()
        (draft / "week-plans/now.json").unlink()
        self.assertEqual(self.publish(draft), ["removed week-plans/now.json"])
        draft = self.start()
        (draft / "gyms/shed.json").unlink()
        with self.assertRaisesRegex(ValueError, "stay"):
            self.publish(draft)


class ServerJobTests(unittest.TestCase):
    def run_job(self, *arguments):
        done = subprocess.run(
            [sys.executable, str(SKILL / "scripts/server_job.py"), *arguments], capture_output=True, text=True, check=True
        )
        return done.stdout

    def test_showing_the_plan_writes_nothing_and_writing_makes_one_file(self):
        with tempfile.TemporaryDirectory() as folder:
            out = Path(folder) / "agents" / "job.plist"
            options = ["--port", "18801", "--data-dir", f"{folder}/my data", "--state-dir", f"{folder}/state", "--out", str(out)]
            self.assertIn("bootstrap", self.run_job(*options))
            self.assertFalse(out.exists())
            self.run_job(*options, "--require-pairing", "--coach", "orca", "--write")
            job = plistlib.loads(out.read_bytes())
            command = job["ProgramArguments"]
            self.assertEqual(command[command.index("--data-dir") + 1], f"{folder}/my data")
            self.assertEqual(command[command.index("--bind") + 1], "127.0.0.1")
            self.assertIn("--require-pairing", command)
            self.assertIn("orca.py --bot workout --chat Coach", command[command.index("--coach") + 1])

    def test_an_https_port_in_use_is_never_chosen(self):
        status = {"BackendState": "Running", "Self": {"DNSName": "mac.example.ts.net."}}
        self.assertEqual(server_job.serve_plan(status, {}, 8787), (443, "https://mac.example.ts.net"))
        site = {"Handlers": {"/": {"Proxy": "http://127.0.0.1:3000"}}}
        serving = {"TCP": {"443": {}}, "Web": {"mac.example.ts.net:443": site}}
        self.assertEqual(server_job.serve_plan(status, serving, 8787), (8443, "https://mac.example.ts.net:8443"))
        self.assertEqual(server_job.serve_plan(status, serving, 3000), (443, "https://mac.example.ts.net"), "already its own")
        self.assertIsNone(server_job.serve_plan({}, {}, 8787))


class SkillFileTests(unittest.TestCase):
    def test_links_lead_somewhere(self):
        def anchors(path):
            heads = re.findall(r"^#+ (.+)$", path.read_text(), re.M)
            return {re.sub(r"[^\w\- ]", "", head.lower()).replace(" ", "-") for head in heads}

        for page in [SKILL / "SKILL.md", *sorted((SKILL / "references").glob("*.md"))]:
            for link in re.findall(r"\]\(([^)\s]+)\)", page.read_text()):
                if link.startswith("http"):
                    continue
                name, _, anchor = link.partition("#")
                target = (page.parent / name).resolve() if name else page
                self.assertTrue(target.exists(), f"{page.name}: {link}")
                if anchor:
                    self.assertIn(anchor, anchors(target), f"{page.name}: {link}")

    def test_the_header_fits_every_agent(self):
        header = (SKILL / "SKILL.md").read_text().split("---")[1]
        fields = dict(line.split(": ", 1) for line in header.strip().splitlines())
        self.assertEqual(fields["name"], SKILL.name)
        self.assertLessEqual(len(fields["description"]), 1024)
        self.assertLessEqual(len(fields["compatibility"]), 500)


if __name__ == "__main__":
    unittest.main()
