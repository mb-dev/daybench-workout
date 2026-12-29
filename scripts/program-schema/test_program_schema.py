"""python3 -m unittest test_program_schema  (from scripts/program-schema)"""
import copy
import json
import unittest
from pathlib import Path

from validate_program import validate, with_packs

HERE = Path(__file__).resolve().parent
ROOT = HERE.parent.parent
SCHEMA = json.loads((HERE / "program.schema.json").read_text())


def mutated(program, ops):
    program = copy.deepcopy(program)
    for op in ops:
        path = op.get("set") or op["delete"]
        target = program
        for part in path[:-1]:
            target = target[part]
        if "delete" in op:
            del target[path[-1]]
        else:
            target[path[-1]] = op["value"]
    return program


class ProgramSchemaTests(unittest.TestCase):
    def test_every_program_in_the_repository_is_accepted(self):
        for path in sorted((ROOT / "content/programs").glob("*.json")):
            with self.subTest(path.name):
                self.assertEqual(validate(json.loads(path.read_text()), SCHEMA), [])

    def test_every_case_is_refused_for_the_stated_reason(self):
        suite = json.loads((HERE / "cases.json").read_text())
        base = json.loads((ROOT / suite["base"]).read_text())
        for case in suite["cases"]:
            with self.subTest(case["name"]):
                errors = validate(mutated(base, case["ops"]), SCHEMA)
                self.assertTrue(errors, "accepted a file it should refuse")
                self.assertTrue(any(case["expect"] in e for e in errors), errors)

    def test_the_program_id_is_pinned_when_asked(self):
        base = json.loads((HERE / "sample-program.json").read_text())
        self.assertEqual(validate(base, SCHEMA, expect_id="sample-five-day"), [])
        self.assertTrue(validate(dict(base, id="sample-renamed"), SCHEMA, expect_id="sample-five-day"))

    def test_a_private_pack_adds_its_exercises(self):
        program = json.loads((HERE / "sample-program.json").read_text())
        text = json.dumps(program).replace('"lat-pulldown"', '"my-band-row"').replace('"bb-easy-walk"', '"my-swim"')
        pack = {"exercises": [{"id": "my-band-row"}, {"id": "my-swim", "durationSeconds": 1200}]}
        self.assertTrue(validate(json.loads(text), SCHEMA))
        self.assertEqual(validate(json.loads(text), with_packs(SCHEMA, [pack])), [])
        self.assertTrue(validate(program, SCHEMA) == [], "the shared schema is not changed")

    def test_the_committed_schema_is_the_template_with_values_filled_in(self):
        template = json.loads((HERE / "schema.template.json").read_text())
        stripped = copy.deepcopy(SCHEMA)
        for name, definition in template["$defs"].items():
            if definition.get("enum") == []:
                self.assertTrue(stripped["$defs"][name]["enum"], name)
                stripped["$defs"][name]["enum"] = []
        self.assertEqual(stripped, template)


if __name__ == "__main__":
    unittest.main()
