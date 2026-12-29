import Foundation
import SwiftData
import Observation
import WorkoutCore

/// Deterministic fixture builders for every screen the app can render —
/// the ONE place that seeds representative data for a screen without a
/// user having actually lived through it. Lives here (not the app
/// target) so any headless test, or any tool that renders these screens,
/// can build the exact same fixtures without a duplicate implementation
/// to drift.
///
/// Every builder takes its `ModelContext`/`ProgramProgressStore` as a
/// parameter rather than reaching for a singleton or `@Environment` — this
/// type has no view-hierarchy dependency at all, so it's usable from a
/// SwiftUI `View`, an `#Preview`, or a plain test.
@MainActor
public enum DesignFixtures {

    /// The day the README pictures treat as today: the latest day, up to
    /// `date`, that the running program has lifting on.
    public static func readmeToday(programStore: ProgramProgressStore, upTo date: Date = .now) -> Date {
        let calendar = Calendar.mondayFirst
        let morning = calendar.date(bySettingHour: 9, minute: 0, second: 0, of: date) ?? date
        for back in 0..<7 {
            guard let day = calendar.date(byAdding: .day, value: -back, to: morning) else { continue }
            if ProgramLibrary.scheduledDay(on: day, store: programStore)?.category == .strength { return day }
        }
        return morning
    }

    /// Seeds the history behind the README pictures: two full weeks of the
    /// running program and this week up to `today`, each session walked
    /// through the real engine, with a ride at the end of each week. Every
    /// row is a logged outcome. `includingToday` also logs today's session.
    public static func seedReadmeHistoryFixture(
        modelContext: ModelContext,
        programStore: ProgramProgressStore,
        today: Date,
        includingToday: Bool
    ) {
        let existing = (try? modelContext.fetch(FetchDescriptor<WorkoutSession>())) ?? []
        guard existing.isEmpty else { return }

        let calendar = Calendar.mondayFirst
        let currentWeek = today.mondayWeekStart(using: calendar)
        let programStart = calendar.date(byAdding: .day, value: -14, to: currentWeek) ?? currentWeek
        programStore.setStartDate(programStart, for: ProgramLibrary.activePlanID(store: programStore))

        for offset in 0..<21 {
            guard let morning = calendar.date(byAdding: .day, value: offset, to: programStart),
                  let date = calendar.date(bySettingHour: 7, minute: 0, second: 0, of: morning)
            else { continue }
            let isToday = calendar.isDate(date, inSameDayAs: today)
            if calendar.startOfDay(for: date) > calendar.startOfDay(for: today) { break }
            let week = offset / 7
            if offset % 7 == 6 || (isToday && includingToday) {
                seedReadmeCardioSession(on: date.addingTimeInterval(3_600), week: week, modelContext: modelContext)
            }
            if isToday && !includingToday { continue }
            guard let day = ProgramLibrary.scheduledDay(on: date, store: programStore), day.category == .strength,
                  let plan = ProgramLibrary.plan(dayID: day.id, on: date, store: programStore)
            else { continue }
            let clock = ManualClock(now: date)
            let engine = SessionEngine(clock: clock, programStore: programStore, announcer: SilentAnnouncer())
            engine.modelContext = modelContext
            guard engine.start(plan: plan) else { continue }
            walkReadmeSession(engine, clock: clock, week: week)
            _ = engine.finish()
        }

        seedReadmeBodyWeightHistory(
            modelContext: modelContext,
            programStore: programStore,
            anchorDate: today
        )
        try? modelContext.save()
    }

