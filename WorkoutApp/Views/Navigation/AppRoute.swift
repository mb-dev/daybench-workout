import SwiftUI
import SwiftData
import WorkoutCore
import WorkoutFlow

/// Where a navigational control leads — as a value, not a destination
/// view. Controls call `@Environment(\.navigate)` with one of these;
/// what "navigating" means is decided by whoever injected the handler:
/// the running app pushes/switches (`AppNavigator`), the Design Wall
/// scrolls to the destination's cell. Routes therefore carry only
/// Hashable values (IDs, not models, and never view dependencies) —
/// destination views are built centrally in `appRouteDestinations`,
/// where the model context and session view model already live.
enum AppRoute: Hashable {
    case tab(AppTab)
    case exerciseHistory(exerciseID: String, exerciseName: String, pattern: String, usesLoggedSets: Bool)
    case workoutDetail(workoutID: String)
    case upcomingWorkoutDay(date: Date)
    case workoutConfigure(date: Date)
    case workoutSessionDetail(sessionID: String)
    case cardioSessionLogDetail(logID: String)
    case patternDetail(patternID: String, pattern: String)
    case workoutDayDetail(date: Date)
    case strengthDetail
    case cardioDetail
    case showingUpDetail
    case volumeBalanceDetail
    case loadedDurationDetail
    case timingDetail
    case allExercisesDetail
    case bodyWeight
    case waveTimeline
    case gym(id: String)
    case settings
    case programSettings
    case weightSettings
    case computerSettings
    case computerAddress
    case githubSettings
    case healthSettings
    case privacySettings
    case helpSettings
}

/// The injected meaning of "go there". `callAsFunction` keeps call
/// sites terse: `navigate(.workoutDetail(workoutID: id))`.
struct NavigateAction {
    let handler: (AppRoute) -> Void
    func callAsFunction(_ route: AppRoute) { handler(route) }
}

extension EnvironmentValues {
    /// Defaults to a debug assertion rather than a silent no-op: a
    /// routed control rendered outside an injected context (a preview
    /// that forgot the router, a new root) would otherwise be a
    /// dead button nobody notices until live use.
    @Entry var navigate = NavigateAction { route in
        assertionFailure("navigate(\(route)) called with no router injected")
    }
}

/// The running app's router: one source of truth for the selected tab
/// and each tab's push stack. Tab views bind their `NavigationStack`
/// to `path(for:)`; routed controls land here via the environment.
@Observable
final class AppNavigator {
    var selectedTab: AppTab = .home

    private var paths: [AppTab: NavigationPath] = [:]

    func path(for tab: AppTab) -> NavigationPath {
        paths[tab] ?? NavigationPath()
    }

    func setPath(_ path: NavigationPath, for tab: AppTab) {
        paths[tab] = path
    }

    /// Binding surface for `NavigationStack(path:)` — kept here so the
    /// dictionary-backed storage stays an implementation detail.
    func pathBinding(for tab: AppTab) -> Binding<NavigationPath> {
        Binding(
            get: { self.path(for: tab) },
            set: { self.setPath($0, for: tab) }
        )
    }

    func navigate(to route: AppRoute) {
        switch route {
        case .tab(let tab):
            selectedTab = tab
        default:
            paths[selectedTab, default: NavigationPath()].append(route)
        }
    }
}

/// Central route-to-screen mapping, applied once per tab
/// `NavigationStack`. Destinations that need query data declare it
/// here (`RouteDestinationView`) instead of every link call site
/// hauling filtered arrays through its initializer.
struct AppRouteDestinations: ViewModifier {
    func body(content: Content) -> some View {
        content.navigationDestination(for: AppRoute.self) { route in
            RouteDestinationView(route: route)
        }
    }
}

extension View {
    func appRouteDestinations() -> some View {
        modifier(AppRouteDestinations())
    }
}

/// A tab root's `NavigationStack`, bound to `AppNavigator`'s path for
/// `tab` when a navigator is present in the environment — the real app,
/// where `RootView` always injects one — or a plain unbound stack
/// otherwise. The fallback exists for the Design Wall: it embeds these
/// same tab-root views (`HomeView`, `ActiveSessionView`, `ProgressView`,
/// `ProgramView`) directly as fixture cells with no `AppNavigator` wired
/// (see `DesignWallRootView` — the Wall routes via its own `\.navigate`
/// handler instead, never through this class), so a hard, non-optional
/// `@Environment(AppNavigator.self)` here would crash every Wall cell
/// hosting one of these views. `content` is expected to attach its own
/// `.appRouteDestinations()`; over the Wall's unbound stack nothing is
/// ever pushed into it, so that destination-matcher simply never fires.
struct RoutedTabStack<Content: View>: View {
    let tab: AppTab
    @ViewBuilder let content: () -> Content

    @Environment(AppNavigator.self) private var navigator: AppNavigator?

    var body: some View {
        if let navigator {
            @Bindable var navigator = navigator
            NavigationStack(path: navigator.pathBinding(for: tab)) {
                content()
            }
        } else {
            NavigationStack {
                content()
            }
        }
    }
}

private struct RouteDestinationView: View {
    let route: AppRoute

    @Environment(SessionEngine.self) private var sessionVM
    @Environment(AppNavigator.self) private var navigator

    private var selectedTabBinding: Binding<AppTab> {
        Binding(
            get: { navigator.selectedTab },
            set: { navigator.selectedTab = $0 }
        )
    }
    @Query(sort: \LoggedSet.date, order: .reverse) private var loggedSets: [LoggedSet]
    @Query(sort: \BodyWeightEntry.date, order: .reverse) private var bodyWeightEntries: [BodyWeightEntry]
    @Query(sort: \WorkoutSession.date, order: .reverse) private var workoutSessions: [WorkoutSession]
    @Query(sort: \CardioSessionLog.date, order: .reverse) private var cardioLogs: [CardioSessionLog]

