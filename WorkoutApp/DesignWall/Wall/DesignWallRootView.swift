import SwiftUI
import SwiftData
import WorkoutCore
import WorkoutFlow

/// One entry in the Wall's section list — title/subtitle chrome plus the
/// section's content. Built once per render pass by `sectionEntries()` and
/// consumed two ways: the interactive scroll (`body`) renders `content`
/// directly, and `WallCaptureCoordinator` renders each one independently
/// (plus one stitched composite) to PNG when `WALL_CAPTURE` is set — the
/// SAME array, so a capture can never drift from what's actually on
/// screen.
struct WallSectionEntry: Identifiable {
    let id: String
    let title: String
    let subtitle: String
    let content: AnyView
    /// True when `content` already renders its own title/subtitle chrome
    /// (every entry built through `wallSection(...)`, whose `content` is a
    /// `WallSection` — that view draws the header itself). `sectionEntries()`
    /// also builds a few entries with bare content and no baked-in header
    /// (`ruleEntry`, the tempo bench) — for those this is false, and
    /// `WallCaptureCoordinator` must draw the title/subtitle itself since
    /// nothing else will. Getting this wrong in either direction either
    /// drops the header entirely or draws it twice — once flat from the
    /// capture path, once indented from `WallSection`'s own padding.
    var includesOwnHeaderChrome: Bool = false
    /// False for the tempo bench: reproducibly renders blank through
    /// `WallCaptureCoordinator`'s offscreen `UIHostingController` +
    /// `drawHierarchy` snapshot path (a real timing/interaction issue
    /// between the bench's dozen live `AVSpeechSynthesizer`-backed cells
    /// and that offscreen host — root-caused as "renders before the
    /// hosting pass settles," not chased further within this task's
    /// budget) while rendering correctly in the actual interactive Wall.
    /// `WallCaptureCoordinator.capture` skips any entry with this false
    /// rather than emit a silently-blank PNG; the bench's real pixel
    /// coverage comes from `DesignWallTests`' per-shape snapshots
    /// instead, which render each cell in isolation through the normal
    /// XCTest hosting path (unaffected by this offscreen-capture quirk).
    var capturable: Bool = true
}

/// The Wall itself: one giant sectioned `ScrollView` rendering every
/// screen of the app at 393pt width with deterministic fixture data.
/// Replaces `design/exploration/*.html` as the exploration medium and
/// `RootView`'s retired `SCREENSHOT_CHILD_ROUTE` hook as the evidence-pass
/// mechanism — `sectionEntries()` IS the table of contents that hook's
/// routes used to be.
struct DesignWallRootView: View {
    @Environment(\.modelContext) private var modelContext
    @Query(sort: \LoggedSet.date) private var loggedSets: [LoggedSet]
    @Query(sort: \CardioSessionLog.date) private var cardioLogs: [CardioSessionLog]
    @Query(sort: \WorkoutSession.date, order: .reverse) private var workoutSessions: [WorkoutSession]
    @Query(sort: \BodyWeightEntry.date, order: .reverse) private var bodyWeightEntries: [BodyWeightEntry]

    @State private var flashHighlightedCellID: WallCellID?
    /// Set by `wallNavigate` when a route has no cell mapped below —
    /// shown as a transient banner (same 1.2s-then-clear rhythm as the
    /// flash highlight) instead of silently doing nothing, so a routed
    /// control that doesn't resolve on the Wall is an honest, visible gap
    /// rather than a dead tap.
    @State private var unmappedRouteBanner: String?
    @State private var throwawayTab: AppTab = .home
    private let programStore = ProgramProgressStore.shared
    /// In-memory, not `.shared`: poking the configure cell's picker on
    /// the Wall must never save a real override onto a real upcoming day.
    /// Pre-seeded with a customization on today so the week-list cell
    /// renders the configured-day marker state.
    private let wallDayOverrides: WorkoutOccurrenceOverrideStore = {
        let store = WorkoutOccurrenceOverrideStore(backing: InMemoryWorkoutOccurrenceOverrideBacking())
        store.save(WorkoutOccurrenceOverride(slotSelections: ["fri-a1": "kb-romanian-deadlift"]), for: .now)
        return store
    }()

    #if targetEnvironment(macCatalyst)
    // Click-drag panning: Catalyst has no scroll-wheel-only limitation on
    // touch devices, but the native Mac window (`wall.sh --mac`) only
    // scrolls via scroll-wheel/trackpad gesture — click-dragging the
    // canvas does nothing there, unlike a design tool. `scrollPosition`
    // is driven programmatically from a `DragGesture`'s translation;
    // `currentScrollOffset` mirrors the ScrollView's real content offset
    // (via `onScrollGeometryChange`) so a drag's target point is computed
    // relative to where the scroll actually was, not a stale cache.
    @State private var scrollPosition = ScrollPosition()
    @State private var currentScrollOffset: CGPoint = .zero
    @State private var isPanning = false
    @State private var panDragStartOffset: CGPoint = .zero
    #endif