    /// Logs up to `setLimit` work sets of the running session. Each rest
    /// between them runs out, or is skipped after a moment with `skipRests`.
    public static func walkReadmeSession(
        _ engine: SessionEngine,
        clock: ManualClock,
        week: Int,
        setLimit: Int = .max,
        missing: Set<Int> = [],
        beating: Set<Int> = [],
        skipRests: Bool = false
    ) {
        var logged = 0
        var exercises: [String] = []
        func log(_ item: PlannedItem) {
            let exercise = engine.exercise(for: item)
            let id = exercise?.id ?? ""
            if !exercises.contains(id) { exercises.append(id) }
            let position = exercises.firstIndex(of: id) ?? 0
            let target = engine.target(for: item)
            var reps = target.effortValue
            if reps == nil, case .effort(let range, _) = item.prescription {
                reps = Double(min(range.upperBound, range.lowerBound + 1 + week))
            }
            for field in engine.targets.loadFields(for: item, exercise: exercise) where !field.isOptional {
                let load = target.loadValue ?? readmeStartingLoad(id) + Double(week) * 5
                engine.setLoad(load, field: field.id, for: item.id)
            }
            let change: Double = missing.contains(position) ? -1 : beating.contains(position) ? 1 : 0
            engine.setEffort((reps ?? 8) + change, for: item.id)
            engine.confirmEntry(for: item)
            logged += 1
        }

        var steps = 0
        while engine.phase != .complete, engine.phase != .notStarted, logged < setLimit, steps < 200 {
            steps += 1
            if case .stations(_, let indices) = engine.currentGroup, let state = engine.state {
                clock.advance(by: 4 * 60)
                for index in indices {
                    if let item = state.plan.items[safe: index] { log(item) }
                }
            } else if engine.phase == .exercise, let item = engine.currentItem,
                      item.role == .work, item.prescription.isLoggedEffortShaped {
                clock.advance(by: 40)
                log(item)
            } else if engine.phase == .rest, !skipRests {
                runOutRest(engine, clock: clock)
            } else {
                clock.advance(by: 70)
                engine.skipCurrentStep()
            }
        }
    }

    /// Lets the running rest count down to the next step.
    public static func runOutRest(_ engine: SessionEngine, clock: ManualClock) {
        clock.advance(by: TimeInterval(engine.restTotalSeconds + 1))
        engine.tick()
    }

    private static func readmeStartingLoad(_ exerciseID: String) -> Double {
        let loads: [String: Double] = [
            "bb-barbell-bench-press": 135,
            "incline-dumbbell-press": 45,
            "bb-seated-dumbbell-shoulder-press": 35,
            "bb-dumbbell-lateral-raise": 15,
            "bb-cable-pressdown": 40,
            "lat-pulldown": 110,
            "bb-seated-cable-row": 100,
            "bb-reverse-pec-deck": 70,
            "bb-dumbbell-curl": 25,
            "bb-dumbbell-shrug": 60,
            "barbell-back-squat": 165,
            "bb-romanian-deadlift": 135,
            "barbell-romanian-deadlift": 135,
        ]
        return loads[exerciseID] ?? 40
    }

    private static func seedReadmeCardioSession(
        on date: Date,
        week: Int,
        modelContext: ModelContext
    ) {
        let session = WorkoutSession(
            date: date,
            planID: "ride",
            workoutName: "Easy Ride",
            workoutCategory: .cardio,
            planVersion: 1
        )
        session.durationSeconds = 40 * 60
        session.isComplete = true
        session.averageHeartRate = 129
        session.heartRateSamples = [
            HeartRateSample(elapsedSeconds: 600, bpm: 124),
            HeartRateSample(elapsedSeconds: 1_800, bpm: 130),
            HeartRateSample(elapsedSeconds: 2_400, bpm: 133),
        ]
        let watts = 122 + week * 9
        let log = CardioSessionLog(
            date: date,
            planID: "ride",
            workoutName: "Easy Ride",
            totalDurationSeconds: 40 * 60,
            mainPhaseDurationSeconds: 34 * 60,
            averageHeartRate: 129,
            source: .watch,
            readings: [
                CardioMetricReading(
                    elapsedSeconds: 600,
                    phaseID: "base-ride-main-set",
                    phaseName: "Main Set",
                    resistance: 36 + week,
                    cadence: 84,
                    wattage: watts - 4,
                    heartRate: 127,
                    heartRateZoneIndex: 2
                ),
                CardioMetricReading(
                    elapsedSeconds: 1_800,
                    phaseID: "base-ride-main-set",
                    phaseName: "Main Set",
                    resistance: 38 + week,
                    cadence: 86,
                    wattage: watts + 4,
                    heartRate: 131,
                    heartRateZoneIndex: 2
                ),
            ],
            heartRateSamples: session.heartRateSamples,
            zoneSamples: [
                HeartRateZoneSample(
                    elapsedSeconds: 2_400,
                    zoneCount: 5,
                    currentZoneIndex: 2,
                    durations: [120, 1_920, 360, 0, 0]
                ),
            ]
        )
        log.session = session
        session.cardioLogs = [log]
        modelContext.insert(session)
        modelContext.insert(log)
    }

