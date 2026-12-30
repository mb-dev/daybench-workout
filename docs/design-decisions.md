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

- **Entry rule**: a set is logged in two taps. The circle on the current set opens the number pad,
  which starts from the target; the ✓ key logs it. Tapping a number on the card opens the pad on
  that number. The pad has the values that count next to it: the last set, last time, the target.
  A calculator is behind one key. A logged set opens the same pad to correct it, also in history;
  there it can be removed, with an undo. An emptied number is never replaced by the old one: ✓ is
  off and a line says why. Nothing asks for a confirmation.
- **Rest rule**: nothing the athlete performs auto-starts. Rest is the one exception — it
  auto-runs (countdown + prescribed stretch + skip), because a strength day's between-round
  limbering stretch is structurally an `.exercise` activity rendered inline as the rest row
  ("the rest is the mobility work"). The running rest can be made longer (+30 s), shorter (−15 s)
  or skipped. A rest is never an exercise: it is never counted as done or skipped.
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
  same thing everywhere in the UI. The words are in "Words we use" below; how the engine calls
  something (wave, macrocycle, anchor, slot, station) never shows.
- **Today has one answer**: `ProgramLibrary.todayOffer` decides what today offers, for Home, the
  Session tab and the widget. It reads the log, never the calendar, for what was done: with nothing
  logged it offers the program's first workout on any day; on a later rest day it names the next
  workout, which can be started right away. A rest day the coach or the person chose stays one.
- **Permissions are asked where they are used**: alerts at the first rest, heart rate at "Add heart
  rate", body weight at the first "+ Log". Opening a screen never asks.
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
  gets the pre-start extras (recovery preference, Start). Choices are saved as they are made, and
  Back leaves; "Use the program's own exercises" undoes them. Upcoming-day rows push the dated `WorkoutDetailView`
  (`.upcomingWorkoutDay`), which dates its Configure push; started before its date, the workout
  keeps the exercises picked for that date. A
  customized day's row shows a small `slider.horizontal.3` marker and the configured exercises
  come through resolution itself, not a special render path.

## Color, buttons and words

These rules say what each token means; "Tokens only" below says where colors come from.
`WorkoutApp/DesignSystem/Theme.swift` holds the colors for the app, the widget, the Live Activity
and the Watch. `ContrastTests` checks them on every surface.

### A color has one meaning

| Color | Means | Never for |
|---|---|---|
| Ink | Text, and everything that can be tapped: links, switches, pickers, the selected tab | |
| Gold (`matched`) | Matched last time, or needs your attention | Links, switches, buttons, selection |
| Green (`beat`) | Done, connected, or better than last time | Decoration |
| Red (`missed`) | Missed, failed, or removes something | News, dates, "exercises change" |
| Strength `A98BE8`, cardio `5B93E8`, mobility `3FB0AC` | The category of an exercise or workout. Never the same hue as red, gold or green above | Buttons, status |

- Color is never the only sign. Pair it with a word or a symbol.
- Text has a contrast of at least 4.5 to 1 on the surface it sits on. `faint` text is `8A8F98`.
  Lines that only separate may be quieter.
- The outline of a button (`outline`) has a contrast of about 3 to 1: `6A6F78`.
- Every text style grows with the system text size. Nothing a person needs during a workout is
  smaller than 13 points.

### Button ranks

1. **Main**: filled ink, dark text, 50 points high, corner radius 12. At most one on a screen.
2. **Second**: outline `6A6F78`, ink text, same height and radius as the main button beside it.
3. **Quiet**: ink text only.
4. **Removes something**: red text, last on the screen, never beside the main button.

- Anything tappable is at least 44 by 44 points, even when the symbol is smaller.
- A button says what happens: "Save and finish", not "OK".
- A symbol without a word has a spoken name that says the action: "Swap exercise", not "Syncing".
- A disabled button has a line next to it that says what is missing.

### Settings pages

Settings, everything under it and Body weight are made of `Views/Settings/SettingsParts.swift` only.

