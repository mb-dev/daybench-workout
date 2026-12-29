#!/usr/bin/env python3
"""Check a Workout program file before the app sees it.

    python3 validate_program.py PROGRAM.json [--schema program.schema.json]
                                             [--expect-id PROGRAM_ID]
                                             [--pack PACK.json]...

Two passes, standard library only:
1. `program.schema.json` (JSON Schema): structure, value lists, and that
   every exercise id is one the app knows.
   `--pack` adds the exercises of a private pack to those.
2. Cross-references a schema cannot express: day and slot ids that must
   exist or be unique, pools that must contain their variants, rep ranges
   that must run low to high.

Exit 0 with a summary of the week when the file is accepted, 1 with every
problem found otherwise. The schema is stricter than the app in one way on
purpose: an unknown key is an error here, where the app would silently
ignore it (and the typo with it).
"""
import argparse
import copy
import datetime
import json
import re
import sys
from pathlib import Path

WEEKDAYS = ["sunday", "monday", "tuesday", "wednesday", "thursday", "friday", "saturday"]
TYPES = {"object": dict, "array": list, "string": str, "boolean": bool}


def _is_type(value, name):
    if name == "integer":
        return isinstance(value, int) and not isinstance(value, bool)
    if name == "number":
        return isinstance(value, (int, float)) and not isinstance(value, bool)
    return isinstance(value, TYPES[name])


def _where(path):
    return "".join(f"[{p}]" if isinstance(p, int) else f".{p}" for p in path).lstrip(".") or "file"


def schema_errors(value, schema, root, path=()):
    """The subset of JSON Schema 2020-12 that program.schema.json uses."""
    errors = []
    if "$ref" in schema:
        target = root
        for part in schema["$ref"].lstrip("#/").split("/"):
            target = target[part]
        errors += schema_errors(value, target, root, path)
    at = _where(path)
    if "const" in schema and value != schema["const"]:
        errors.append(f"{at}: must be {json.dumps(schema['const'])}, found {json.dumps(value)}")
    if "enum" in schema and value not in schema["enum"]:
        shown = schema["enum"] if len(schema["enum"]) <= 8 else None
        hint = f"one of {json.dumps(shown)}" if shown else (schema.get("description") or "a listed value")
        errors.append(f"{at}: {json.dumps(value)} is not allowed; expected {hint}")
    if "type" in schema and not _is_type(value, schema["type"]):
        errors.append(f"{at}: must be {schema['type']}, found {json.dumps(value)}")
        return errors
    if isinstance(value, str):
        if "pattern" in schema and not re.search(schema["pattern"], value):
            errors.append(f"{at}: {json.dumps(value)} does not look like {schema.get('description') or schema['pattern']}")
        if len(value) < schema.get("minLength", 0):
            errors.append(f"{at}: must not be empty")
    if isinstance(value, (int, float)) and not isinstance(value, bool):
        if "minimum" in schema and value < schema["minimum"]:
            errors.append(f"{at}: must be at least {schema['minimum']}, found {value}")
    if isinstance(value, list):
        if len(value) < schema.get("minItems", 0):
            errors.append(f"{at}: needs at least {schema['minItems']} item(s)")
        if "items" in schema:
            for index, item in enumerate(value):
                errors += schema_errors(item, schema["items"], root, path + (index,))
    if isinstance(value, dict):
        properties = schema.get("properties", {})
        for key in schema.get("required", []):
            if key not in value:
                errors.append(f"{at}: missing \"{key}\"")
        for key, item in value.items():
            if "propertyNames" in schema:
                errors += [e.replace(_where(path + (key,)) + ":", f"{at}: key", 1)
                           for e in schema_errors(key, schema["propertyNames"], root, path + (key,))]
            if key in properties:
                errors += schema_errors(item, properties[key], root, path + (key,))
            elif "additionalProperties" in schema:
                extra = schema["additionalProperties"]
                if extra is False:
                    errors.append(f"{at}: unknown key \"{key}\" (known: {', '.join(sorted(properties))})")
                elif isinstance(extra, dict):
                    errors += schema_errors(item, extra, root, path + (key,))
    for sub in schema.get("allOf", []):
        errors += schema_errors(value, sub, root, path)
    if "if" in schema and not schema_errors(value, schema["if"], root, path):
        errors += schema_errors(value, schema.get("then", {}), root, path)
    if "oneOf" in schema:
        results = [schema_errors(value, sub, root, path) for sub in schema["oneOf"]]
        if sum(1 for r in results if not r) != 1:
            errors += min(results, key=len) or [f"{at}: matches more than one allowed form"]
    return errors