    private static func seedReadmeBodyWeightHistory(
        modelContext: ModelContext,
        programStore: ProgramProgressStore,
        anchorDate: Date
    ) {
        let calendar = Calendar.mondayFirst
        let programStart = programStore.startDate(for: ProgramLibrary.planID)
        let firstDate = calendar.date(byAdding: .day, value: -2, to: programStart) ?? programStart
        let middleDate = calendar.date(byAdding: .day, value: 8, to: programStart) ?? programStart
        modelContext.insert(BodyWeightEntry(
            date: firstDate,
            weight: LoggedWeight(value: 70, unit: .kg),
            source: .loggedHere
        ))
        modelContext.insert(BodyWeightEntry(
            date: middleDate,
            weight: LoggedWeight(value: 69.5, unit: .kg),
            source: .health,
            healthKitUUID: UUID().uuidString,
            healthKitWriteBackComplete: true
        ))
        modelContext.insert(BodyWeightEntry(
            date: anchorDate,
            weight: LoggedWeight(value: 69, unit: .kg),
            source: .loggedHere
        ))
    }

    /// A finished session of the running program's latest lifting day, after
    /// last week's exposure of the same day, so the summary has history to
    /// judge against: most targets met, one lift beaten and one missed.
    public static func makeCompletedSessionVM(modelContext: ModelContext, anchorDate: Date = .now) -> SessionEngine {
        let store = ProgramProgressStore(backing: InMemoryProgramProgressBacking())
        let today = readmeToday(programStore: store, upTo: anchorDate)
        let calendar = Calendar.mondayFirst
        let lastWeek = calendar.date(byAdding: .day, value: -7, to: today) ?? today
        store.setStartDate(lastWeek.mondayWeekStart(using: calendar), for: ProgramLibrary.activePlanID(store: store))

        func session(on date: Date) -> (SessionEngine, ManualClock) {
            let clock = ManualClock(now: date)
            let engine = SessionEngine(clock: clock, programStore: store, announcer: SilentAnnouncer())
            engine.modelContext = modelContext
            if let day = ProgramLibrary.scheduledDay(on: date, store: store),
               let plan = ProgramLibrary.plan(dayID: day.id, on: date, store: store) {
                _ = engine.start(plan: plan)
            }
            return (engine, clock)
        }

        let (baseline, baselineClock) = session(on: lastWeek)
        walkReadmeSession(baseline, clock: baselineClock, week: 1)
        _ = baseline.finish()

        let (engine, clock) = session(on: today)
        walkReadmeSession(engine, clock: clock, week: 2, missing: [3], beating: [0], skipRests: true)
        return engine
    }

    /// A run of assisted chin-up sessions with decreasing assistance over
    /// several weeks, so the "% of a bodyweight single" milestone and the
    /// dots+line e1RM chart both have something real to show — the
    /// effective-load continuum (`bodyweight − assistance + added`)
    /// climbing toward bodyweight.
    public static func makeChinUpMilestoneFixture(referenceDate: Date = .now) -> [LoggedSet] {
        let assistanceByWeek: [Double] = [50, 40, 30, 20, 10, 0]
        return assistanceByWeek.enumerated().map { index, assistance in
            let date = referenceDate.addingTimeInterval(TimeInterval(-(assistanceByWeek.count - index) * 7 * 86_400))
            var fields: [LoggedSetField] = [.number(id: LoggedSetField.repsID, label: "reps", value: 6)]
            if assistance > 0 {
                fields.append(.weight(id: LoggedSetField.assistanceLoadID, label: "assist", value: assistance, unit: .kg, contributesToTotalLoad: false))
            }
            return LoggedSet(
                date: date,
                exerciseID: "pull-up",
                exerciseName: "Assisted Chin-Up - Pronated Grip",
                patternID: "vertical-pull",
                pattern: "Vertical Pull",
                fields: fields
            )
        }
    }

