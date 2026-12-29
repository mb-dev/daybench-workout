import SwiftUI
import WidgetKit
import SwiftData
import WorkoutCore
import WorkoutFlow

struct HomeView: View {
    private struct OptionalPurposeSectionModel: Identifiable {
        var purpose: String
        var plans: [SessionPlan]

        var id: String { purpose }
    }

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

    /// Everything Home derives from the log, read once per redraw. The
    /// log and its ledger walk every session, so no view below builds
    /// its own.
    private struct LogReading {
        let log: TrainingLog
        let ledger: ExposureLedger
        let todayPlans: TodayPlans
        let visitOffer: VisitOffer?
    }

    private func readLog() -> LogReading {
        let log = TrainingLog(sessions: sessions)
        let ledger = log.ledger
        return LogReading(
            log: log,
            ledger: ledger,
            todayPlans: ProgramLibrary.todayPlans(
                on: today,
                ledger: ledger,
                store: sessionVM.programStore,
                overrides: .shared
            ),
            visitOffer: ProgramLibrary.visitOffer(on: today, ledger: ledger, store: sessionVM.programStore)
        )
    }

    /// The athlete's manual pick among the visit-order sessions, good for
    /// the day it was made. UI state only: never logged, never written to
    /// the program store.
    private struct VisitPick {
        var day: Date
        var dayID: String
    }

    @State private var visitPick: VisitPick?

    /// The day the athlete tapped "Train anyway" on a day off. Like
    /// `visitPick`, it is good for that day only and never persisted.
    @State private var trainAnywayDay: Date?

    /// Today's day-off reason while the plan, not the log, decides what
    /// Home offers: `nil` once a primary session was logged today or the
    /// athlete chose to train anyway.
    private func dayOffReasonToday(in reading: LogReading) -> String? {
        guard let reason = ProgramLibrary.dayOffReason(on: today, store: sessionVM.programStore),
              completedPrimarySessionsToday(in: reading).isEmpty
        else { return nil }
        if let day = trainAnywayDay, Calendar.mondayFirst.isDate(day, inSameDayAs: today) { return nil }
        return reason
    }

    /// The pick if it was made today and is still one of the choices,
    /// else the offered day.
    private func selectedDayID(for offer: VisitOffer) -> String {
        guard let pick = visitPick,
              Calendar.mondayFirst.isDate(pick.day, inSameDayAs: today),
              offer.choices.contains(where: { $0.dayID == pick.dayID })
        else { return offer.offeredDayID }
        return pick.dayID
    }

    private func resolvedPlan(dayID: String) -> SessionPlan? {
        ProgramLibrary.plan(dayID: dayID, on: today, store: sessionVM.programStore, overrides: .shared)
    }

    /// The offered plan, or the picked day's plan when the athlete chose
    /// another visit-order session.
    private func primaryPlan(in reading: LogReading) -> SessionPlan {
        guard let offer = reading.visitOffer else { return reading.todayPlans.primary }
        let selected = selectedDayID(for: offer)
        guard selected != offer.offeredDayID else { return reading.todayPlans.primary }
        return resolvedPlan(dayID: selected) ?? reading.todayPlans.primary
    }

    private func visitPicker(for offer: VisitOffer) -> VisitPicker {
        VisitPicker(
            offer: offer,
            titles: Dictionary(uniqueKeysWithValues: offer.choices.compactMap { choice in
                resolvedPlan(dayID: choice.dayID).map { (choice.dayID, $0.dayTitle) }
            }),
            selectedDayID: selectedDayID(for: offer),
            onSelect: { visitPick = VisitPick(day: today, dayID: $0) }
        )
    }

    private func optionalPurposeSections(in reading: LogReading) -> [OptionalPurposeSectionModel] {
        reading.todayPlans.listedOptionalByPurpose
            .map { OptionalPurposeSectionModel(purpose: $0.key, plans: $0.value) }
            .sorted { $0.purpose < $1.purpose }
    }

    /// Today's workouts of the offered plan's own category: a ride
    /// logged today never marks today's strength card complete.
    private func completedPrimarySessionsToday(in reading: LogReading) -> [WorkoutSession] {
        let category = reading.todayPlans.primary.category.rawValue
        return reading.log.workouts(on: today).filter { $0.workoutCategoryRawValue == category }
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

    private var position: ProgramClock.Position { ProgramLibrary.clock(store: programStore).position(on: today) }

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
        let reading = readLog()
        let waiting = isWaiting
        return RoutedTabStack(tab: .home) {
            VStack(spacing: 0) {
                // Same dark-theme header grammar as every other tab
                // (Progress/Program/Session).
                HStack(alignment: .top) {
                    TabHeader(title: "Home", subtitle: waiting ? "" : position.headerSubtitle)
                    CoachButton {
                        CoachContext.current(
                            engine: sessionVM,
                            today: waiting || dayOffReasonToday(in: reading) != nil ? nil : primaryPlan(in: reading)
                        )
                    } label: {
                        Image(systemName: "bubble.left")
                            .sessionFont(15)
                            .foregroundStyle(Theme.faint)
                            .frame(width: 30, height: 30)
                            .overlay { Circle().stroke(Theme.edge, lineWidth: 1) }
                    }
                    .padding(.top, 10)
                    .padding(.trailing, 4)
                    // A push (routed to `.profile`), not a sheet — Profile
                    // is a full screen with its own back chevron, unlike
                    // Program's sheet-presented ⚙ settings.
                    Button {
                        navigate(.profile)
                    } label: {
                        Image(systemName: "person")
                            .sessionFont(15)
                            .foregroundStyle(Theme.faint)
                            .frame(width: 30, height: 30)
                            .overlay { Circle().stroke(Theme.edge, lineWidth: 1) }
                    }
                    .padding(.top, 10)
                    .padding(.trailing, 16)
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
                        } else if sessionVM.phase == .notStarted, let reason = dayOffReasonToday(in: reading) {
                            DayOffCard(reason: reason) { trainAnywayDay = today }
                                .transition(.opacity.combined(with: .move(edge: .top)))
                            CoachWorkoutChoiceButton(date: today, plan: nil)
                        } else if sessionVM.phase == .notStarted {
                            TodayCard(
                                plan: primaryPlan(in: reading),
                                engine: sessionVM,
                                selectedTab: $selectedTab,
                                completedSessions: completedPrimarySessionsToday(in: reading),
                                // One choice (a date override) is not a choice: no picker.
                                visitPicker: reading.visitOffer
                                    .flatMap { $0.choices.count > 1 ? visitPicker(for: $0) : nil }
                            )
                            .transition(.opacity.combined(with: .move(edge: .top)))
                            ForEach(optionalPurposeSections(in: reading)) { section in
                                OptionalPurposePlansSection(
                                    purpose: section.purpose,
                                    plans: section.plans,
                                    engine: sessionVM,
                                    selectedTab: $selectedTab
                                )
                                .transition(.opacity.combined(with: .move(edge: .top)))
                            }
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
                            upcomingWorkouts: ProgramLibrary.upcomingScheduledWorkouts(store: programStore),
                            sessionVM: sessionVM
                        )
                    }
                    .padding(12)
                    .appMotion(.stateChange, value: sessionVM.phase)
                }
            }
            .background(Theme.bg)
            .preferredColorScheme(.dark)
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
