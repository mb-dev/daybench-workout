# UX Audit — Current App vs. the Field

*Author: Claude (coordinator) · 2026-07-02 · Inputs: `docs/current-ux.md` (as-committed at 6b15332), the eight competitor analyses in a private research folder (Strong, Hevy, Liftosaur, Fitbod, HeavySet, Intensity, Iron, Liftoff), and the training-plan doc.*

## Verdict in one paragraph

The app's **structure** is right and, in places, ahead of the field: it is a program-first app in the mold of Intensity (prescription drives the session, not a routine builder), with first-class giant sets (only HeavySet treats those as first-class), genuine mobility training with measurements (no competitor has this at all), and a deterministic program engine no competitor can match. The **in-gym logging loop is where it lags** — the single most-polished surface in every successful competitor is the seconds-level cost of logging a set, and ours is an enter-then-confirm flow at exactly the place where a 30-minute session with 60–75s rests can least afford taps. Most of the recommendations below are one theme: *we already compute what the user should do next — put that knowledge into the fingers' path.*

## What the comparison validates (keep, don't touch)

| Ours | Field validation |
|---|---|
| Program-first: today's session is served, not assembled | Intensity's defining pattern ("Diary shows the program's session; goal vs actual"); Fitbod's "workout is already built" model. We're *more* deterministic than both. |
| Giant sets as the native session structure | Only HeavySet treats 3+-exercise groups as first-class; Strong/Hevy bolt supersets onto flat lists. Our guided stepper (round → rest → round) *enforces* the structure others merely display. |
| Pattern-level progress (e1RM by movement pattern, continuous across rotations) | Liftoff's "body graph" is the field's motivation-without-gamification insight; your own notes call pattern-level feedback "the useful part." We already have it. |
| Mobility with tempo timers + measurements | No competitor has anything here. HeavySet's tempo metronome is the closest thing — it validates the mechanic. This is a genuine moat. |
| No onboarding, no paywall, no social, no XP | Liftoff's long onboarding is documented as its friction risk; Hevy's social feed is a brand choice we don't need. Non-goals, affirmed. |
| Quiet PR treatment (highlight, no confetti) | Strong's restraint is the benchmark; matches our tone. |

## Gap analysis — the core loops

### 1. Logging a set (the gap that matters most)

**Field:** Strong pre-fills every row from last session — one ✓ if repeating. HeavySet goes further: *Smart Values* predict weight+reps, so the primary action is a **single tap to confirm**, typing only to override. Liftosaur highlights the next set and puts a plate calculator inside the keyboard. Iron auto-selects the first uncompleted set and plays haptic+sound on completion.

**Ours:** `ExerciseSlotCard` shows rep guidance and "Last same" as *text*, but the load/reps fields start empty and completion requires logged effort plus a toggle — per slot, five slots per round, four rounds. That's the most taps-per-set of any app in this comparison, inside the format with the least rest time.

**The kicker:** HeavySet has to *predict* its Smart Values. We don't — the program **computes the target** (double progression: beat last exposure's reps at this load, else add load; re-entry factor applied when active). We can do one-tap logging with the *prescription*, not a guess:

> Each slot arrives pre-filled with the computed target (load × reps). Did what it said → one tap ✓. Did something else → edit the field that differs, then ✓. RPE optional, never blocking.

### 1b. Seeing the whole workout (owner finding)

**Field:** Strong, Hevy, Intensity, and Iron all render the session as one scrollable sheet — every exercise with its set rows and input fields visible at once; Hevy adds smart auto-scroll to the next exercise in a superset. The user always sees the whole flow and can input actuals anywhere.

**Ours:** the session screen is a wizard — a list summary at top, then *one exercise/step at a time* below. The guided stepper is right for enforcing giant-set structure, but visibility-gating is not: you can't see the whole round at a glance, can't glance ahead, can't fix a value on a slot you already passed without navigating.

