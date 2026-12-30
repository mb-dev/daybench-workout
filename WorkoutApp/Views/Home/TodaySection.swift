import Observation
import SwiftUI
import WorkoutCore
import WorkoutFlow

/// Which of the offered workouts the person picked today. Home and the
/// Session tab read the same pick; it is good for its day only and is
/// never logged or written to the program store.
@MainActor
@Observable
final class TodayPick {
    static let shared = TodayPick()

    private var picked: (day: Date, dayID: String)?

    func dayID(for offer: VisitOffer, on today: Date) -> String {
        guard let picked, Calendar.mondayFirst.isDate(picked.day, inSameDayAs: today),
              offer.choices.contains(where: { $0.dayID == picked.dayID })
        else { return offer.offeredDayID }
        return picked.dayID
    }

    func pick(_ dayID: String, on today: Date) {
        picked = (today, dayID)
    }
}

/// Everything a screen says about today, read from the log and the program
/// once per redraw. Home and the Session tab build the same one, so they
/// cannot disagree.
@MainActor
struct TodayReading {
    let today: Date
    let ledger: ExposureLedger
    let offer: TodayOffer?
    /// Only when the program offers its days by visit, with a real choice.
    let visitOffer: VisitOffer?
    /// What Start runs, with the day the person picked instead.
    let start: SessionPlan?
    /// Workouts logged today, newest first. An easy walk is not one of them.
    let done: [WorkoutSession]
    let extras: [String: [SessionPlan]]

    init(sessions: [WorkoutSession], engine: SessionEngine) {
        let today = engine.clock.now()
        let store = engine.programStore
        let log = TrainingLog(sessions: sessions)
        let ledger = log.ledger
        self.today = today
        self.ledger = ledger
        offer = ProgramLibrary.todayOffer(on: today, ledger: ledger, store: store, overrides: .shared)
        let visit = ProgramLibrary.visitOffer(on: today, ledger: ledger, store: store)
        visitOffer = visit.flatMap { $0.choices.count > 1 ? $0 : nil }
        extras = ProgramLibrary.todayPlans(on: today, ledger: ledger, store: store, overrides: .shared)
            .listedOptionalByPurpose

        var start = offer?.start
        if let visit, offer?.kind == .workout {
            let picked = TodayPick.shared.dayID(for: visit, on: today)
            if picked != visit.offeredDayID,
               let plan = ProgramLibrary.plan(dayID: picked, on: today, store: store, overrides: .shared) {
                start = plan
            }
        }
        self.start = start
        let program = ProgramLibrary.activeProgram(store: store)
        done = log.workouts(on: today).filter { session in
            program?.day(id: session.planID).map { program?.isRestDay($0) != true } ?? true
        }
    }

    /// Today's own workout still stands to be done: nothing of its kind was
    /// logged today.
    var isWorkoutOpen: Bool {
        guard let offer, !offer.isRestDay, let start else { return false }
        if offer.kind == .firstWorkout { return done.isEmpty }
        return !done.contains { $0.workoutCategoryRawValue == start.category.rawValue }
    }
}

/// The top of Home and of the Session tab while no workout runs: what was
/// done today, what today offers, and what comes next.
struct TodaySection: View {
    let reading: TodayReading
    var engine: SessionEngine
    @Binding var selectedTab: AppTab

    var body: some View {
        if !reading.done.isEmpty {
            DoneTodayCard(
                sessions: reading.done,
                nextText: reading.isWorkoutOpen ? nil : reading.offer?.nextText(from: reading.today)
            )
        }
        if let unfinished = engine.unfinishedWorkout {
            UnfinishedWorkoutCard(workout: unfinished, engine: engine)
        } else if reading.isWorkoutOpen, let plan = reading.start {
            TodayCard(
                plan: plan,
                engine: engine,
                selectedTab: $selectedTab,
                isFirstWorkout: reading.offer?.kind == .firstWorkout,
                visitPicker: visitPicker
            )
        } else if reading.done.isEmpty, let offer = reading.offer {
            RestDayCard(offer: offer, today: reading.today, engine: engine, selectedTab: $selectedTab)
        }
        ForEach(reading.extras.sorted { $0.key < $1.key }, id: \.key) { purpose, plans in
            OptionalPurposePlansSection(purpose: purpose, plans: plans, engine: engine, selectedTab: $selectedTab)
        }
    }

    private var visitPicker: VisitPicker? {
        guard let offer = reading.visitOffer else { return nil }
        let today = reading.today
        return VisitPicker(
            offer: offer,
            titles: Dictionary(uniqueKeysWithValues: offer.choices.compactMap { choice in
                ProgramLibrary.plan(dayID: choice.dayID, on: today, store: engine.programStore, overrides: .shared)
                    .map { (choice.dayID, $0.dayTitle) }
            }),
            selectedDayID: TodayPick.shared.dayID(for: offer, on: today),
            onSelect: { TodayPick.shared.pick($0, on: today) }
        )
    }
}