    // Fixture VMs, built once and cached in @State — mirrors the caching
    // `ScreenshotChildHarness` used to need (a `@Query` re-evaluation of
    // `body`, triggered by the fixture's own inserts, must reuse the same
    // VM rather than driving a second session on top of the first).
    @State private var homeSessionVM = SessionEngine(announcer: SilentAnnouncer())
    @State private var idleSessionVM = SessionEngine(announcer: SilentAnnouncer())
    @State private var completedSessionVM: SessionEngine?
    @State private var midStrengthVM: SessionEngine?
    @State private var midCircuitVM: SessionEngine?
    @State private var midRideVM: SessionEngine?
    @State private var testWeekVM: SessionEngine?
    @State private var didSeedFixtures = false

    /// Set by `DesignWallApp` when `WALL_CAPTURE` is present at launch —
    /// routes `body` to a minimal, invisible capture-only tree instead of
    /// the full interactive scroll. Discovered the hard way while
    /// gathering evidence for this task: putting the ENTIRE live Wall on
    /// screen (every production screen simultaneously, 12 real
    /// `AVSpeechSynthesizer`s in the tempo bench, etc.) and *then*
    /// separately re-rendering sections offscreen via `ImageRenderer`
    /// left two expensive view trees fighting for the main thread — the
    /// interactive tree never stopped laying out/re-rendering long enough
    /// for the capture pass to make progress, reading as a hang. A
    /// capture run has no reason to show the interactive tree at all.
    var captureOnly: Bool = false
    /// The same container `DesignWallApp` attaches via `.modelContainer(_:)`
    /// — handed in explicitly too, since `WallCaptureCoordinator`'s
    /// offscreen `UIHostingController` has no other way to see it (see
    /// that type's own doc comment).
    var modelContainer: ModelContainer

    /// Vertical-only on iPhone/iPad (columns adapt to width, so there's
    /// normally nothing to overflow horizontally); on Catalyst the window
    /// can be narrower than one cell (393pt + padding), so horizontal
    /// scrolling — and the pan gesture below driving it — is enabled
    /// there too.
    private var scrollAxes: Axis.Set {
        #if targetEnvironment(macCatalyst)
        [.horizontal, .vertical]
        #else
        [.vertical]
        #endif
    }