def _schemes(slot):
    yield "scheme", slot.get("scheme")
    for key in ("schemeByWave", "schemeByVariant"):
        for name, scheme in (slot.get(key) or {}).items():
            yield f"{key}.{name}", scheme


def _walk(items, in_rounds=False):
    for item in items or []:
        if not isinstance(item, dict):
            continue
        yield item, in_rounds
        if item.get("type") == "rounds":
            yield from _walk(item.get("items"), True)
            yield from _walk(item.get("betweenRounds"), False)


def reference_errors(program):
    """Checks across the file. Assumes the schema pass found nothing."""
    errors = []
    days = program["days"]
    day_by_id = {}
    for day in days:
        if day["id"] in day_by_id:
            errors.append(f"days: day id \"{day['id']}\" is used twice")
        day_by_id[day["id"]] = day
    primary = lambda day_id: day_by_id[day_id].get("purpose", "primary") == "primary"

    schedule = program["schedule"]
    scheduled = set()
    for weekday, assigned in schedule["days"].items():
        for day_id in [assigned] if isinstance(assigned, str) else assigned:
            scheduled.add(day_id)
            if day_id not in day_by_id:
                errors.append(f"schedule.days.{weekday}: no day with id \"{day_id}\"")

    visit = schedule.get("visitOrder")
    visit_ids = [visit["priority"], *visit["bonus"]] if visit else []
    if len(set(visit_ids)) != len(visit_ids):
        errors.append("schedule.visitOrder: the priority and bonus days must all be different")
    for day_id in visit_ids:
        if day_id not in day_by_id:
            errors.append(f"schedule.visitOrder: no day with id \"{day_id}\"")
        elif not primary(day_id) or day_by_id[day_id]["category"] != "strength":
            errors.append(f"schedule.visitOrder: \"{day_id}\" must be a primary strength day")

    for date, override in (schedule.get("dateOverrides") or {}).items():
        at = f"schedule.dateOverrides.{date}"
        try:
            datetime.date.fromisoformat(date)
        except ValueError:
            errors.append(f"{at}: not a real calendar date")
        missing = [d for d in (override["day"], override["replaces"]) if d not in day_by_id]
        errors += [f"{at}: no day with id \"{d}\"" for d in missing]
        if not missing and (
            override["day"] == override["replaces"] or override["day"] in scheduled
            or override["day"] in visit_ids or not primary(override["day"])
        ):
            errors.append(f"{at}: \"{override['day']}\" must be a primary day that is not on the weekly "
                          "schedule or in the visit order, and not the day it replaces")

    for pillar in (program.get("narrative") or {}).get("pillars") or []:
        for day_id in pillar["dayIds"]:
            if day_id not in day_by_id:
                errors.append(f"narrative.pillars \"{pillar['name']}\": no day with id \"{day_id}\"")

    waves = (program.get("periodization") or {}).get("wavesPerCycle")
    slot_day = {}
    for day in days:
        fixed_ids = set()
        for item, in_rounds in _walk(day.get("items")):
            kind = item.get("type")
            if kind == "exercise":
                item_id = item.get("id", item["exerciseId"])
                if item_id in fixed_ids:
                    errors.append(f"day {day['id']}: fixed exercise \"{item_id}\" appears twice; give one an \"id\"")
                fixed_ids.add(item_id)
            if kind != "slot":
                continue
            slot = item["id"]
            if slot in slot_day:
                errors.append(f"day {day['id']}: slot id \"{slot}\" is already used in day {slot_day[slot]}")
            slot_day[slot] = day["id"]
            variants = [v if isinstance(v, str) else v["exerciseId"] for v in item["variants"]]
            if "pool" in item:
                absent = [v for v in variants if v not in item["pool"]]
                if absent:
                    errors.append(f"slot {slot}: pool is missing variants {absent}")
            for name, scheme in _schemes(item):
                ranges = [scheme["reps"], scheme.get("restPause"), *[s["reps"] for s in scheme.get("sets") or []]]
                for text in filter(None, ranges):
                    low, _, high = text.partition("-")
                    if high and int(low) > int(high):
                        errors.append(f"slot {slot} {name}: range \"{text}\" runs high to low")
                if "rounds" not in scheme and not in_rounds:
                    errors.append(f"slot {slot} {name}: needs \"rounds\" (the slot is not inside a rounds group)")
            for wave in item.get("schemeByWave") or {}:
                if waves and not 1 <= int(wave) <= waves:
                    errors.append(f"slot {slot} schemeByWave.{wave}: the cycle only has waves 1-{waves}")

    for tracked in program.get("trackedRotations") or []:
        if tracked["dayId"] not in day_by_id:
            errors.append(f"trackedRotations \"{tracked['label']}\": no day with id \"{tracked['dayId']}\"")
        elif slot_day.get(tracked["slotId"]) != tracked["dayId"]:
            errors.append(f"trackedRotations \"{tracked['label']}\": day {tracked['dayId']} has no slot \"{tracked['slotId']}\"")
    return errors