- **Text**: title 28 bold; row title 16 medium `ink`; the state on the right 16 regular `dim`;
  everything small 13 `dim`; section names 13 semibold `dim`, sentence case. Nothing else.
- **Card**: `card` fill, 1 pt `edge` line, radius 14, 1 pt lines between rows. Page margin 16.
- **Row**: 50 high, 62 with a second line, a 22 pt symbol in `dim`. A chevron only when a page opens.
- **Space**: 20 above a section, 7 between its name and its card.
- **Never** a badge, a picker, a colored button or an explaining paragraph inside a card. A switch
  only where the row itself is on or off.
- **Color**: gold only for "2 need weights", green only for "Connected", red only for what
  disconnects or signs out.

### Words we use

| Use | Not |
|---|---|
| Week 3 | Macrocycle 1, Wave 1, M1 · W1 |
| 4 sets of 8–12 | 4 rounds, 4×8–12 · wave 1/4 |
| Exercises, numbered 1 to 5 | Giant Set, A1 to A5 |
| Circuit, round | only when exercises really take turns |
| Computer | Laptop, receiver, server |
| Connect, Connected, Disconnect | Pair, publish, export to laptop |
| First time | First exposure |
| Estimated max | e1RM |
| Test week, easier week | Deload, benchmark |
| lb, lb each | lbs, (LBS) |
| Settings | Profile, Export |

- Identifiers, scores, file names and addresses stay out of normal screens.
- A screen states only what the program or the log contains. A program without a rotation, a test
  week or a length shows none.
- A rest is never an exercise. It is not counted as done or as skipped.
- An empty card says what to do to fill it, or is not shown.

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

**App-wide entry grammar**: see the Entry rule above.

**Progress tab** (06, Concept A — CHOSEN): Strength card headline/sparkline → Strength detail;
each pattern mini (Hinge/Push/Pull/Squat) → that pattern's detail → contributing exercises →
`ExerciseHistoryView`. Easy cardio card headline → cardio detail, with weekly minutes and all rides. Mobility card: each benchmark chip → that
measurement's history; "Next test week" line (only with a program that has one) → Program tab. This week
card: each week dot → that day's `WorkoutDayDetailView`; skipped-exercises delta → skipped-work
list; headline → 4-week adherence view. Admin pills: Body weight → entry+trend sheet · Timing →
timing summary · All exercises → full list. Rule: the tab itself
renders zero charts — every chart is exactly one tap deep.

**Program tab** (07, Concept C — CHOSEN): Position card → wave-timeline detail screen. This-week
card: each day row → `WorkoutDetailView`; completed days keep the ✓; today highlighted. Changes
ahead card (only events the program defines): rows stay one-liners, the card never grows; the rotation row → the existing
`WorkoutDetailView` resolved for the new wave's first day (no bespoke rotation detail screen —
owner decision); easier-week and test-week rows navigate nowhere, their sub-line is the whole story. A program
without phases shows one line instead: how it moves on. ⚙ → start-date editor.

**Progress children** (08): Patterns → per-pattern detail; "Contributing exercises" →
`ExerciseHistoryView`; Rides → `WorkoutSessionDetailView`; measurement dots → the day. All of
these are existing screens, dark-restyle only, no structural change.

**Program children** (09): the program calendar is a week-by-week list with real dates and
per-week badges (not abstract wave blocks); there is no rotation-detail screen — the rotation
event row → `WorkoutDetailView` resolved for the new wave's first affected day; rotation diffs
are labeled by day of week (Mon/Wed/Fri/Tue/Thu/Sat), never program jargon.

**Support screens** (10): the ⋯ menu's contents are an explicit contract, nothing undocumented;
The Summary rows at the end of a workout reuse the tri-state grammar (no confetti); the exercise
page is the one place execution text, video, numbers, and notes meet; day detail surfaces skips
with their notes; Pattern pulse → Progress.

## Consistency checklist (tracker #35 — the coordinator's standing review rubric)