    var body: some View {
        if captureOnly {
            Color.clear
                .onAppear { seedFixturesIfNeeded(); runCaptureIfRequested() }
        } else {
            ScrollViewReader { proxy in
                ScrollView(scrollAxes) {
                    // `LazyVStack`, not `VStack` — the interactive Wall
                    // mounts every screen in the app (real ViewModels,
                    // 12 real `AVSpeechSynthesizer`s in the tempo bench)
                    // simultaneously by design; a plain `VStack` forced
                    // ALL of that to build at launch before the first
                    // frame, which measured minutes to first paint on
                    // this task's simulator. `LazyVStack` defers each
                    // section until it's about to scroll into view, so
                    // launch cost is roughly "one section," not "every
                    // screen the app has."
                    LazyVStack(alignment: .leading, spacing: 8) {
                        header
                        ForEach(sectionEntries()) { entry in
                            entry.content
                        }
                        .padding(.bottom, 40)
                    }
                    .padding(.vertical, 20)
                }
                .background(Theme.frame.ignoresSafeArea())
                .preferredColorScheme(.dark)
                #if targetEnvironment(macCatalyst)
                .scrollPosition($scrollPosition)
                .onScrollGeometryChange(for: CGPoint.self) { geometry in
                    geometry.contentOffset
                } action: { _, newOffset in
                    currentScrollOffset = newOffset
                }
                .simultaneousGesture(panGesture)
                #endif
                .onChange(of: flashHighlightedCellID) { _, newValue in
                    guard let newValue else { return }
                    withAnimation { proxy.scrollTo(newValue, anchor: .center) }
                    // The debug-forced highlight (below) skips the
                    // auto-clear entirely — it's for grabbing a still
                    // screenshot of the flash state, which a real tap
                    // only holds for 1.2s.
                    guard ProcessInfo.processInfo.environment["WALL_FORCE_HIGHLIGHT"] == nil else { return }
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
                        if flashHighlightedCellID == newValue { flashHighlightedCellID = nil }
                    }
                }
                .overlay(alignment: .top) {
                    if let unmappedRouteBanner {
                        Text(unmappedRouteBanner)
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(Color.black)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                            .background(Theme.beat, in: Capsule())
                            .padding(.top, 12)
                            .transition(.move(edge: .top).combined(with: .opacity))
                    }
                }
                .animation(.easeOut(duration: 0.2), value: unmappedRouteBanner)
            }
            .environment(\.navigate, NavigateAction { route in wallNavigate(route) })
            .onAppear {
                seedFixturesIfNeeded()
                // Evidence-gathering hook: a hotspot tap's
                // scroll-to + flash-highlight is normally driven by real
                // UI interaction, which this environment has no
                // automation for (no idb / accessibility driver
                // available). `WALL_FORCE_HIGHLIGHT=<cellID>` reproduces
                // the identical `flashHighlightedCellID` state change a
                // tap would cause, so a screenshot after launch shows the
                // real highlight/scroll behavior deterministically.
                if let forcedID = ProcessInfo.processInfo.environment["WALL_FORCE_HIGHLIGHT"] {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
                        flashHighlightedCellID = forcedID
                    }
                }
            }
        }
    }

    /// The Wall's own meaning of "navigate": a routed control (the same
    /// `ExerciseDetailLink`/`WorkoutDetailLink`/`WorkoutConfigureLinkButton`/
    /// `Button { navigate(...) }` call sites the real app uses) never
    /// pushes here — it scrolls to and flashes the cell that best
    /// demonstrates the destination, or banners honestly when nothing on
    /// the Wall does yet. This intercepts before any `NavigationStack`
    /// ever sees the route, so `AppRoute`'s `RouteDestinationView` (which
    /// assumes a live `SessionEngine`/`AppNavigator`, neither wired
    /// here) is never reached.
    private func wallNavigate(_ route: AppRoute) {
        guard let cellID = wallCellID(for: route) else {
            unmappedRouteBanner = "not on the wall: \(route)"
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) {
                unmappedRouteBanner = nil
            }
            return
        }
        flashHighlightedCellID = cellID
    }

    /// Explicit route → cell map, not exhaustive by construction (routes
    /// with no Wall stand-in fall through to `nil`, which `wallNavigate`
    /// turns into the honest "not on the wall" banner rather than a wrong
    /// or approximate destination).
    private func wallCellID(for route: AppRoute) -> WallCellID? {
        switch route {
        case .tab(.home): "home"
        case .tab(.session): "session-idle"
        case .tab(.progress): "progress-tab"
        case .tab(.program): "program-tab"
        case .exerciseHistory: "exercise-detail"
        case .workoutConfigure: "program-workout-configure"
        case .workoutSessionDetail: "past-session-detail"
        case .patternDetail: "progress-pattern-detail"
        case .workoutDayDetail: "day-detail"
        case .strengthDetail: "progress-strength-detail"
        case .cardioDetail: "progress-cardio-detail"
        case .showingUpDetail: "progress-showingup-detail"
        case .settings: "settings"
        case .programSettings: "settings-program"
        case .computerSettings: "settings-computer"
        case .healthSettings: "settings-health"
        case .bodyWeight: "body-weight"
        case .waveTimeline: "program-week-list"
        // No Wall cell renders these yet — `WorkoutDetailView` (a rotation
        // event's push target, id-reached or as a dated upcoming day), a
        // standalone cardio-log detail, or the Progress "More"/admin-row
        // destinations (volume balance, loaded duration, timing,
        // all-exercises). Each is a real, reachable screen in the app;
        // none has its own Wall fixture cell today.
        case .workoutDetail, .upcomingWorkoutDay, .cardioSessionLogDetail, .volumeBalanceDetail,
             .loadedDurationDetail, .timingDetail, .allExercisesDetail, .gym,
             .weightSettings, .computerAddress, .githubSettings, .privacySettings, .helpSettings:
            nil
        }
    }

    /// Coordinator addition: full-wall capture on demand. Fires once
    /// fixtures are seeded and the view has had a beat to lay out; writes
    /// PNGs to `WALL_CAPTURE`'s directory, then exits — this is a headless
    /// evidence pass, not an interactive run, and (per `captureOnly`
    /// above) never shares the screen with the full interactive Wall.
    private func runCaptureIfRequested() {
        guard let captureDir = ProcessInfo.processInfo.environment["WALL_CAPTURE"] else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
            var entries = sectionEntries().filter(\.capturable)
            if let limitString = ProcessInfo.processInfo.environment["WALL_CAPTURE_LIMIT"], let limit = Int(limitString) {
                entries = Array(entries.prefix(limit))
            }
            if let onlyID = ProcessInfo.processInfo.environment["WALL_CAPTURE_ONLY"] {
                entries = entries.filter { $0.id == onlyID }
            }
            WallCaptureCoordinator.capture(entries, toDirectory: captureDir, modelContainer: modelContainer)
            exit(0)
        }
    }

    #if targetEnvironment(macCatalyst)
    /// A `minimumDistance` of 10pt lets a plain click on a hotspot button
    /// or a tempo-bench control resolve as a tap before this ever
    /// recognizes — `.simultaneousGesture` (not `.gesture`) so it never
    /// preempts those controls' own gesture recognizers, only rides
    /// alongside them. `.global` coordinate space keeps `translation`
    /// stable while the content itself is moving underneath the touch
    /// (a `.local` space re-bases against the shifting view frame as
    /// `scrollPosition` is updated mid-drag, which reads as jittery,
    /// self-amplifying panning).
    private var panGesture: some Gesture {
        DragGesture(minimumDistance: 10, coordinateSpace: .global)
            .onChanged { value in
                if !isPanning {
                    isPanning = true
                    panDragStartOffset = currentScrollOffset
                }
                let target = CGPoint(
                    x: panDragStartOffset.x - value.translation.width,
                    y: panDragStartOffset.y - value.translation.height
                )
                scrollPosition.scrollTo(point: target)
            }
            .onEnded { _ in
                isPanning = false
            }
    }
    #endif

    private var header: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("THE DESIGN WALL")
                .font(.system(size: 20, weight: .heavy))
                .foregroundStyle(Theme.ink)
            Text("Every screen, one scroll, deterministic fixtures. Replaces design/exploration/*.html — see docs/design-decisions.md.")
                .font(.system(size: 12))
                .foregroundStyle(Theme.dim)
            Text("Real controls are the sitemap now — tap Start/Configure/an exercise name in a cell to jump.")
                .font(.system(size: 11))
                .foregroundStyle(Theme.faint)
        }
        .padding(.horizontal, 20)
        .padding(.bottom, 4)
    }

    /// The Wall's whole table of contents, in scroll order. Every screen
    /// appears here exactly once; a design-rule row
    /// (`ruleEntry`) sits directly after the section it best demonstrates,
    /// same as the annotation cards would read on a physical wall.
    private func sectionEntries() -> [WallSectionEntry] {
        [
            wallSection(id: "home-section", title: "Home", subtitle: "the daily landing screen") {
                cell(id: "home", label: "Home", caption: "Root tab · Recent & Upcoming, This Week", status: .shipped, enclosingSectionTitle: "Home", enclosingSectionSubtitle: "the daily landing screen") {
                    NavigationStack { HomeView(sessionVM: homeSessionVM, selectedTab: $throwawayTab) }
                }
            },
            wallSection(id: "session-strength-section", title: "Session · idle & strength", subtitle: "Session (not started) · Entry rule demonstrated on strength rows") {
                cell(id: "session-idle", label: "Session · not started", caption: "Session tab before Start — today's card + rest of week", status: .shipped) {
                    NavigationStack { ActiveSessionView(engine: idleSessionVM, selectedTab: $throwawayTab) }
                }
                cell(id: "session-mid-strength", label: "Session · mid-strength", caption: "strength · round rows with authored load suggestions, one per station per pass · tap a pill or a station name", status: .shipped) {
                    NavigationStack { ActiveSessionView(engine: midStrengthVMOrPlaceholder, selectedTab: $throwawayTab) }
                }
            },
            ruleEntry(id: "rules-entry-rest", .entry, .rest),
            wallSection(id: "session-mobility-cardio-section", title: "Session · mobility & cardio", subtitle: "mid-circuit (rest + tempo rows) and mid-ride (zone states)") {
                cell(id: "session-mid-circuit", label: "Session · mid-circuit", caption: "mobility · every exercise shape — completed row, rest row, current tempo row", status: .shipped) {
                    NavigationStack { SessionRailView(engine: midCircuitVMOrPlaceholder, selectedTab: $throwawayTab) }
                }
                cell(id: "session-mid-ride", label: "Session · mid-ride", caption: "ride · zone states — steppers, HR zone coloring", status: .shipped) {
                    NavigationStack { ActiveSessionView(engine: midRideVMOrPlaceholder, selectedTab: $throwawayTab) }
                }
            },
            wallSection(id: "session-entry-sheet-section", title: "Session · entry sheet", subtitle: "Layer 3 of the Entry rule — the one editing surface, strength and mobility variants") {
                // Rendered as the sheet's own content directly, NOT via a
                // real `.sheet(isPresented:)` presentation: a Wall cell is
                // rendered offscreen (both by `ImageRenderer` for
                // `WALL_CAPTURE` and, in effect, non-interactively on
                // screen since `interactive` defaults to false), and a
                // real modal presentation has no host window to present
                // into there — driving one hung the capture pass
                // indefinitely during evidence-gathering for this task.
                // `EntrySheetView` is a plain `View`; showing its
                // content directly is exactly what the Wall's cells do
                // for every other screen already.
                cell(id: "entry-sheet-strength", label: "Entry sheet · strength", caption: "Layer 3 opened for a live giant-set station — big fields and note", status: .shipped) {
                    entrySheetCell(engine: midStrengthVMOrPlaceholder, stations: true)
                }
                cell(id: "entry-sheet-mobility", label: "Entry sheet · mobility", caption: "Layer 3 opened for a mobility exercise, with the measurement scale", status: .shipped) {
                    entrySheetCell(engine: midCircuitVMOrPlaceholder, stations: false)
                }
            },
            wallSection(id: "session-complete-section", title: "Session · complete", subtitle: "tri-state grammar carried into the records pill — no confetti") {
                cell(id: "session-complete", label: "Session Complete", caption: "duration, set count, completion detail, records pill · Done → Home", status: .shipped) {
                    NavigationStack { SessionCompleteView(engine: completedSessionVMOrPlaceholder, selectedTab: $throwawayTab) }
                }
                cell(id: "session-test-week", label: "Session · test week variant", caption: "week 12 of the macrocycle — assisted stations swap to rep-max singles, day chip marks it", status: .proposed) {
                    NavigationStack { ActiveSessionView(engine: testWeekVMOrPlaceholder, selectedTab: $throwawayTab) }
                }
            },
            ruleEntry(id: "rules-measurement-oneword", .measurement, .oneWord),
            // Item 2(c) root-cause pass (investigated, not fixed — see
            // `WallCaptureCoordinator.render`'s history for what was
            // tried): this section's PNG (all 3 tiles) captures fully
            // black through `WallCaptureCoordinator`'s offscreen
            // `UIHostingController` + `drawHierarchy` path, even though
            // the SAME cells render correctly in the live interactive
            // Wall. Two concrete attempts, both verified NOT to change a
            // single byte of the output:
            //   1. Spinning the run loop 0.6s before AND after layout
            //      (ruling out "hasn't settled yet" — the tempo bench's
            //      diagnosis — since more time made zero difference).
            //   2. Attaching a real `UIWindowScene` to the offscreen
            //      `UIWindow` (ruling out "no scene to composite into").
            // Every file that `import Charts` in this app is under
            // `Views/Progress/` — this section is the only one whose
            // cells are Chart-dominant with little other static content;
            // `12-exercise-page-section` (`ExerciseHistoryView`, which
            // ALSO uses Charts) captures mostly fine because its card
            // text/labels surround the chart, so a still-blank chart
            // region there doesn't read as a fully blank section. Best
            // remaining hypothesis: Swift Charts' `Canvas`/Metal-backed
            // marks specifically don't composite through
            // `drawHierarchy(in:afterScreenUpdates:)` in this offscreen
            // path — a different failure mode than the tempo bench's
            // (that one really was a settle-timing race against live
            // `AVSpeechSynthesizer` cells). Not chased further within
            // this task's budget; `capturable` is left `true` (unlike the
            // tempo bench) since there is no other pixel-coverage source
            // for Progress today — an always-blank PNG is at least an
            // honest, visible signal to fix later, where skipping it
            // silently would look like "nothing to review here."
            wallSection(id: "progress-section", title: "Progress", subtitle: "headlines + sparklines only — every chart is exactly one tap deep") {
                cell(id: "progress-tab", label: "Progress", caption: "Strength / Aerobic base / Mobility / Training rhythm cards", status: .shipped) {
                    NavigationStack { ProgressView(selectedTab: $throwawayTab) }
                }
                cell(id: "progress-strength-detail", label: "Strength detail", caption: "pattern e1RM chart, volume balance, per-pattern breakdown · child 1 of 5", status: .shipped) {
                    NavigationStack {
                        StrengthDetailView(
                            loggedSets: loggedSets,
                            bodyWeightEntries: bodyWeightEntries,
                            waveExerciseIDs: currentWaveStrengthExerciseIDs()
                        )
                    }
                }
                cell(id: "progress-pattern-detail", label: "Pattern detail", caption: "one movement pattern's e1RM history · child 2 of 5", status: .shipped) {
                    NavigationStack {
                        PatternDetailView(
                            patternID: "squat",
                            pattern: "Squat",
                            loggedSets: loggedSets.filter { $0.patternID == "squat" },
                            bodyWeightEntries: bodyWeightEntries,
                            waveExerciseIDs: currentWaveStrengthExerciseIDs()
                        )
                    }
                }
                // The pattern page's History section, in its new state —
                // one card per workout session (date · workout name
                // header, one quiet row per set labeled by round) instead
                // of the old bare per-set
                // rows that read as separate workouts. Badged `.proposed`
                // — a distinct cell from the shipped one above (which
                // reads live `loggedSets`, empty on a fresh Wall) so real,
                // multi-round, multi-session fixture data exercises the
                // new grammar.
                cell(id: "progress-pattern-detail-history-grouped", label: "Pattern detail · grouped history", caption: "History section as one card per session, rounds labeled inside", status: .proposed) {
                    NavigationStack {
                        PatternDetailView(
                            patternID: "squat",
                            pattern: "Squat",
                            loggedSets: DesignFixtures.makeSessionGroupedHistoryFixture(),
                            bodyWeightEntries: bodyWeightEntries,
                            waveExerciseIDs: currentWaveStrengthExerciseIDs()
                        )
                    }
                }
                cell(id: "progress-cardio-detail", label: "Aerobic detail", caption: "watts@130 trend, ride list · child 3 of 5", status: .shipped) {
                    NavigationStack { CardioDetailView(cardioLogs: cardioLogs) }
                }
                if let benchmark = Catalog.benchmarks.last?.exercise {
                    cell(id: "progress-benchmark-history", label: "Benchmark history", caption: "a mobility measurement's history — same exercise-history screen the session's pencil sheet uses · child 4 of 5", status: .shipped) {
                        NavigationStack {
                            ExerciseHistoryView(exerciseID: benchmark.id, exerciseName: benchmark.name, pattern: benchmark.pattern, usesLoggedSets: false, loggedSets: loggedSets, bodyWeightEntries: bodyWeightEntries)
                        }
                    }
                }
                cell(id: "progress-showingup-detail", label: "Training rhythm detail", caption: "Plan-aware rhythm + 4-week activity · child 5 of 5", status: .shipped) {
                    NavigationStack { ShowingUpDetailView(workoutSessions: workoutSessions) }
                }
            },
            ruleEntry(id: "rules-navigation-noautostart", .navigation, .noAutoStart),
            wallSection(id: "program-section", title: "Program", subtitle: "Concept C — position card, this-week, changes ahead, ⚙") {
                cell(id: "program-tab", label: "Program", caption: "Position card · This week · Changes ahead · ⚙", status: .shipped) {
                    NavigationStack { ProgramView(sessionVM: homeSessionVM, selectedTab: $throwawayTab) }
                }
                cell(id: "program-week-list", label: "Program · week list", caption: "wave-timeline detail — week-by-week list with real dates, deload/test ticks · Position card destination", status: .shipped) {
                    NavigationStack { WaveTimelineDetailView(programStore: programStore) }
                }
                // The per-slot variant picker is the one configuration
                // path for a dated day — pre-start for today, saved as
                // that date's override for an upcoming day — never
                // bypassed by a separate "Home version" shortcut. Friday
                // demonstrates the "Use Home Variants" bulk action since
                // it's the day with home-compatible slot options; the
                // fixture date starts tomorrow so the cell always shows
                // the save-for-date footer, not today's Start.
                cell(id: "program-workout-configure", label: "Workout · configure", caption: "per-slot variant picker + video links · \"Use Home Variants\" bulk action · saves an upcoming date's override", status: .proposed) {
                    NavigationStack {
                        WorkoutConfigureView(
                            date: configureFixtureFriday,
                            sessionVM: homeSessionVM,
                            selectedTab: $throwawayTab,
                            overrideStore: wallDayOverrides
                        )
                    }
                }
                cell(id: "program-week-configured-day", label: "This week · configured day", caption: "a day with a saved override wears the slider marker, and its row lists the configured picks — same store the configure cell saves into", status: .proposed) {
                    NavigationStack {
                        ThisWeekCard(
                            sessionVM: homeSessionVM,
                            selectedTab: $throwawayTab,
                            workoutSessions: [],
                            overrideStore: wallDayOverrides
                        )
                    }
                }
            },
            wallSection(id: "first-screen-section", title: "First screen", subtitle: "nobody has chosen a program yet") {
                cell(id: "first-screen", label: "First screen", caption: "ready-made program (main) · connect my computer · sample data", status: .proposed) {
                    WelcomeView(openedLink: .constant(nil), onPicked: { _ in }, onLookAround: {})
                }
                cell(id: "first-screen-connect", label: "Connect my computer", caption: "what is needed, the setup link, scan or paste", status: .proposed) {
                    NavigationStack {
                        ConnectComputerView(openedLink: .constant(nil), onPicked: { _ in }, onReadyMade: {})
                    }
                }
                cell(id: "sample-data-bar", label: "Sample data marker", caption: "above every tab while looking around; Leave removes all of it", status: .proposed) {
                    SampleDataBar(onLeave: {})
                }
            },
            wallSection(id: "settings-section", title: "Settings", subtitle: "what is set up once; every row says how it stands and opens one page") {
                cell(id: "settings", label: "Settings", caption: "places, training, connections, about", status: .shipped) {
                    NavigationStack { SettingsView(programStore: programStore) }
                }
                cell(id: "settings-program", label: "Settings · Program", caption: "which program, since when, how it makes you stronger", status: .shipped) {
                    NavigationStack { ProgramSettingsView(programStore: programStore) }
                }
                cell(id: "settings-computer", label: "Settings · Computer and coach", caption: "connect with a code or a link, or what is sent", status: .shipped) {
                    NavigationStack { ComputerSettingsView() }
                }
                cell(id: "settings-health", label: "Settings · Apple Health", caption: "what comes in", status: .shipped) {
                    NavigationStack { HealthSettingsView() }
                }
                cell(id: "body-weight", label: "Body weight", caption: "under Progress: now, the change, every entry", status: .shipped) {
                    NavigationStack {
                        BodyWeightView(
                            entries: [
                                BodyWeightEntry(date: .now, weight: LoggedWeight(value: 152.5, unit: .lbs)),
                                BodyWeightEntry(date: .now.addingTimeInterval(-14 * 86400), weight: LoggedWeight(value: 154, unit: .lbs)),
                            ],
                            programStartDate: .now.addingTimeInterval(-20 * 86400)
                        )
                    }
                }
            },
            wallSection(id: "exercise-page-section", title: "Exercise page", subtitle: "the ONE place execution text, video, numbers, and notes meet") {
                cell(id: "exercise-detail", label: "Exercise page", caption: "evidence, video row, history, notes — reached from every station/exercise name-tap", status: .shipped, enclosingSectionTitle: "Exercise page", enclosingSectionSubtitle: "the ONE place execution text, video, numbers, and notes meet") {
                    NavigationStack {
                        ExerciseHistoryView(exerciseID: "pull-up", exerciseName: "Pull-Up", pattern: "Vertical Pull", usesLoggedSets: true, loggedSets: DesignFixtures.makeChinUpMilestoneFixture(), bodyWeightEntries: [BodyWeightEntry(date: .now, weight: LoggedWeight(value: 70, unit: .kg))])
                    }
                }
            },
            wallSection(id: "day-history-section", title: "Day & session-history detail", subtitle: "per-day roll-up and the past-session record") {
                cell(id: "day-detail", label: "Day detail", caption: "duration, hard sets, mobility exercises, avg HR — This Week/Showing-up destination", status: .shipped) {
                    NavigationStack {
                        WorkoutDayDetailView(date: .now, sessions: workoutSessions.filter { Calendar.mondayFirst.isDate($0.date, inSameDayAs: .now) }, cardioLogs: cardioLogs.filter { Calendar.mondayFirst.isDate($0.date, inSameDayAs: .now) }, sessionVM: homeSessionVM)
                    }
                }
                cell(id: "past-session-detail", label: "Past-session detail", caption: "completion status, duration, full timing list — renders from the session's own stored data, never re-resolves the live catalog", status: .shipped) {
                    NavigationStack {
                        if let session = workoutSessions.first {
                            WorkoutSessionDetailView(session: session)
                        } else {
                            Text("No logged sessions yet — the Wall seeds one on first appear.")
                        }
                    }
                }
            },
            wallSection(id: "design-rules-legend-section", title: "Design rules — legend", subtitle: "single-sourced from docs/design-decisions.md; cards above repeat the relevant ones in context") {
                ForEach(DesignRuleCard.Rule.allCases) { rule in
                    DesignRuleCard(rule: rule)
                }
            },
            WallSectionEntry(id: "tempo-bench-section", title: "Tempo bench", subtitle: "one cell per tempo/ordering shape in the catalog — idle state (goldens capture idle only)", content: AnyView(TempoBenchSection()), capturable: false),
        ]
    }

    /// `enclosingSectionTitle`/`enclosingSectionSubtitle` are only passed by
    /// the three single-cell sections (Home, Profile, Exercise page) whose
    /// one cell's label just restates the section title — see
    /// `WallCell.labelDuplicatesSectionTitle`. Every multi-cell section
    /// leaves both `nil`, so its cells are never affected.
    @ViewBuilder
    private func cell<Content: View>(id: WallCellID, label: String, caption: String, status: WallCellStatus, enclosingSectionTitle: String? = nil, enclosingSectionSubtitle: String? = nil, @ViewBuilder content: @escaping () -> Content) -> some View {
        WallCell(id: id, label: label, caption: caption, status: status, enclosingSectionTitle: enclosingSectionTitle, enclosingSectionSubtitle: enclosingSectionSubtitle, isFlashHighlighted: flashHighlightedCellID == id, content: content)
    }

    /// Wraps a `WallSection`'s content into a `WallSectionEntry` — the
    /// only place `WallSection` gets instantiated, so `body`'s scroll and
    /// `WallCaptureCoordinator`'s per-section render always see the exact
    /// same view.
    private func wallSection<Content: View>(id: String, title: String, subtitle: String, @ViewBuilder content: @escaping () -> Content) -> WallSectionEntry {
        WallSectionEntry(id: id, title: title, subtitle: subtitle, content: AnyView(WallSection(title: title, subtitle: subtitle, content: content)), includesOwnHeaderChrome: true)
    }

    private func ruleEntry(id: String, _ a: DesignRuleCard.Rule, _ b: DesignRuleCard.Rule) -> WallSectionEntry {
        WallSectionEntry(
            id: id,
            title: "Design rules",
            subtitle: "\(a.rawValue) & \(b.rawValue)",
            content: AnyView(
                HStack(alignment: .top, spacing: 20) {
                    DesignRuleCard(rule: a)
                    DesignRuleCard(rule: b)
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 8)
            )
        )
    }

    // MARK: - Fixture VMs (built lazily, cached in @State)

    private var midStrengthVMOrPlaceholder: SessionEngine {
        if let midStrengthVM { return midStrengthVM }
        let vm = DesignFixtures.makeStrengthScreenshotVM()
        DispatchQueue.main.async { midStrengthVM = vm }
        return vm
    }

    private var midCircuitVMOrPlaceholder: SessionEngine {
        if let midCircuitVM { return midCircuitVM }
        let vm = DesignFixtures.makeMidCircuitScreenshotVM()
        DispatchQueue.main.async { midCircuitVM = vm }
        return vm
    }

    private var midRideVMOrPlaceholder: SessionEngine {
        if let midRideVM { return midRideVM }
        let vm = DesignFixtures.makeMidRideScreenshotVM()
        DispatchQueue.main.async { midRideVM = vm }
        return vm
    }

    private var completedSessionVMOrPlaceholder: SessionEngine {
        if let completedSessionVM { return completedSessionVM }
        let vm = DesignFixtures.makeCompletedSessionVM(modelContext: modelContext)
        DispatchQueue.main.async { completedSessionVM = vm }
        return vm
    }

    /// Week 12 of the macrocycle — anchored 77 days (11 weeks) in the
    /// past so `today` lands on `weekInCycle == 12`
    /// (`ProgramClock.Position.isTestWeek`), per `ProgramClock`'s day-
    /// count math.
    private var testWeekVMOrPlaceholder: SessionEngine {
        if let testWeekVM { return testWeekVM }
        let shiftedAnchor = Calendar.mondayFirst.date(byAdding: .day, value: -77, to: .now) ?? .now
        let position = ProgramClock(anchorDate: shiftedAnchor).position(on: .now)
        let vm = SessionEngine(announcer: SilentAnnouncer())
        _ = vm.start(plan: ProgramBlueprints.monday.plan(at: position))
        DispatchQueue.main.async { testWeekVM = vm }
        return vm
    }

    /// The next Friday strictly after today — always an upcoming date,
    /// so the configure cell renders the save-for-date footer on any
    /// day the Wall is opened, including Fridays.
    private var configureFixtureFriday: Date {
        let tomorrow = Calendar.mondayFirst.date(byAdding: .day, value: 1, to: .now) ?? .now
        return ProgramLibrary.nextOccurrence(of: ProgramBlueprints.friday.id, onOrAfter: tomorrow) ?? tomorrow
    }

    /// The entry sheet rendered as plain content (a Wall cell has no
    /// host window for a real modal presentation) for the engine's
    /// first current item of the wanted kind.
    @ViewBuilder
    private func entrySheetCell(engine: SessionEngine, stations: Bool) -> some View {
        let item = engine.state?.plan.items.first { item in
            item.role == .work
        }
        if let item {
            EntrySheetView(engine: engine, item: item)
        } else {
            Text("No item to edit")
        }
    }

    private func seedFixturesIfNeeded() {
        guard !didSeedFixtures else { return }
        didSeedFixtures = true
        // `RootView.onAppear` always sets this before any view reads
        // `sessionVM` — `HomeView`/`ActiveSessionView` assume it's non-nil
        // once the session is live (e.g. to persist a started session);
        // the Wall's throwaway VMs need the same wiring or a view that
        // polls for a context to appear can spin.
        homeSessionVM.modelContext = modelContext
        idleSessionVM.modelContext = modelContext
        if bodyWeightEntries.isEmpty {
            DesignFixtures.seedMixedProvenanceBodyWeightFixture(modelContext: modelContext, programStore: programStore)
        }
    }
}
