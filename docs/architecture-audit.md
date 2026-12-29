# Architecture & UI Audit — vs. Iron & Liftosaur (open-source comparators)

*Coordinator audit, 2026-07-03. Comparators: `~/workspace/opensource/Iron`
(Swift/Core Data, strength-only tracker) and `~/workspace/opensource/liftosaur`
(TypeScript PWA, program-as-code). Read-only survey of their data models and
layering against ours at commit e5b9d04.*

## Their shapes, briefly

**Iron** — Core Data `WorkoutDataKit` framework (separate from app UI):
`Workout → WorkoutExercise (exerciseUuid) → WorkoutSet` (weight, reps,
isCompleted, tag, RPE, comment). ONE set type for every outcome. Exercise
catalog is a value-type struct from everkinetic JSON: uuid, title, aliases,
description, primary/secondary muscles, equipment list, steps, tips.
Routines/plans are a parallel entity family (`WorkoutRoutineSet` with
min/max reps).

**Liftosaur** — models/engine separated from UI; program-as-code
(Liftoscript). `IHistoryEntry` per exercise (exercise ref, `sets[]`,
`warmupSets[]`, notes, `programExerciseId`, progression-state snapshot)
→ `ISet` with everything optional on ONE row: the prescription (reps,
weight, minReps, rpe, isAmrap, timer) AND the completion (completedReps,
completedWeight, completedRpe, completedRepsLeft for unilateral).
History entries snapshot the program-state DIFF that the workout caused
(`diffState`) — history explains *why* the program changed.

## Where we are ahead (validated by the comparison)

1. **Program-as-data with a deterministic engine.** Blueprints + ProgramClock
   + SlotTargetEngine is the strongest program representation of the three.
   Liftosaur's Liftoscript validates the approach (program logic as data,
   not entities); Iron has no program engine at all — routines are static
   copies. Our runtime resolution also avoids Iron's duplicated
   routine-entity family entirely.
2. **Verification depth.** Neither comparator has anything like the 371-day
   headless year walk, the deterministic year audit, or golden-based visual
   regression (in flight). Iron's tests are thin; Liftosaur relies on unit
   tests around the script engine.
3. **Session self-containment (content).** Our `WorkoutSnapshot` +
   render-from-stored-data history detail is equal to or better than both.
4. **Modality breadth in one engine.** Both comparators are strength-only.
   Our single activity sequence spanning sets/tempo/steady with one row
   grammar has no analog in either.

## Findings — where their designs expose our gaps

### A. History is not immutable against engine/state changes (HIGH)
Liftosaur stores the prescription on the set row and the program-state diff
on the history entry. We compute targets and tri-state judgments at READ
time from history-before-date — so if the anchor moves (re-entry accept),
or SlotTargetEngine's rules evolve, **the judgments and adherence of past
weeks silently re-render differently**. The fix their design suggests:
- stamp the computed target onto `LoggedSet` at confirm time (one small
  field; judgments become stored facts, not recomputations);
- stamp `ProgramClock.Position` (macro/wave/week/test/deload, re-entry
  factor active) onto `WorkoutSession` at start. Adherence and Progress
  then read stored positions instead of re-deriving anchor math, and an
  anchor change stops rewriting the past.

### B. Two outcome types vs. the industry's one (MEDIUM — pending owner)
Both comparators store every outcome in ONE set type with optional fields
(Liftosaur even folds unilateral into `completedRepsLeft`). Supports the
pending `ExerciseEntry`/`LoggedSet` merge assessment: the split is ours
alone, and the agent's migration assessment (low-to-moderate cost, sequence
after the mobility unification) aligns with this evidence.

### C. Equipment is prose, not data (MEDIUM)
Iron's catalog carries a structured `equipment: [String]` per exercise; ours
encodes equipment in descriptions, zone notes, and one `isHomeCompatible`
flag. A small structured `equipment` field on `ExerciseOption` would let the
home lint verify against the Profile equipment list mechanically, power
future gym-profile ideas (the Fitbod differentiator), and de-prose the
Zone hints.

### D. Minor adoptables (LOW)
- Aliases per exercise (Iron) — future search/matching.
- Muscle tagging: deliberately NOT adopted — our movement-pattern taxonomy
  is the plan's own language and serves the same role better here.
- Warmup-set separation (Liftosaur `warmupSets[]`): our ramp-as-instructions
  is the better fit for this program — no change.

## Layering comparison
Iron's `WorkoutDataKit` mirrors our WorkoutCore/WorkoutFlow split — same
instinct, ours goes further (macOS-runnable flow layer, headless driver).
Liftosaur's engine/UI separation mirrors SlotTargetEngine/ProgramClock
purity. No structural changes recommended to our layering.

## Recommendations (for owner review — recorded in open-questions.md)
1. Adopt finding A (position stamping + target-at-confirm) — small, high
   value, protects history's meaning; natural to do WITH the persistence
   merge (B) as one storage-evolution task after the unification lands.
2. Decide B (single outcome type) with A as a package.
3. C (structured equipment) as a content-model improvement when convenient.

---

# Part II — UI & Interaction Audit (added at owner request)

*Same comparators. Ours assessed at the as-built state (design contract 01
rev 3 + shipped tabs). Numbers verified against source.*

## Navigation & information architecture

| | Iron | Liftosaur | Ours |
|---|---|---|---|
| Structure | 5 tabs (Feed/History/Workout/Exercises/Settings) | 5 tabs + ~45 root modals | 4 tabs (Home/Session/Progress/Program) + Profile push |
| Modal load | Sheets per flow | ~45 modals — the workout screen is one deep view | 2 sheets total (entry, settings) |
| Charts placement | Customizable pinned-chart feed | Dedicated Graphs tab w/ options | Question-led cards; charts exactly one tap deep |

