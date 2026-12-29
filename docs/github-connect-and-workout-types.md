# GitHub Connect + Generalizing Workout Types

*Pre-read companion to `program-versioning-design.md`, 2026-07-04. Status:
DESIGN — extends the Obsidian-model north star with (a) the Connect
mechanics, (b) a gap analysis for HIIT / traditional bodybuilding /
other session shapes, (c) prior-art survey of open data models. No
implementation until the together-session rules.*

## A. GitHub Connect — yes, in two steps

The versioning doc already rules the architecture: **definitions are
files, outcomes are the database**. Connect is just the transport.

**Step 0 (no network, already near-free after the lean-core refactor):**
serialize `ProgramBlueprints` + the exercise catalog into documented
JSON files checked into THIS repo; the app bundles and imports them at
launch as Version 1. `DayPlan`/`SessionPlan`/`Exercise` are already
Codable-shaped and behind one resolve seam (`Catalog.exercise(id:)`,
`ProgramLibrary.plan(on:)`), so this is a serialization task, not a
modeling task.

**Step 1 (Connect proper):** a settings card pointing at a repo —
`owner/name`, branch, path — with a fine-grained PAT (contents:read on
one repo) stored in the Keychain.
- Fetch via the GitHub Contents API with ETag caching; "Check for
  updates" pulls, validates (typed decode against `schema_version`,
  honest error surface, never a partial import), and offers **Activate**
  as a new `ProgramVersion` keyed by content hash — exactly the
  (file, hash) immutability the versioning doc defines.
- The app **never writes definition files**. Editing happens in GitHub
  (web editor on phone is fine for a JSON tweak); the app is the lens.
- Optional write-back is for OUTCOMES only and to a separate private
  repo: the existing `CloudWorkoutExportSnapshot` JSON pushed via the
  API — same artifact, second destination. Nice-to-have, not coupled.
- Community later: public repos of exercise packs / programs imported
  read-only by URL — additive, needs no new architecture (Liftosaur has
  validated this exact loop: community programs shared as text/links).

## B. Does the data model accommodate HIIT, bodybuilding, etc.?

Mostly yes — the plan model was built for this. A `SessionPlan` is a
flat list of `PlannedItem`s (round, role, prescription); new session
shapes are new *emission patterns*, not new engines. Three real gaps:

**1. HIIT / intervals — needs a richer cardio prescription.**
Today `SteadySpec` carries duration + HR/cadence targets and every
steady block is athlete-started. Intervals need:
- `SteadyTarget` gains optional watts (and later %FTP / RPE) ranges.
- An interval ladder must **auto-chain**: one ▶ runs
  work→recover→work…; a `chained` flag on steady items (or an
  `.intervals` step group) — recovery after work is morally "rest
  auto-runs", so the standing rule already permits it.
- Authoring: generalize `DayPlan.steadyBlocks` to cardio blocks with a
  `repeat(count, [blocks])` node that COMPILES to flat items where
  round = interval index — rounds already exist, display falls out.
- Prior art to copy deliberately: **Zwift `.zwo`** (SteadyState /
  IntervalsT with on/off duration+power / Ramp / Cooldown) and **Garmin
  FIT workout steps** (durationType + targetType + intensity +
  repeat-step). Our grammar should be expressible in ≤ their grammar so
  future import/export is mechanical.

**2. Traditional bodybuilding (straight sets) — needs slot-major
emission + one presentation fix.**
4×8–12 bench with 2-min rests, then move on. Two changes:
- `DayPlan` gains an ordering: `.roundMajor` (today's giant set: round 1
  visits every station) vs `.slotMajor` (all of exercise 1's sets with
  rests, then exercise 2). Same `PlannedItem`s, different order.
- Engine/rail rule fix: presentation must follow the **prescription**,
  not the round style. A `.effort` item walked one-at-a-time should get
  station pills + ✓ (today circuit `.work` items are assumed
  tempo-driven). One conditional in `SessionRows`/`enterCurrentGroup`.
- Set-type vocabulary: `LoggedSetIntent` already covers
  warmup/work/assisted/failure/technique; extend the prescription enum
  (`.amrap(minReps:)`, drop-set modifier) only when a program actually
  prescribes them. **wger's set types** (normal, dropset, myo, partial,
  forced, tut, iso) are the reference list to not reinvent.
- Supersets of 2–3 are already just a stations round with 2–3 slots.

**3. Exercise packs — adopt the public taxonomy as optional metadata.**
Our `Exercise` has things nobody else has (tempo phases, per-side
modes, measurements, evidence) — keep them. What we lack for
interop/browsing: `primaryMuscles`/`secondaryMuscles`, `force`
(push/pull/static), `mechanic` (compound/isolation), `level`. Add as
optional fields so a pack file can be a **superset of
free-exercise-db's schema** — then their ~800 public-domain exercises
(with images + `schema.json` linting) import as a community pack for
free.

## C. Prior art — what to learn from whom

| Source | Steal | Skip |
|---|---|---|
| **wger** (self-hosted FLOSS) | Slot/SlotEntry model (≥2 entries in a slot = superset — mirrors our slots); per-iteration declarative progression configs; logs storing prescribed *and* performed | Server-centric sync; their progression configs replace what our `SlotTargetEngine` already does better in-app |
| **Liftosaur** (local clone) | Programs-as-text + community sharing loop (validates the whole GitHub direction); planner text format ergonomics; `isAmrap`/`minReps`/`logRpe`/unilateral flags on sets | Liftoscript (`finishDayExpr` scripting) — an interpreter in definition files; keep progression an app-engine concern, files carry parameters. Matches "decisions upstream" |
| **free-exercise-db** | Exercise taxonomy + 800 public-domain exercises + images; `schema.json`-linted JSON-per-exercise in a repo — literally our exercise-pack format target | Nothing structural — it's content |
| **Zwift `.zwo` / Garmin FIT** | The interval grammar: step = duration + target + intensity, with repeat nodes | XML; power-meter-only assumptions |
| **Hevy/Strong** (competitive notes) | Set-type chips and superset-grouping UX grammar | Closed models; log-only (no program semantics) |

## D. Proposed rulings to add to the session agenda

- **D5 — Connect scope:** Step 0 now (files in this repo, bundled
  import); Step 1 (PAT + Contents API pull/activate) when Step 0 has
  survived a few weeks of real edits. Outcome write-back deferred.
- **D6 — Interval grammar:** adopt the FIT/zwo-shaped
  `block = steady | repeat(count, blocks)` node in definition files,
  compiled to flat plan items.
- **D7 — Ordering axis:** `roundMajor | slotMajor` on a day, which is
  the entire structural difference between "giant set" and "traditional
  bodybuilding".
- **D8 — Pack compatibility:** exercise-pack schema = superset of
  free-exercise-db; muscles/force/mechanic optional on `Exercise`.