> Restructure the active session as a whole-flow scrollable view: all stations/exercises visible with their input rows, the current step highlighted and auto-scrolled (Hevy's pattern), rest/timer state shown inline. Guidance stays; gating goes.

### 1c. Steady-block actuals — regression from the cardio unification (owner finding)

The deleted phone cardio flow had a controls card with **Resistance / Cadence / Watts** stepper groups (−5 / −1 / +1 / +5 buttons) for logging actuals mid-ride. `SteadyStepView` (task #12) kept the countdown, target badge, and HR — and lost those inputs entirely. This breaks more than convenience: `CardioSessionLog.wattsAtHeartRate` is the plan's aerobic progression metric (**watts @ HR 130**), and without watts input the Sunday ride can no longer feed it.

> Restore the three stepper groups in `SteadyStepView`, persist the samples into `CardioSessionLog` so watts@HR analytics work again, and surface watts in the year audit's ride lines.

### 2. Knowing the target (prescription vs. actual)

**Field:** Intensity's set row is `Goal (prescribed w×r) | actual inputs | ✓` — the paper-log model. Liftosaur colors each completed row green/yellow/red against target.

**Ours:** the target exists conceptually ("beat the logbook") and even drives the stall detector — but the UI shows rep-range text and a previous-result string, never *the number to beat*. The re-entry reduction is a text suffix ("(re-entry)") that gap #8 already flagged as missable.

> Show the target as a first-class element per slot ("Beat: 135 lb × 8"), color the logged result against it (beat / matched / missed — Liftosaur's tri-state), and render the re-entry-reduced target as a distinct visual state, not a suffix. This is the same rule the stall detector uses — the user should see what the app is judging.

### 3. The rest period

**Field:** universal pattern — timer auto-starts on set completion, stays visible as a compact pill/banner, fires sound + notification, and (Hevy, Intensity, Strong) lives on the lock screen via Live Activity / Dynamic Island. Strong's watch shows next set's weight.

**Ours:** rest is a full-screen step with a ring — structurally *better* for giant sets (the stepper owns the flow) — but the phone pocketed during a 60–75s rest is silent: no Live Activity, no lock-screen countdown, and the plan's **prescribed rest-period limbering stretch** (Mon wall-pec / Wed 90-90 / Fri overhead-lat — it's in `WorkoutTemplate.notes`) is not surfaced in `RestStepView` at all. A coach prescription that never reaches the athlete's eyes at the moment it applies is a dead letter.

> Add: Live Activity with rest countdown + next station; haptic/sound at zero; the day's prescribed stretch displayed inside the rest step (it IS the rest-period programming).

### 4. Starting today's session

**Field:** every competitor's primary tab answers "train now" in ≤1 tap: Fitbod's workout is pre-built, Liftosaur's FAB resumes/starts next day, Intensity's Diary *is* the session.

**Ours:** Home does this well — but the Session tab cold (gap #7) shows "Choose a Workout" over a nearly-empty library (only the ride remains a static template). A user landing there hits a dead end that no competitor has.

> Session tab (not started) should present **today's resolved workout** with a Start button — same `ProgramLibrary.workout(on:)` call Home uses — with the rest of the week beneath. The picker becomes a secondary "train something else" path.

### 5. Warm-up and load tools

**Field:** warm-up calculators (Hevy, Intensity — Intensity's inserts the sets into the Diary) and plate calculators (Strong, Hevy, Liftosaur-in-keyboard, HeavySet, Intensity) are table stakes for barbell work.

**Ours:** ramp rounds are a note-style spec ("~50%/75%") — the user does mental math on the one day (Mon/Fri barbell anchors) they're under time pressure at Zone A. And plate math is literally one of the plan's stated constraints (minimize plate-loading).

> Compute the two ramp rounds' actual loads from today's working targets and show them; add a small plate calculator for the barbell slots (bar + available plates → per-side loading).

### 6. Progress, adherence, and the skip question

**Field:** Hevy's consistency/streak surfaces and Intensity's year heatmap are the non-gamified adherence patterns worth having. Editing a past session (Strong, Fitbod, Iron all support it) is table stakes — our "…" menu resisted automation in validation (gap #5) and needs a manual check.

**Ours:** WeekStreak counts sessions but never shows *plan vs. done* (7 planned slots/week is the plan's whole identity). And per the owner's call: **skipped prescribed work must be visible as skipped** — today a skipped exercise exists in session timing but vanishes from every aggregate view.

> Add plan-vs-done to the week strip (7 dots: done / skipped-through / missed / upcoming); show skip counts in the mobility breakdown ("Hip stretch: 6 done · 2 skipped this month"); verify/fix past-session editing.

### 7. Test week (unique to us, currently a dead end)

The test-week card counts down to week 12 but recording results is explicitly deferred. Intensity's "Goals pinned into the Diary" is the relevant analog. Week 12 arrives ~2.5 months after the anchor — the flow (record bodyweight chin/dip singles, rep-max checks, the 5 mobility benchmarks; compare to last quarter) should exist before the countdown hits zero.

## Prioritized recommendations

**P0 — regression fix:**
0. Restore steady-block actuals input (Resistance/Cadence/Watts steppers, −5/−1/+1/+5) feeding CardioSessionLog so watts@HR130 tracking works again.

**P1 — the in-gym minute (the product's core promise):**
1. Whole-flow session layout: every station/exercise and its inputs visible in one scrollable view, current step highlighted + auto-scrolled; guidance without visibility-gating.
2. Target-confirm logging: pre-filled computed targets, one-tap ✓ per slot (HeavySet's pattern, powered by our prescription instead of prediction).
3. Session tab serves today's workout directly (kill the empty-picker dead end).
4. Target-to-beat as a first-class UI element with tri-state result coloring; re-entry targets visually distinct.

**P2 — between sets:**
4. Live Activity: rest countdown + next station on lock screen/Dynamic Island; haptic at zero. Extend to steady blocks (ride countdown + HR).
5. Prescribed rest-period stretch rendered inside the rest step.
6. Ramp-round load computation + plate calculator on barbell slots.

**P3 — visibility & rhythm:**
7. Plan-vs-done week strip; skips visible as skipped everywhere outcomes are aggregated.
8. Test-week recording flow (due before week 12).
9. Past-session editing verified/fixed (gap #5).
10. Home-screen widget: today's workout + week adherence (Hevy/Intensity precedent).

**Non-goals, reaffirmed by the comparison:** social feed, AI generation, gamification/XP/ranks, routine-builder UI, exercise-library-as-destination, watch logging.

## Notes on method

Competitor material is of mixed provenance (Liftosaur and Iron from source code; Strong/Hevy/Fitbod/HeavySet/Intensity/Liftoff from public listings and reviews — no live captures yet, per `capture-workflow.md`). Where a claim mattered to a recommendation, it's a pattern confirmed across several apps, not a single-source detail.