    /// A squat pattern's history across two real
    /// sessions — properly linked `WorkoutSession` → `WorkoutRound` →
    /// `LoggedSet` object graphs (never inserted into a `ModelContext`;
    /// `PatternDetailView`/`ExerciseHistoryView` both just read the plain
    /// `[LoggedSet]` array and follow `.round?.session` in memory, the
    /// same as `makeChinUpMilestoneFixture` above) — so a rendered
    /// session-grouped history cards have something real to group,
    /// rather than rendering an empty state or the standalone-set
    /// fallback path.
    public static func makeSessionGroupedHistoryFixture(referenceDate: Date = .now) -> [LoggedSet] {
        func set(date: Date, load: Double, reps: Double) -> LoggedSet {
            LoggedSet(
                date: date,
                exerciseID: "barbell-back-squat",
                exerciseName: "Barbell Back Squat",
                patternID: "squat",
                pattern: "Squat",
                fields: [
                    .weight(id: LoggedSetField.totalLoadID, label: "load", value: load, unit: .lbs),
                    .number(id: LoggedSetField.repsID, label: "reps", value: reps),
                ]
            )
        }

        let olderDate = referenceDate.addingTimeInterval(-7 * 86_400)
        let olderSession = WorkoutSession(
            date: olderDate,
            planID: "monday",
            workoutName: "Rack / DB Giant Set",
            workoutCategory: .strength,
            planVersion: 1
        )
        let olderRoundOne = WorkoutRound(roundNumber: 1, startedAt: olderDate)
        let olderRoundOneSet = set(date: olderDate, load: 185, reps: 6)
        olderRoundOneSet.round = olderRoundOne
        olderRoundOne.sets = [olderRoundOneSet]
        olderRoundOne.session = olderSession

        let olderRoundTwo = WorkoutRound(roundNumber: 2, startedAt: olderDate)
        let olderRoundTwoSet = set(date: olderDate, load: 185, reps: 5)
        olderRoundTwoSet.round = olderRoundTwo
        olderRoundTwo.sets = [olderRoundTwoSet]
        olderRoundTwo.session = olderSession
        olderSession.rounds = [olderRoundOne, olderRoundTwo]

        let newerSession = WorkoutSession(
            date: referenceDate,
            planID: "monday",
            workoutName: "Rack / DB Giant Set",
            workoutCategory: .strength,
            planVersion: 1
        )
        let newerRoundOne = WorkoutRound(roundNumber: 1, startedAt: referenceDate)
        let newerRoundOneSet = set(date: referenceDate, load: 190, reps: 6)
        newerRoundOneSet.round = newerRoundOne
        newerRoundOne.sets = [newerRoundOneSet]
        newerRoundOne.session = newerSession

        let newerRoundTwo = WorkoutRound(roundNumber: 2, startedAt: referenceDate)
        let newerRoundTwoSet = set(date: referenceDate, load: 190, reps: 5)
        newerRoundTwoSet.round = newerRoundTwo
        newerRoundTwo.sets = [newerRoundTwoSet]
        newerRoundTwo.session = newerSession
        newerSession.rounds = [newerRoundOne, newerRoundTwo]

        return [olderRoundOneSet, olderRoundTwoSet, newerRoundOneSet, newerRoundTwoSet]
    }

    /// Seeds a small, realistic mixed-provenance body-weight history
    /// directly into the model context — one `.health`-sourced entry
    /// (standing in for a genuine HealthKit import) and two `.loggedHere`
    /// entries, spanning the program's own start date. Idempotent-by-
    /// convention only if the caller checks emptiness first; this itself
    /// always inserts.
    public static func seedMixedProvenanceBodyWeightFixture(modelContext: ModelContext, programStore: ProgramProgressStore, anchorDate: Date = .now) {
        let calendar = Calendar.mondayFirst
        let start = calendar.date(byAdding: .day, value: -20, to: anchorDate) ?? anchorDate
        programStore.setStartDate(start, for: ProgramLibrary.planID)
        let firstEntryDate = calendar.date(byAdding: .day, value: -2, to: start) ?? start
        let midEntryDate = calendar.date(byAdding: .day, value: 10, to: start) ?? start
        modelContext.insert(BodyWeightEntry(
            date: firstEntryDate,
            weight: LoggedWeight(value: 70, unit: .kg),
            source: .loggedHere
        ))
        modelContext.insert(BodyWeightEntry(
            date: midEntryDate,
            weight: LoggedWeight(value: 69.5, unit: .kg),
            source: .health,
            healthKitUUID: UUID().uuidString,
            healthKitWriteBackComplete: true
        ))
        modelContext.insert(BodyWeightEntry(
            date: anchorDate,
            weight: LoggedWeight(value: 69, unit: .kg),
            source: .loggedHere
        ))
        try? modelContext.save()
    }

    /// A live giant-set station engine — for a strength-context
    /// entry-sheet cell/screenshot.
    public static func makeStrengthScreenshotVM(anchorDate: Date = .now) -> SessionEngine {
        let engine = SessionEngine(announcer: SilentAnnouncer())
        _ = engine.start(plan: ProgramBlueprints.monday.plan(at: ProgramClock(anchorDate: anchorDate).position(on: anchorDate)))
        return engine
    }