/// A workout the app was closed in. It stands where Start would be until it
/// goes on or ends.
struct UnfinishedWorkoutCard: View {
    let workout: ResumeOffer
    var engine: SessionEngine
    @Environment(\.navigate) private var navigate

    var body: some View {
        Card(.tile) {
            VStack(alignment: .leading, spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("\(workout.title) is not finished")
                        .sessionFont(17, weight: .semibold)
                        .foregroundStyle(Theme.ink)
                    if workout.setCount > 0 {
                        Text("\(workout.setCount) set\(workout.setCount == 1 ? "" : "s")")
                            .sessionFont(13)
                            .foregroundStyle(Theme.dim)
                    }
                }
                CTAButton(title: "Continue", icon: "play.fill") {
                    navigate(.workoutSessionDetail(sessionID: workout.sessionID))
                }
                .accessibilityIdentifier("continue-workout")
                CTAButton(title: "End workout", rank: .second) { engine.declineResumeOffer() }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityIdentifier("unfinished-workout")
    }
}

/// "Done today: Pull ✓ 16 sets", from the log.
struct DoneTodayCard: View {
    let sessions: [WorkoutSession]
    let nextText: String?
    @Environment(\.navigate) private var navigate

    var body: some View {
        Card(.tile) {
            VStack(alignment: .leading, spacing: 12) {
                ForEach(sessions, id: \.id) { session in
                    VStack(alignment: .leading, spacing: 10) {
                        VStack(alignment: .leading, spacing: 3) {
                            WrapRow {
                                Text("Done today: \(session.displayName)")
                                    .sessionFont(17, weight: .semibold)
                                    .foregroundStyle(Theme.ink)
                                Image(systemName: "checkmark")
                                    .sessionFont(15, weight: .bold)
                                    .foregroundStyle(Theme.beat)
                                    .accessibilityHidden(true)
                            }
                            Text(HomeSessionDisplay.doneDetail(for: session))
                                .sessionFont(13)
                                .foregroundStyle(Theme.dim)
                        }
                        CTAButton(title: "See workout", rank: .second) {
                            navigate(.workoutSessionDetail(sessionID: session.id))
                        }
                        .accessibilityIdentifier("see-workout")
                    }
                }
                if let nextText {
                    Text(nextText)
                        .sessionFont(14)
                        .foregroundStyle(Theme.ink)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityIdentifier("done-today")
    }
}

/// A day without a workout in the plan. The program's own rest day offers
/// the next workout first; a rest day somebody chose stays one, and
/// training anyway is the quiet button.
struct RestDayCard: View {
    let offer: TodayOffer
    let today: Date
    var engine: SessionEngine
    @Binding var selectedTab: AppTab

    private var isChosen: Bool {
        if case .chosenRest = offer.kind { return true }
        return false
    }

    private var lines: [String] {
        var lines: [String] = []
        switch offer.kind {
        case .chosenRest(let reason?): lines.append(reason)
        case .rest(let done?): lines.append("\(done.workout) is already done, \(TodayOffer.dayWord(done.date, from: today)).")
        default: break
        }
        if let next = offer.nextText(from: today) { lines.append(next) }
        return lines
    }

    var body: some View {
        Card(.tile) {
            VStack(alignment: .leading, spacing: 10) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Rest day")
                        .sessionFont(17, weight: .semibold)
                        .foregroundStyle(Theme.ink)
                    ForEach(lines, id: \.self) { line in
                        Text(line)
                            .sessionFont(14)
                            .foregroundStyle(Theme.dim)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                if let start = offer.start {
                    WorkoutStartButton(
                        plan: start, engine: engine, selectedTab: $selectedTab,
                        title: "Start \(start.dayTitle) now", rank: isChosen ? .quiet : .main
                    )
                }
                if let walk = offer.restDayWork {
                    WorkoutStartButton(
                        plan: walk, engine: engine, selectedTab: $selectedTab,
                        title: Self.title(of: walk), rank: .quiet, identifier: "start-rest-day-work"
                    )
                }
                CoachWorkoutChoiceButton(date: today, plan: nil)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityIdentifier("rest-day")
    }

    /// "Easy walk, 20 min".
    static func title(of plan: SessionPlan) -> String {
        let name = plan.lineupNames.first ?? plan.dayTitle
        let seconds = plan.timedExerciseIDs.reduce(0) { $0 + (Catalog.exercise(id: $1)?.durationSeconds ?? 0) }
        return seconds >= 60 && !name.contains("min") ? "\(name), \(seconds / 60) min" : name
    }
}
