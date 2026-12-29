import SwiftUI
import WidgetKit
import SwiftData
import WorkoutCore
import WorkoutFlow

struct HomeView: View {
    var sessionVM: SessionEngine
    @Binding var selectedTab: AppTab

    @Query(sort: \WorkoutSession.date, order: .reverse) private var sessions: [WorkoutSession]
    @Query private var loggedSets: [LoggedSet]
    @Query private var bodyWeightEntries: [BodyWeightEntry]
    @Query(sort: \CardioSessionLog.date, order: .reverse) private var cardioLogs: [CardioSessionLog]

    /// The single observable source for start-date/rotation
    /// state — reading through it here (rather than the old plain
    /// `UserDefaults` stores) is what lets SwiftUI re-render this tab the
    /// moment the Program tab's start-date editor or rotation table
    /// mutates the same shared instance, with no manual revision bump.
    private let programStore = ProgramProgressStore.shared

    init(sessionVM: SessionEngine, selectedTab: Binding<AppTab>) {
        self.sessionVM = sessionVM
        self._selectedTab = selectedTab

        // A current-wave benchmark compares with that exact exercise's
        // prior best, even when the rotation last surfaced it more than
        // 90 days ago. The wave chooses the track; it never resets history.
        _loggedSets = Query(sort: \.date, order: .reverse)
    }

    private var today: Date { sessionVM.clock.now() }

    /// The next workouts after today, which has its own card. Rest days are
    /// not listed, nor is a workout already done earlier this week; a day off
    /// with a reason is.
    private func upcomingWorkouts(_ reading: TodayReading) -> [ScheduledWorkoutOccurrence] {
        let tomorrow = Calendar.mondayFirst.date(byAdding: .day, value: 1, to: today) ?? today
        let next = ProgramLibrary.todayOffer(on: today, ledger: reading.ledger, store: programStore)?.next?.date ?? tomorrow
        return Array(
            ProgramLibrary.upcomingScheduledWorkouts(referenceDate: tomorrow, count: 8, store: programStore)
                .filter { $0.dayOffReason != nil || Calendar.mondayFirst.startOfDay(for: $0.date) >= Calendar.mondayFirst.startOfDay(for: next) }
                .filter { $0.dayOffReason != nil || !ProgramLibrary.isRestDay(on: $0.date, store: programStore) }
                .prefix(3)
        )
    }

    private func noteCompletedCoachWorkouts() {
        // Older sessions cannot belong to a workout the store still keeps.
        let cutoff = today.addingTimeInterval(-60 * 86_400)
        CoachWorkoutStore.shared.noteCompleted(sessions.compactMap { session in
            guard session.isComplete, session.date > cutoff, let id = session.plan?.workoutID else { return nil }
            return (workoutID: id, date: session.date)
        })
        WidgetCenter.shared.reloadTimelines(ofKind: "HomeWidget")
    }

    /// The current week's resolved lineup is the current wave's lineup:
    /// strength rotations are wave-stable, while this avoids treating a
    /// one-off occurrence override as the new recurring benchmark.
    private var waveStrengthExerciseIDs: Set<String> {
        currentWaveStrengthExerciseIDs(on: today, store: programStore)
    }

    @Environment(\.navigate) private var navigate

    /// Nothing is planned until the athlete's program is here.
    private var isWaiting: Bool {
        ProgramLibrary.isWaitingForTraining(store: sessionVM.programStore)
    }

    var body: some View {
        let reading = TodayReading(sessions: sessions, engine: sessionVM)
        let waiting = isWaiting
        return RoutedTabStack(tab: .home) {
            VStack(spacing: 0) {
                // Same dark-theme header grammar as every other tab
                // (Progress/Program/Session).
                HStack(alignment: .top) {
                    TabHeader(title: "Home", subtitle: waiting ? "" : ProgramLibrary.weekText(on: today, store: programStore))
                    CoachButton {
                        CoachContext.current(
                            engine: sessionVM,
                            today: waiting || !reading.isWorkoutOpen ? nil : reading.start
                        )
                    } label: {
                        HeaderIcon(systemImage: "bubble.left")
                    }
                    .padding(.top, 5)
                    Button {
                        navigate(.settings)
                    } label: {
                        HeaderIcon(systemImage: "gearshape")
                    }
                    .accessibilityLabel("Settings")
                    .accessibilityIdentifier("open-settings")
                    .padding(.top, 5)
                    .padding(.trailing, 11)
                }
                ScrollView {
                    VStack(alignment: .leading, spacing: 20) {
                        // Only offer to start today's workout from Home
                        // while nothing is already in flight — an
                        // active/completed session has its own home on
                        // the Session tab, and showing a second "Start"
                        // here would just invite a duplicate/conflicting
                        // kickoff.
                        if sessionVM.phase == .notStarted, waiting {
                            TrainingPendingCard()
                        } else if sessionVM.phase == .notStarted {
                            TodaySection(reading: reading, engine: sessionVM, selectedTab: $selectedTab)
                                .transition(.opacity.combined(with: .move(edge: .top)))
                        }
                        if !waiting, let breakPlan = ProgramLibrary.movementBreakPlan(
                            on: today,
                            ledger: reading.ledger,
                            store: sessionVM.programStore
                        ) {
                            MobilityMinutesCard(
                                doses: reading.ledger.regionDoses(inWeekOf: today),
                                breakPlan: sessionVM.phase == .notStarted ? breakPlan : nil,
                                breakRegionName: breakPlan.items.compactMap { $0.exerciseID.flatMap(Catalog.exercise(id:))?.region?.displayName }.first ?? "",
                                engine: sessionVM,
                                selectedTab: $selectedTab
                            )
                        }
                        WeekActivity(
                            sessions: sessions,
                            cardioLogs: cardioLogs,
                            today: today
                        )
                        if !waiting {
                            StrengthPatternSummaryCard(
                                loggedSets: loggedSets,
                                bodyWeightEntries: bodyWeightEntries,
                                waveExerciseIDs: waveStrengthExerciseIDs
                            )
                        }
                        RecentUpcomingWorkoutsCard(
                            sessions: sessions,
                            cardioLogs: cardioLogs,
                            upcomingWorkouts: upcomingWorkouts(reading),
                            today: today,
                            sessionVM: sessionVM
                        )
                    }
                    .padding(12)
                    .appMotion(.stateChange, value: sessionVM.phase)
                }
            }
            .background(Theme.bg)
            // The log says which coach workouts are done; the store keeps a
            // copy so the widget agrees.
            .onChange(of: sessions.filter(\.isComplete).map(\.id), initial: true) {
                noteCompletedCoachWorkouts()
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar(.hidden, for: .navigationBar)
            .appRouteDestinations()
        }
    }
}

#Preview {
    @Previewable @State var tab = AppTab.home
    HomeView(sessionVM: SessionEngine(), selectedTab: $tab)
        .modelContainer(makePreviewContainer())
}