    /// Program-day ids (the Today cards, week lists, upcoming rows) only
    /// resolve through `ProgramLibrary` — rotation applied at the
    /// program's current position, exactly as the pushing card resolved
    /// it.
    private func resolvedPlan(id: String) -> SessionPlan? {
        let now = sessionVM.clock.now()
        return ProgramLibrary.resolvedPlan(id: id, referenceDate: now, store: sessionVM.programStore).map {
            ProgramLibrary.plan(starting: $0, on: now, store: sessionVM.programStore, overrides: .shared)
        }
    }

    var body: some View {
        switch route {
        case .tab:
            // `.tab` is handled by `AppNavigator.navigate` before a path
            // append can happen; reaching here means a `NavigationPath`
            // was restored containing it — show nothing rather than crash.
            EmptyView()

        case .exerciseHistory(let exerciseID, let exerciseName, let pattern, let usesLoggedSets):
            ExerciseHistoryView(
                exerciseID: exerciseID,
                exerciseName: exerciseName,
                pattern: pattern,
                usesLoggedSets: usesLoggedSets,
                loggedSets: loggedSets.filter { $0.exerciseID == exerciseID },
                bodyWeightEntries: bodyWeightEntries
            )

        case .workoutDetail(let workoutID):
            if let plan = resolvedPlan(id: workoutID) {
                WorkoutDetailView(plan: plan, sessionVM: sessionVM, selectedTab: selectedTabBinding)
            }

        case .upcomingWorkoutDay(let date):
            // Resolved at the occurrence's own date, override applied —
            // the row that pushed here already showed the configured
            // routine, and this screen must be the same day.
            WorkoutDetailView(
                plan: ProgramLibrary.plan(on: date, calendar: .mondayFirst, store: sessionVM.programStore, overrides: .shared),
                sessionVM: sessionVM,
                selectedTab: selectedTabBinding,
                date: date
            )

        case .workoutConfigure(let date):
            WorkoutConfigureView(date: date, sessionVM: sessionVM, selectedTab: selectedTabBinding)

        case .workoutSessionDetail(let sessionID):
            // `session` is deleted-if-nil rather than force-unwrapped: a
            // stale route (restored path pointing at a since-deleted
            // session) is a dead-end screen, not a crash.
            if let session = workoutSessions.first(where: { $0.id == sessionID }) {
                WorkoutSessionDetailView(
                    session: session,
                    knownLoggedSets: loggedSets.filter { $0.round?.session?.id == sessionID }
                )
            }

        case .cardioSessionLogDetail(let logID):
            if let log = cardioLogs.first(where: { $0.id == logID }) {
                CardioSessionLogDetailView(log: log)
            }

        case .patternDetail(let patternID, let pattern):
            PatternDetailView(
                patternID: patternID,
                pattern: pattern,
                loggedSets: loggedSets.filter { $0.patternID == patternID },
                bodyWeightEntries: bodyWeightEntries,
                waveExerciseIDs: currentWaveStrengthExerciseIDs(
                    on: sessionVM.clock.now(),
                    store: sessionVM.programStore
                )
            )

        case .workoutDayDetail(let date):
            // Same day-bucketing (`Calendar.mondayFirst` start-of-day) as
            // `WeekActivity`'s own `sessionsByDay`/`cardioLogsByDay`, so the
            // filtered slice this destination shows matches the count the
            // week-grid cell that pushed here already displayed.
            let dayStart = Calendar.mondayFirst.startOfDay(for: date)
            WorkoutDayDetailView(
                date: date,
                sessions: workoutSessions.filter { Calendar.mondayFirst.startOfDay(for: $0.date) == dayStart },
                cardioLogs: cardioLogs.filter { Calendar.mondayFirst.startOfDay(for: $0.date) == dayStart },
                sessionVM: sessionVM
            )

        case .strengthDetail:
            StrengthDetailView(
                loggedSets: loggedSets,
                bodyWeightEntries: bodyWeightEntries,
                waveExerciseIDs: currentWaveStrengthExerciseIDs(
                    on: sessionVM.clock.now(),
                    store: sessionVM.programStore
                )
            )

        case .cardioDetail:
            CardioDetailView(cardioLogs: cardioLogs)

        case .showingUpDetail:
            ShowingUpDetailView(workoutSessions: workoutSessions)

        case .volumeBalanceDetail:
            VolumeBalanceDetailView(loggedSets: loggedSets)

        case .loadedDurationDetail:
            LoadedDurationDetailView(loggedSets: loggedSets)

        case .timingDetail:
            TimingDetailView(sessions: workoutSessions)

        case .allExercisesDetail:
            AllExercisesDetailView(loggedSets: loggedSets, bodyWeightEntries: bodyWeightEntries)

        case .bodyWeight:
            BodyWeightView(
                entries: bodyWeightEntries,
                programStartDate: sessionVM.programStore.startDate(
                    for: ProgramLibrary.activePlanID(store: sessionVM.programStore)
                )
            )

        case .waveTimeline:
            WaveTimelineDetailView(programStore: .shared)

        case .gym(let id):
            GymDetailView(gymID: id)

        case .settings: SettingsView(programStore: sessionVM.programStore)
        case .programSettings: ProgramSettingsView(programStore: sessionVM.programStore)
        case .weightSettings: WeightSettingsView()
        case .computerSettings: ComputerSettingsView()
        case .computerAddress: ComputerAddressView()
        case .githubSettings: GitHubSettingsView()
        case .healthSettings: HealthSettingsView()
        case .privacySettings: PrivacySettingsView()
        case .helpSettings: HelpSettingsView()
        }
    }
}