Root cause tracker #35 fixed: two design systems coexisted — a pre-redesign light grammar
(`CapsuleBadge`, `WorkoutCategory.color`, `.regularMaterial` cards, default nav chrome, system
tint) alongside the `Theme` token grammar. Both `CapsuleBadge` and `MaterialCard` are
deleted from the codebase (not deprecated, not kept for a "compat" path) so the light grammar
cannot silently reappear at a new call site. Check every new screen/PR against this list before
calling it done — it's the same list `scripts/wall-review.sh`'s output should be read against:

- **Tokens only.** Every color on screen traces to `Theme` (`bg`, `card`, `cardHi`, `edge`,
  `outline`, `ink`, `dim`, `faint`, `strength`/`cardio`/`mobility`, `beat`/`matched`/`missed`) or a
  wrapper built on it (`Card`, `Chip`, `.buttonStyle(.app(rank))`). No system colors, also not on
  the Watch.
- **One chip system.** `Chip` (hairline border, transparent fill, tinted text)
  is the only badge/chip component. `CapsuleBadge` (tinted-fill capsule) is deleted.
- **One card treatment.** `Card` (`.row`, `.tile`), based on `Theme.card`/`edge`. `MaterialCard` (`.regularMaterial`,
  system light/dark adaptive) is deleted — nothing renders a translucent system-material card
  anymore.
- **Global ink tint.** `.tint(Theme.ink)` is set once, at the app root
  (`WorkoutApp.swift`'s `WindowGroup`), so back chevrons, toggles, links, and alert buttons
  never default to system blue. Local `.tint(Theme.ink)` call sites that predate this
  (`HomeView`, `SessionStartViews`, `SessionCompleteView`, `SessionLogRows`,
  `SessionTimingSummary`) are redundant now but harmless; the watch target's
  `HeartRateBroadcastView` uses the same tokens for its status.
- **Header grammar, pushed screens.** A pushed screen starts with one left-aligned
  `ScreenHeader(title:)`; `.screenBar(title)` on its scroll view gives the page color, and puts the
  title in the bar once the header has scrolled away.
- **One sheet grammar.** Every `.sheet(...)` presentation shows a drag indicator
  (`.presentationDragIndicator(.visible)`) — added to all seven sheet call sites (workout/ride
  metadata editors, manual cardio entry, body-weight quick-log + editor, the station entry sheet).
- **Dark in one place.** The app looks the same whatever the phone is set to:
  `UIUserInterfaceStyle` in its Info.plist. No screen asks for a color scheme of its own.
  Widget and Live Activity follow the system, so they take every color from `Theme`.
- **List rows.** The gym screens are the only SwiftUI `List`s (`gymListStyle`); every other row is
  built from cards.
- **1-based round vocabulary** and **no name truncation at default size** — carried over from
  earlier passes (#22/#32); not touched by this task, still apply.
- **Sets and rounds.** A day that finishes one exercise before the next has no rounds on screen:
  "Set 2 of 4", and history groups the sets under the exercise. Only a real circuit shows "Round 2
  of 3" (`RoundDisplay`). Storage is the same for both (`WorkoutRound.roundNumber`). The workout's
  position counts sets of real work ("Set 5 of 16"), never rests.
- **The configure screen is the pre-start path** (`WorkoutConfigureView`). Every "start this
  workout" surface offers exactly Start and Configure (`WorkoutConfigureLinkButton`).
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
- **Dynamic Type.** Text uses `.sessionFont`/`.sessionMono` or a system text style; fixed sizes are
  for symbols only. Rows that no longer fit stack (`AdaptiveRow`) or wrap (`WrapRow`); words are
  never cut in the middle.

## Provenance

Migrated 2026-07-03 from `design/exploration/{01,04,06,07,08,09,10,index}.html` as part of
tracker #29 (the Design Wall). The HTML files are deleted from the working tree as of this
change — recoverable from git history (`git log --follow -- design/exploration`) if needed.
