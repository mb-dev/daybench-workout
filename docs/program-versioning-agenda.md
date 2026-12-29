# #33 Program Versioning — Session Agenda (one page)

*Prepared 2026-07-04. Pre-read: `docs/program-versioning-design.md` (5 min)
and `docs/github-connect-and-workout-types.md` (Connect mechanics, HIIT/
bodybuilding gap analysis, prior-art survey — adds D5-D8).
Goal: leave with rulings recorded so #30 (storage evolution) and #39 (cardio
dissolution) unpark, in an agreed order.*

## Decisions on the table

**D1 — Adopt the Obsidian split as architecture.** Definitions are files
(program + exercise packs, human-writable JSON in this repo, bundled +
imported); outcomes are the database. Already the stated north star — this
session makes it a ruling. If yes: editing surface, catalog storage, and
retroactive edits are all closed as answered (files / files / never).

**D2 — File granularity.** One `program.json` vs a folder (days/packs split).
*Recommendation: `program.json` + separate exercise-pack file(s); split days
only when the file actually hurts.*

**D3 — Waves.** Rotation rules live INSIDE a version's file, so the version
list reads "the program changed", never "time passed". *Recommendation: yes
(as drafted).*

**D4 — Fork boundary, concretely.** How a new file content-hash declares
itself: content refresh (same lineage, descriptions/cues/videos) vs program
change (new version, new `effectiveFrom`). *Recommendation: the file declares
lineage explicitly (`revisionOf` field); the importer sanity-diffs structure
and refuses a "refresh" that actually changed slots/ranges.*

**D5 — Permanent weekday edits (parked at #41).** Day overrides are now
shipped as strictly one-occurrence; "change my Fridays" is a program edit by
rule. Decide the flow the owner actually uses: edit the JSON + activate
(pure files answer), and/or a later "promote this day's override into the
program" affordance that writes the file for you. *Recommendation: files-only
now; promotion affordance is additive later if editing JSON at the gym ever
hurts.*

**D6 — Single outcome type (#30).** One outcome record replacing the
LoggedSet / ExerciseEntry split. Independent of versioning by the design
doc's own analysis. Decide: land it BEFORE versions (fewer types to stamp)
or after. *Recommendation: before — it shrinks what a version stamp must
reference.*

**D7 — Sequencing.** Seed-to-JSON step (serialize today's hardcoded program
+ catalog into checked-in files) relative to #48 (clock injection) and #39.
*Recommendation: #48 finishes first (mechanical, already half done); then
seed-to-JSON as #33's first implementation step; #39 rides on the new
definitions (cardio days become file content, not code).*

## Live test cases to check each ruling against

1. Stick-angle 110°→180° — measurement-semantics change: new spec version or
   new exerciseID?
2. "My Fridays now open with RDL" — permanent weekday edit through D5's flow.
3. Calf-raise continuum membership — catalog data change: refresh or fork?
4. A mid-wave slot swap after a shoulder ache — fork with `effectiveFrom` =
   next session, and what last week's adherence view shows afterward.

## Exit criteria

Each D1–D7 recorded as a ruling in `program-versioning-design.md`; parked
items (#30, #39) get an agreed order; first implementation task named.