def validate(program, schema, expect_id=None):
    errors = schema_errors(program, schema, schema)
    if not errors:
        errors = reference_errors(program)
    if expect_id and isinstance(program, dict) and program.get("id") != expect_id:
        errors.append(f"id: must stay \"{expect_id}\" (history is tied to it), found {json.dumps(program.get('id'))}")
    return errors


def with_packs(schema, packs):
    """`schema`, also knowing the exercises of these pack files."""
    schema = copy.deepcopy(schema)
    for pack in packs:
        for exercise in pack.get("exercises") or []:
            schema["$defs"]["exerciseId"]["enum"].append(exercise["id"])
            # Only what runs on its own clock may be a fixed item.
            if exercise.get("durationSeconds") or exercise.get("tempo"):
                schema["$defs"]["fixedExerciseId"]["enum"].append(exercise["id"])
    return schema


def summary(program):
    names = {day["id"]: day["name"] for day in program["days"]}
    lines = [f"ACCEPTED: {program['id']} · {program['name']}", "", "Week"]
    for weekday in WEEKDAYS:
        assigned = program["schedule"]["days"][weekday]
        ids = [assigned] if isinstance(assigned, str) else assigned
        lines.append(f"  {weekday.capitalize()}: {' / '.join(names[i] for i in ids)}")
    for day in program["days"]:
        lines += ["", f"{day['name']} [{day['id']}]"]
        for item, in_rounds in _walk(day.get("items")):
            pad = "    " if in_rounds else "  "
            kind = item["type"]
            if kind == "rounds":
                lines.append(f"  {item['count']} rounds:")
            elif kind == "exercise":
                lines.append(f"{pad}{item['exerciseId']}")
            elif kind == "rest":
                lines.append(f"{pad}rest {item['seconds']}s")
            else:
                variants = [v if isinstance(v, str) else f"{v['exerciseId']} ({v.get('grip', 'default')})"
                            for v in item["variants"]]
                lines.append(f"{pad}{item['role']}: {' → '.join(variants)}")
                text = lambda s: " / ".join(x["reps"] for x in s["sets"]) if s.get("sets") else (
                    f"{s['rounds']} x {s['reps']}" if "rounds" in s else s["reps"])
                by_wave = item.get("schemeByWave") or {}
                detail = ", ".join(f"w{w} {text(by_wave[w])}" for w in sorted(by_wave, key=int)) or text(item["scheme"])
                lines.append(f"{pad}  {detail}")
    return "\n".join(lines)


def main():
    parser = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    parser.add_argument("program", type=Path)
    parser.add_argument("--schema", type=Path, default=Path(__file__).resolve().parent / "program.schema.json")
    parser.add_argument("--expect-id")
    parser.add_argument("--pack", type=Path, action="append", default=[], help="a private exercise pack; repeat for more")
    args = parser.parse_args()
    try:
        program = json.loads(args.program.read_text())
    except (OSError, ValueError) as error:
        print(f"REFUSED: {args.program.name} is not readable JSON: {error}", file=sys.stderr)
        return 1
    schema = with_packs(json.loads(args.schema.read_text()), [json.loads(path.read_text()) for path in args.pack])
    errors = validate(program, schema, args.expect_id)
    if errors:
        print(f"REFUSED: {len(errors)} problem(s) in {args.program.name}", file=sys.stderr)
        for error in errors:
            print(f"  - {error}", file=sys.stderr)
        return 1
    print(summary(program))
    return 0


if __name__ == "__main__":
    sys.exit(main())