    /// A mobility session driven a few steps in — past the opening
    /// timed exercise and round 1's first exercise — so the unified rail
    /// shows one completed drill row, a rest row, and the current
    /// tempo-driven row together.
    public static func makeMidCircuitScreenshotVM(anchorDate: Date = .now) -> SessionEngine {
        let engine = SessionEngine(announcer: SilentAnnouncer())
        _ = engine.start(plan: ProgramBlueprints.tuesday.plan(at: ProgramClock(anchorDate: anchorDate).position(on: anchorDate)))
        engine.skipCurrentStep()
        for _ in 0..<4 {
            if let item = engine.currentItem {
                engine.completeTempoItem(item)
            }
        }
        return engine
    }

    /// A ride engine parked on the Main Set timed exercise — matching
    /// `RootView`'s `SYNTHETIC_HEART_RATE_BPM` screenshot branch (start,
    /// then advance past the HR-less easy start onto the block with a
    /// `heartRateRange`).
    public static func makeMidRideScreenshotVM(anchorDate: Date = .now) -> SessionEngine {
        let engine = SessionEngine(announcer: SilentAnnouncer())
        _ = engine.start(plan: ProgramBlueprints.sunday.plan(at: ProgramClock(anchorDate: anchorDate).position(on: anchorDate)))
        engine.skipCurrentStep()
        return engine
    }

    /// The ONE engine-level walk-to-completion — fixtures and any test
    /// that drives a bare engine share this loop instead of growing
    /// private copies. `beforeRound` runs once per stations round (a
    /// `ManualClock` advance, typically); `fillStation` receives the
    /// station's position in its round.
    @MainActor
    public static func drive(
        _ engine: SessionEngine,
        beforeRound: (() -> Void)? = nil,
        fillStation: (Int, SessionEngine, PlannedItem) -> Void
    ) {
        var guardCounter = 0
        while engine.phase != .complete, guardCounter < 200 {
            guardCounter += 1
            switch engine.phase {
            case .superset:
                guard case .stations(_, let indices) = engine.currentGroup, let state = engine.state else { continue }
                beforeRound?()
                for (offset, index) in indices.enumerated() {
                    guard let item = state.plan.items[safe: index] else { continue }
                    fillStation(offset, engine, item)
                    engine.confirmEntry(for: item)
                }
            case .exercise, .rest, .timed:
                engine.skipCurrentStep()
            case .notStarted, .complete:
                return
            }
        }
    }

    /// A loaded drill with a tempo where the catalog has one.
    private static var crossContextExercise: Exercise {
        Catalog.exercises.first { $0.tempo != nil && $0.tracksWeight }
            ?? Catalog.exercises.first { $0.tracksWeight }!
    }

    /// Two independent throwaway engines rendering the exact same
    /// exercise ("loaded tempo = timer + load pill") once as a live giant-set station and once as a live
    /// mobility-circuit item — the cross-context proof that a row's
    /// controls come from the exercise alone, never from category.
    public static func makeCrossContextStrengthVM() -> SessionEngine {
        let engine = SessionEngine(announcer: SilentAnnouncer())
        let exercise = crossContextExercise
        let plan = SessionPlan(
            dayID: "design-wall-cross-context-strength",
            dayName: "Wall Cross-Context Strength",
            category: .strength,
            wave: 1,
            isTestWeek: false,
            roundStyle: .stations,
            items: [
                PlannedItem(
                    id: "wall-cross-strength-r1",
                    round: 1,
                    role: .work,
                    slotID: "wall-cross",
                    exerciseID: exercise.id,
                    exerciseName: exercise.name,
                    prescription: .effort(reps: 6...8, note: nil)
                ),
            ]
        )
        _ = engine.start(plan: plan)
        return engine
    }

    public static func makeCrossContextMobilityVM() -> SessionEngine {
        let engine = SessionEngine(announcer: SilentAnnouncer())
        let exercise = crossContextExercise
        let plan = SessionPlan(
            dayID: "design-wall-cross-context-mobility",
            dayName: "Wall Cross-Context Mobility",
            category: .mobility,
            wave: 1,
            isTestWeek: false,
            roundStyle: .circuit,
            items: [
                PlannedItem(
                    id: "wall-cross-mobility-r1",
                    round: 1,
                    role: .work,
                    slotID: "wall-cross-m",
                    exerciseID: exercise.id,
                    exerciseName: exercise.name,
                    prescription: .tempo
                ),
            ]
        )
        _ = engine.start(plan: plan)
        return engine
    }
}
