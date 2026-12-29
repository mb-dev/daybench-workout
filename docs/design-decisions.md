# Design decisions (source of truth)

This file is the durable design record for the app. It replaces `design/exploration/*.html`
(migrated here, then deleted — git history preserves the originals). The **Design Wall**
(`DesignWall` scheme) is where new screens get explored and approved going forward; once the
owner approves a cell on the Wall, its rule (if any) lands here and its expected pixels get a
snapshot golden. See `docs/current-ux.md` for the three-stage process.

## Standing design rules

Each rule below is single-sourced here; the Wall's annotation cards quote it verbatim (see
`DesignWall/Wall/DesignRuleCard.swift`) and `WallHotspot` destinations point at the cell that
demonstrates it.

- **Entry rule** (three layers, every field, every context): Layer 1 is the row checkmark, which
  opens the full editor and requires every displayed numeric field before the set can be logged.
  Layer 2 is tapping a load/reps pill, which swaps it into inline ±quick-steps sized from the
  field's own step quantum (matches the steady-block watt steppers — one adjustment grammar
  app-wide). Layer 3 is long-press/the pencil, which opens the full editor sheet: big fields,
  keypad with a hop-to-reps key, plate hint for barbell totals, all five `LoggedSetIntent` tags,
  optional RPE, and a per-set note that lands on the logged set and echoes back on the row. The
  sheet is the only editing surface — rows never reflow to show inline text fields.
- **Rest rule**: nothing the athlete performs auto-starts. Rest is the one exception — it
  auto-runs (countdown + prescribed stretch + skip), because a strength day's between-round
  limbering stretch is structurally an `.exercise` activity rendered inline as the rest row
  ("the rest is the mobility work").
- **Measurement rule**: measurement fields (subjective 0–10/1–5 scales, anchored dots) have no
  inline entry in regular sessions — they're on-demand via the pencil sheet only. Test week is the
  one context that presents them directly, since benchmarks are measured there. Optional-pass
  rows (setRange beyond the minimum) render "optional", never "skipped", and are excluded from
  adherence/skip lists — passing an optional round is neutral, not a miss.
- **Navigation rule**: name-tap on any exercise/station row → the exercise page
  (`ExerciseHistoryView`), always, regardless of entry point (slot card, workout detail row,
  Progress's exercise list, a rest row's prescribed limbering stretch — one implementation).
  Tab-level rule: a tab's landing screen renders
  headlines/sparklines only — every chart or detail is exactly one tap deep (Progress); a
  rotation or wave-change event never gets its own detail screen — it routes to the existing
  `WorkoutDetailView` resolved at the new wave's first affected day (Program) — an existing
  screen showing the new program in its real context, not a bespoke diff view.
