# Program Versioning — Design for the Together-Session

*Draft for discussion, 2026-07-03. Owner framing: "a program was active
between those dates, then the program evolved from day Y… decide what
changes change in place and what forks a new program." Status: DESIGN —
no implementation until the together-session settles the open questions.*

## The reframe

The rotation system already IS program versioning on a schedule — Wave 2
is a fork with a planned effectiveFrom. This design makes that explicit
and extends it to unscheduled evolution (owner edits), unifying both
under one model.

## Proposed model

**ProgramVersion** (SwiftData, same store as sessions):
- `id`, `parentVersionID?`
- `effectiveFrom: Date`
- `payload`: the full blueprint set (days → slots/exercise circuits,
  rep ranges, rest lengths, rotation rules, test/deload placement) as a
  versioned Codable document
- `provenance`: plannedRotation | ownerEdit
- `note`: why ("swapped rows for chest-supported after shoulder ache")

Resolution: program active on date D = version with max(effectiveFrom ≤ D).
"Active between dates" and per-week adherence-vs-the-right-plan fall out.

**Seeding:** current hardcoded ProgramBlueprints serialize into the store
as Version 1 anchored at the program start; the loader prefers the store;
code stops being the source of truth (stays as the seed + schema).

**Engines stay code:** ProgramClock, SlotTargetEngine, rotation resolution
are rules; versions carry parameters. (Liftosaur's rules-as-data needs a
language; single-owner app doesn't.)

## In-place vs fork — proposed dividing line

**"Does the change reinterpret the past?"**

| In place (content facts) | Fork (new ProgramVersion) |
|---|---|
| descriptions, cues, demo videos | slot swaps outside planned rotation |
| equipment tags, zone notes | rep-range / progression-rule changes |
| display labels, anchor names | add/remove slots or days |
| within-zone ordering | tempo prescriptions, rest lengths |

**Exercise-level rule:** exerciseID is immutable identity. Content edits
in place; SEMANTIC changes (effort unit, measurement scale, sides) fork
the spec version or mint a new exerciseID. Live test case: stick-angle
110°→180° (open question #1) is a measurement-semantics change.

## Interplay with task #30 (approved storage evolution)

#30 stamps sessions (position + target-at-confirm) so HISTORY stays
honest; this design versions the PLAN. They meet at the stamp: the
session's position stamp should reference the ProgramVersion id (better
than a raw wave/week number). Recommended order: settle this design →
implement versions → then #30 stamps point at version ids. (#30's
single-outcome-type merge is independent and can go first.)

## Open questions for the session

1. **Editing surface.** In-app editor vs program-as-config (JSON/MD in
   the repo, imported as a new version). Recommendation: config + import
   — diffable program history in git, no editor UI to build/maintain.
2. **Granularity.** Whole-program versions (recommended: simple, few,
   meaningful) vs per-day/per-slot patches.
3. **Waves.** Materialize each wave as a version, or keep rotation rules
   INSIDE a version so forks = genuine rule changes (recommended: the
   latter; version list stays "the program changed", not "time passed").
4. **Catalog storage.** Move exercises to the store with the same
   seed-then-own pattern, or keep catalog in code and version only specs'
   semantic fields? (Full move enables in-app exercise creation later.)
5. **Retroactive edits.** Is editing a version's effectiveFrom / payload
   after sessions ran under it ever allowed? (Recommendation: no —
   corrections are new versions; stamps in #30 make old sessions
   self-defending anyway.)

## North star (owner, 2026-07-03): the Obsidian model

"Different people can define their own exercise lists and programs as
JSON files in GitHub." Adopted as the directional constraint. Its core
split — **definitions are files, outcomes are the database** — reshapes
the design:

- The app is a lens over definition files; it imports and activates,
  never edits. Sessions/history/judgments stay in the private store.
- A version = an imported (file, content-hash) pair; immutable by
  construction; effectiveFrom = activation. "In place vs fork" reduces
  to git semantics — every edit is a new hash; the app just decides
  whether activating it is a content refresh (same structure) or a
  program change (new version lineage), which the schema can declare.
- Open question 1 (editing surface) → ANSWERED: files. Question 4
  (catalog) → files (exercise packs). Question 5 (retroactive edits) →
  ANSWERED: never; corrections are new hashes.
- Still open: file granularity (one program.json vs folder), waves as
  rules-in-file (still recommended), ID namespacing for a future
  community (defer; keep IDs stable strings now).

**Move-closer-now step:** the seed phase serializes the current
hardcoded program + exercise catalog into documented, human-writable
JSON files checked into THIS repo; the app bundles + imports them at
launch. From that day the owner's program is already a JSON file on
GitHub — the dream's first citizen. Community features later are
additive, not architectural.