**Verdict:** ours is the leanest and the most opinionated — justified by a
single-user program-first app. Liftosaur's modal count is what our unified
sheet deliberately avoids. Iron's pinned-charts feed is a power-user
feature we consciously replaced with the Four Questions; no change.

## The active workout screen

- **Iron:** navigation-heavy — exercise LIST → push per-exercise detail →
  slide-up set editor with drag-to-adjust "Dragger" controls + custom
  keypad; TimerBannerView pinned above every screen (rest always visible).
- **Liftosaur:** horizontal pager (one exercise per page) + thumbnail
  strip; floating rest pill; plates calculator inside the custom keyboard.
- **Ours:** the whole-session logbook rail (owner-ruled after comparing
  exactly these patterns) — everything visible, ✓ confirms computed
  targets, one editor sheet.

**Adoptable:** Iron's drag-to-adjust is clever but redundant against our
quick-steps; Liftosaur's in-keyboard plate calc ≈ our sheet plate hint.
**Kept deliberately:** vertical rail over pager (owner's whole-flow
ruling); rest as a rail row + Live Activity instead of a persistent
banner — the Dynamic Island now covers the pocketed-phone case better
than Iron's in-app banner.

## Feedback channels — the real gap

| Channel | Iron | Liftosaur | Ours |
|---|---|---|---|
| Voice | none | none | rich (phase coaching, measured budget) |
| Haptics | success haptic + Tink on set/workout completion | web-platform limited | **none — 0 call sites** |
| Sound FX | system Tink | audio at timer zero | voice only |
| Lock screen | none | none | Live Activity (island + lock) |

**Finding UI-1 (adopt):** we are voice-first but tactile-silent. In a loud
gym with headphones off, a ✓ tap, a round completion, and rest-zero give
no physical confirmation. Iron's pattern (`UINotificationFeedbackGenerator`
success + short sound) costs ~10 lines at three moments: set confirm,
round complete, rest end. SwiftUI `.sensoryFeedback` makes it declarative.

## Typography & accessibility

- **Iron:** semantic type styles everywhere (12+ `.headline`/`.body` sites,
  one custom size total) → free Dynamic Type scaling; system colors →
  free dark/light/high-contrast.
- **Ours:** the token system (deliberate, owner-approved dark design) uses
  **135 fixed-size `.system(size:)` call sites** → the app ignores the
  user's accessibility text size entirely.

**Finding UI-2 (adopt):** keep the tokens, make them scale — route token
fonts through `@ScaledMetric`/`UIFontMetrics` relative to their text
styles. Design stays identical at default size; large-text users stop
being locked out. (Forced dark stays — that's a design decision, not an
accessibility bug; VoiceOver labels were already addressed on controls.)

## System integration surface

- **Iron:** IronWidget + full Siri Intents target (start/cancel/end workout
  by voice) + watch app mirroring the session.
- **Liftosaur:** web/PWA — no OS surfaces.
- **Ours:** Live Activity + home widget + HR/haptic watch (phone owns audio) +
  Health bodyweight sync.

**Note (future, owner's call):** Siri/App Intents ("start today's
workout", "log body weight 150") would compose well with our zero-touch
philosophy — parked, not proposed as a task.

## Polish inventory (ours, honest)

- Empty states: consistently honest and directive (better than both).
- Animation: minimal by design; matches Iron's restraint; no confetti
  (owner taste, validated vs Liftosaur's 120-particle finish).
- iPad/landscape: none (fine — personal iPhone app; Iron's iPad support
  is dead weight for us).
- Monospaced digits: consistent (both comparators agree).
- Localization: none (personal app; Iron is locale-aware — irrelevant here).

## Consolidated recommendations

| # | What | Size | Status |
|---|---|---|---|
| A | Position stamping + target-at-confirm (history immutability) | S-M | **approved** → storage-evolution task |
| B | Single outcome type (merge ExerciseEntry/LoggedSet) | M-L | **approved**, packaged with A, after unification |
| C | Structured equipment field + mechanical home-lint | S | **approved** |
| UI-1 | Haptics at confirm/round/rest-zero | S | recommended |
| UI-2 | Dynamic Type scaling for token fonts | S-M | recommended |
| — | Siri/App Intents | M | parked (owner's call, someday) |

---

# Part III — Achievements and test-pyramid update (2026-07-11)

Achievements now live under `WorkoutFlow/Achievements`: pure live comparison
and rhythm reducers sit beside SwiftData-backed orchestration. Views render
`TrainingAchievement`, `CompletedWorkoutWins`, and `TrainingRhythmSummary`;
they do not decide whether a record happened. `SessionEngine` publishes only
event counters and the current live win, keeping haptics and animation out of
the persistence layer.

The test pyramid for this capability is intentionally weighted as follows:

1. **Pure unit tests:** comparison categories and multi-week rhythm semantics,
   including recovery weeks and an unfinished current week.
2. **Persistence integration tests:** personal-record queries and frozen-target
   attainment against an in-memory SwiftData container.
3. **Engine integration:** one driven session proves confirmation persists the
   set, emits one live win, and increments the set-feedback event.
4. **UI/build checks:** SwiftUI is kept declarative and thin; compilation plus
   device deployment cover framework integration. Pixel snapshots remain most
   valuable for stable layout primitives rather than duplicating domain rules.

This removes the prior inverted shape where record behavior was tested mostly
through full session walks and implemented inside a session-summary accessor.