- **One-word-per-concept**: exercise, station, round, rest, block — the same noun means the
  same thing everywhere in the UI. Program-tab copy is plain words ("New exercises", "DB Bench
  is stuck", "Swap Early") — periodization jargon ("A1 anchor", "M4 emphasis") stays in the
  engine layer, never surfaces in copy.
- **No-auto-start**: covered by the Rest rule above — restated as its own card because it's the
  rule most tempting to break for "smoothness" (e.g. auto-starting a cooldown or the next
  station) and every regression to date has come from re-adding an auto-start.
- **Spec composes controls**: a tempo-bearing exercise placed in a strength slot renders load
  pill + phase chip — never a reps pill — with timer-complete semantics, because the row's
  controls are derived from the exercise spec alone. Category (strength/mobility/cardio) is
  reporting metadata, not a control-selection input: the identical `exerciseID` renders
  identically in a strength slot and a mobility circuit (`SlotTempoCompositionTests`,
  `ExerciseRowCrossContextHarness`).
- **Glyphs are SF Symbols, never emoji-presentation characters** (tracker #38): a raw ✓/✎/▶/✕/⋯
  in `Text` renders through `AppleColorEmoji` — wrong tracking under Dynamic Type, wrong tint
  (color emoji ignore `.foregroundStyle`), and a console warning. Every icon in the app and the
  Wall's own chrome is `Image(systemName:)` (checkmark, pencil, play.fill, xmark, ellipsis,
  stop.fill); an icon inlined mid-sentence composes via `Text(Image(systemName:)) + Text("...")`
  concatenation rather than a literal character, so a single `Text` still gets uniform
  tracking/color/line-limit.
- **Configured-day rule** (one occurrence, one date — tracker #41): configuring an upcoming day
  saves a `DayOverride`: per-slot picks only, keyed by the slot's pattern id, applied AFTER the
  rotation resolves that date. It never edits the program — changing "my Fridays" is a
  program-versioning fork (tracker #33), not an override. Overrides expire silently: past dates
  prune on read/save, and a pick the rotation has since outrun is skipped — an unconsumed plan
  never becomes history, and history/streaks still come only from sessions actually started.
  "Home" is configure-screen sugar: the bulk swap saves the same plain per-slot selections, never
  a persisted home mode. One screen serves the whole flow — `WorkoutConfigureView(date:)`: today
  gets the pre-start extras (recovery preference, Start); an upcoming date gets Save for that
  date plus Remove Customization. Upcoming-day rows push the dated `WorkoutDetailView`
  (`.upcomingWorkoutDay`), which drops Start for future days and dates its Configure push; a
  customized day's row shows a small `slider.horizontal.3` marker and the configured exercises
  come through resolution itself, not a special render path.

## The taxonomy — every field-combination state that exists

Audited from the catalog 2026-07-03 (49 strength options / 35 mobility specs, zero anomalies).
Migrated verbatim from `01-logbook-rail.html` rev 3 — this table is the contract: if the app and
this table disagree, one of them has a bug. Every row here is (or will be) one snapshot golden
(`WorkoutCoreSnapshotTests`), one `#Preview`, and one taxonomy-row comment in
`SlotTargetEngineTests`/`SlotTempoCompositionTests`.

| combination (catalog count) | row controls | reported as |
|---|---|---|
| reps × total load (×23) | load + reps pills, prefilled from computed target · ✓ confirms · tap value → editor sheet | `LoggedSet`; tri-state vs target; e1RM (RPE-corrected) feeds rolling best |
| reps/side × total (×7) | same + L/R pill pair; ✓ copies L→R by default | per-side sets; same scoring |
| reps × bodyweight (×6) | reps pill only — no load pill exists | reps logged; no load ever fabricated |
| reps × assistance+added (×4) | assist pill (added pill at test week); score chip "bw −20" | effective load = bw − assist + added; one continuous e1RM line; % of bodyweight single |
| reps × air (×2) · reps/side × air (×2) | air pill (±1 quick-steps in sheet), never mixed into lb totals | air-unit logbook, own progression |
| reps/side × bodyweight (×2) | L/R reps pills | per-side reps |
| sec × total (×1, carry) | load pill + stopwatch ▶/■ (injected clock) | load × elapsed seconds, tri-state vs target |
| sec × bodyweight (×1, hang) · sec/side × bw (×1) | stopwatch only; per-side variant runs one side per pass | seconds (per side) |
| tempo (all 35 mobility) | phase-timer chip: ▶ → autopilot through phases · reps · sides; pause = tap; live "rep N of M · side" | `ExerciseEntry` per rep/side; timing recorded; no measurement in regular sessions |
| tempo + alternating sides (×16) | autopilot alternates R/L per rep, announced | side attributed per entry |
| tempo + blocked sides (×3) | all reps one side then switch (setup-cost or sourced order) | side attributed correctly (block-aware) |
| tempo + tracksWeight (×8) | timer + load pill compose (loaded stretch) | weight persists to `LoggedSet` alongside entries |
| tempo + setRange (×7) | rows beyond min tagged optional; passing is neutral (never "skipped") | optional-pass excluded from adherence + skip lists |
| tempo + roundVariations (×1, calf) | this round's position in the title + announced ("Turned In") | variation implicit in round number |
| tempo + measurement (×30) | no inline entry in regular sessions — on-demand via ✎ sheet; test week presents it (anchored dots / value) | benchmark points: test week + on-demand only |
| steady blocks | ▶/pause · zone-colored live HR (amber below ↑ / green / red above ↓) · resist/cadence/watts steppers prefilled from last ride · HR previews while idle | `CardioSessionLog` readings; watts@HR130; paused time excluded |
| ramp (strength days) | "Round 1 · Ramp ~50%"/"Round 2 · Ramp ~75%" render as ordinary round rows in the session's one continuous round count (`RoundDisplay`, tracker #38/#40) — one row per station per pass, computed load prefilled in the pill (editable via the same sheet as any row), per-row ✓ | one `LoggedSet` per confirmed pass, `intent: .warmup`, in the deliberately out-of-band round 0 — excluded from e1RM/progression but real tonnage; a station with nothing computed (bodyweight/first exposure) logs nothing |
| rest | inline row, auto-runs (the only thing that does), countdown + prescribed stretch + skip | timing recorded incl. prescribed-vs-actual |
| test week (wk 12) | assisted stations swap to added-load rep-max singles (direction flips); anchors get rep-max prompts; day chip marks it | direct-effort targets; benchmarks measured here |

## Interaction contracts (migrated from the CHOSEN sections of 06–10 + index.html)

These are the source data for `WallHotspot` — each line below is one `region → destinationCellID`
entry in `DesignWall/Wall/WallHotspotData.swift`.

**App-wide entry grammar** (index.html): tap the row checkmark to enter and review every displayed
value before logging · tap a value for inline ±quick-steps · long-press opens the editor sheet
(keypad, intent, RPE, note).

**Progress tab** (06, Concept A — CHOSEN): Strength card headline/sparkline → Strength detail;
each pattern mini (Hinge/Push/Pull/Squat) → that pattern's detail → contributing exercises →
`ExerciseHistoryView`. Aerobic base card headline → cardio detail; "Z2 this wk" mini → weekly
minutes chart; "Rides" mini → ride history. Mobility card: each benchmark chip → that
measurement's history; "next official measure" line → Program tab test-week entry. Showing-up
card: each week dot → that day's `WorkoutDayDetailView`; skipped-exercises delta → skipped-work
list; headline → 4-week adherence view. Admin pills: Body weight → entry+trend sheet · Timing →
timing summary · Export → the owner's own computer · All exercises → full list. Rule: the tab itself
renders zero charts — every chart is exactly one tap deep.

**Program tab** (07, Concept C — CHOSEN): Position card → wave-timeline detail screen. This-week
card: each day row → `WorkoutDetailView`; completed days keep the ✓; today highlighted. Changes
ahead card: rows stay one-liners, the card never grows; the rotation row → the existing
`WorkoutDetailView` resolved for the new wave's first day (no bespoke rotation detail screen —
owner decision); deload/test rows navigate nowhere, their sub-line is the whole story. ⚙ →
start-date editor + strength-progression philosophy text.

**Progress children** (08): Patterns → per-pattern detail; "Contributing exercises" →
`ExerciseHistoryView`; Rides → `WorkoutSessionDetailView`; measurement dots → the day. All of
these are existing screens, dark-restyle only, no structural change.

**Program children** (09): the macrocycle screen is a week-by-week list with real dates and
per-week badges (not abstract wave blocks); there is no rotation-detail screen — the rotation
event row → `WorkoutDetailView` resolved for the new wave's first affected day; rotation diffs
are labeled by day of week (Mon/Wed/Fri/Tue/Thu/Sat), never program jargon.

**Support screens** (10): the ⋯ menu's contents are an explicit contract, nothing undocumented;
Session Complete's "logbook says" rows reuse the tri-state grammar (no confetti); the exercise
page is the one place execution text, video, numbers, and notes meet; day detail surfaces skips
with their notes; Pattern pulse → Progress.

## Consistency checklist (tracker #35 — the coordinator's standing review rubric)

Root cause tracker #35 fixed: two design systems coexisted — a pre-redesign light grammar
(`CapsuleBadge`, `WorkoutCategory.color`, `.regularMaterial` cards, default nav chrome, system
tint) alongside the `SessionTheme` token grammar. Both `CapsuleBadge` and `MaterialCard` are
deleted from the codebase (not deprecated, not kept for a "compat" path) so the light grammar
cannot silently reappear at a new call site. Check every new screen/PR against this list before
calling it done — it's the same list `scripts/wall-review.sh`'s output should be read against:

- **Tokens only.** Every color on screen traces to `SessionTheme` (`bg`, `card`, `cardHi`,
  `edge`, `ink`, `dim`, `faint`, `strength`/`cardio`/`mobility`, `beat`/`matched`/`missed`) or a
  semantic wrapper built on it (`SessionCard`, `ProgressCard`, `SessionChip`). No inline
  `Color.orange`/`.green`/`.accentColor` standing in for a category or status.
- **One chip system.** `SessionChip` (hairline border, transparent fill, tinted uppercase text)
  is the only badge/chip component. `CapsuleBadge` (tinted-fill capsule) is deleted.
- **One card treatment.** `SessionCard` (session/logbook surfaces) and `ProgressCard` (the
  lighter-padding Progress/Program/Profile sibling, `docs/design-decisions.md`'s "the mockup's
  `.card`") are both `SessionTheme.card`/`edge`-based. `MaterialCard` (`.regularMaterial`,
  system light/dark adaptive) is deleted — nothing renders a translucent system-material card
  anymore.
- **Global ink tint.** `.tint(SessionTheme.ink)` is set once, at the app root
  (`WorkoutApp.swift`'s `WindowGroup`), so back chevrons, toggles, links, and alert buttons
  never default to system blue. Local `.tint(SessionTheme.ink)` call sites that predate this
  (`HomeView`, `SessionStartViews`, `SessionCompleteView`, `SessionLogRows`,
  `ProgressExportTimingViews`) are redundant now but harmless; the watch target's
  `HeartRateBroadcastView` keeps its own state-driven red/green tint (broadcasting status, not
  chrome) and is unaffected by the app-target tint.
- **Header grammar, pushed screens.** Every pushed screen gets one left-aligned custom header
  (title + optional subtitle/chips in the content, `navigationTitle("")` so the back chevron
  survives with no centered system title) and a token background
  (`.background(SessionTheme.bg)` + `.preferredColorScheme(.dark)`). Done as of this pass:
  the exercise page (`ExerciseHistoryView` — title is the exercise name; `ExerciseInfoCard`'s
  in-card header no longer repeats it, just carries category/pattern chips) and Day detail
  (`WorkoutDayDetailView` — title is the date, e.g. "Friday, Jul 3"; was rendering on the
  default *light* system background entirely, not just a stray nav title). **Deferred**: a full
  sweep of the remaining pushed screens still using a centered `navigationTitle` — Progress
  children (`ProgressDetailScreens.swift`: Strength/Volume Balance/Loaded Duration/Aerobic
  Base/Showing Up/Timing/Export/Exercises, `ProgressPatternStrengthViews.swift`'s per-pattern
  screen), workout detail (`WorkoutDetailView`, `WorkoutConfigureView`), session/ride detail
  (`ProgressSessionViews.swift`'s `WorkoutSessionDetailView`/`CardioSessionLogDetailView`),
  `WaveTimelineDetailView`, and the Session Complete hero (currently "`{Day} done`"; the brief's
  target "eyebrow SQUAT DAY · ZONE A+B + title 'Done'" needs a decision on where "Zone A+B" data
  comes from — not modeled today — before it's implemented, not a mechanical rename).
- **One sheet grammar.** Every `.sheet(...)` presentation shows a drag indicator
  (`.presentationDragIndicator(.visible)`) — added to all seven sheet call sites (workout/ride
  metadata editors, manual cardio entry, Program Settings from both Profile and Program tab,
  body-weight quick-log + editor, the station entry sheet). Program Settings already used
  `SessionTheme.bg` + `.preferredColorScheme(.dark)`; the others should be checked for the same
  background/color-scheme consistency in a follow-up pass.
- **List rows.** N/A today — the app has no SwiftUI `List` anywhere; every row is a hand-built
  `HStack`/`VStack`, so there's no system-default row inset/chevron grammar to migrate.
- **1-based round vocabulary** and **no name truncation at default size** — carried over from
  earlier passes (#22/#32); not touched by this task, still apply.
- **One continuous round count** (`RoundDisplay`, tracker #40). Storage never changed: the
  ramp's two warm-up passes still persist as out-of-band round 0, and work rounds are still
  1-based (`WorkoutRound.roundNumber`). What changed is display only, and only in
  `RoundDisplay` — every surface that renders a round position calls into it rather than
  formatting a round number itself: the ramp's ~50% pass is "Round 1", its ~75% pass is
  "Round 2", and work rounds continue "Round 3"… "Round N+2" for an N-round giant set. Applies
  to the live rail's round labels and header position chip ("Round N of total"), past-session
  detail (`WorkoutSessionDetailView`'s ramp/rounds sections), and set-history cards ("R1"/"R2"
  for a round-0 set, keyed off that set's own `rampPass` tag since both passes share round 0;
  "R3"… for work rounds). Workout-detail structure text ("2 ramp rounds + 4 work rounds",
  `WorkoutDetailView.giantSetSubtitle`) is unchanged — it describes the day's shape, not a
  position in it.
- **The configure screen is the pre-start path** (`WorkoutConfigureView`, tracker #40). Every
  "start today's/this workout" surface — the Home and Session tabs' Today cards,
  `WorkoutDetailView` — offers exactly Start + Configure (`WorkoutConfigureLinkButton`, one
  shared component so the label/destination/visibility gate can't drift between call sites);
  the Home tab's separate "Home version" button, which swapped every home-compatible slot and
  started directly, bypassing the per-slot picker entirely, is deleted. Home variants are
  per-slot options (`ExerciseOption.isHomeCompatible`, tagged "home" in the option list) reached
  the same way any other option swap is, plus a one-tap "Use Home Variants" bulk action inside
  the configure screen for swapping every home-compatible slot at once — the one-tap
  convenience survives, just inside the screen it used to bypass. Configuration is local to
  `WorkoutConfigureView`'s own `@State` copy and only ever passed to `WorkoutStartButton` for
  that one start (already true pre-#40; unchanged). `WorkoutSlotOptionsCard`/
  `WorkoutConfigureView` swept to the token grammar in the same pass (`SessionCard`/
  `SessionChip`/`sessionFont`/`SessionTheme` colors replacing `.regularMaterial`,
  `Color.secondary`, and bare `.font(.headline)`/`.caption`) — it predated the chrome migration
  and was the last configuration surface still on the old grammar.
- **DesignWall runs as a native Mac app** (tracker #42). `SUPPORTS_MACCATALYST` is set on the
  `DesignWall` target only (`project.yml`) — never on `WorkoutApp`/`WorkoutWidgets`/
  `WorkoutWatchApp`, which have HealthKit/widget/watch entitlements Catalyst has no
  reason to reconcile. The prior attempt fought `RootView.swift`: `DesignWall` shares the whole
  `Views` folder with the real app, `RootView` is the app's tab-hosting entry point (never used
  by `DesignWall`'s own entry, `DesignWallApp` → `DesignWallRootView`), and it pulled in
  Catalyst-incompatible app-only wiring. Fixed at the root rather than platform-gated: the four
  tabs' shared type moved out of `RootView` into its own file (`Views/AppTab.swift`, so every
  other screen's `@Binding var selectedTab: AppTab` still resolves), and `RootView.swift` itself
  is excluded from `DesignWall`'s sources entirely (`project.yml`'s `excludes:`) rather than
  wrapped in `#if !targetEnvironment(macCatalyst)` — it has no reason to compile into the Wall
  at all, on any platform. One additional guard was genuinely needed:
  `HeartRateMirroringCoordinator.sendStopSignal()` calls `HKWorkoutSession
  .sendToRemoteWorkoutSession`, unavailable under Catalyst (no paired watch/phone to mirror
  to) — guarded with `#if !targetEnvironment(macCatalyst)`, alongside the two pre-existing
  guards (`SessionLiveActivityAttributes.swift`, `LiveActivityCoordinator.swift`), which are
  untouched. The tempo bench's real `AVSpeechSynthesizer` cells compile and run under Catalyst
  unmodified — `AVAudioSession`/`AVSpeechSynthesizer` are both available there, unlike plain
  macOS. `scripts/wall.sh --mac` builds the Catalyst variant, copies `DesignWall.app` to
  `~/Desktop`, and opens it — verified end to end: the built app is signed with the project's
  real development team (not ad hoc), launches as an ordinary resizable Mac window titled
  "Design Wall" from both `open` and a Desktop copy, and stays running (screenshots on file,
  paths below). Deeper interactive verification (scrolling to the tempo bench and confirming
  audible speech) needs a sighted/audible pass this environment can't script — noted as a
  limitation, not asserted as done.
- **Dynamic Type.** `SessionTheme.scaledFont`/`sessionFont` cover the Session surfaces (#32).
  **Deferred**: the ~60 remaining fixed `.system(size:)` call sites across
  Program/Progress/Profile (visible in this pass's `grep -rn '.font(.system(size:'` — not
  re-swept here; needs its own task to keep this one's diff reviewable).

## Provenance

Migrated 2026-07-03 from `design/exploration/{01,04,06,07,08,09,10,index}.html` as part of
tracker #29 (the Design Wall). The HTML files are deleted from the working tree as of this
change — recoverable from git history (`git log --follow -- design/exploration`) if needed.
