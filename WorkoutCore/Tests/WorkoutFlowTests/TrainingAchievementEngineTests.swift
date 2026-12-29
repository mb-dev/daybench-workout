import XCTest
import SwiftData
@testable import WorkoutFlow
@testable import WorkoutCore

@MainActor
final class TrainingAchievementEngineTests: XCTestCase {
    private func makeContext() throws -> ModelContext {
        let container = try ModelContainer(
            for: WorkoutSession.self, WorkoutRound.self, LoggedSet.self,
            CardioSessionLog.self, BodyWeightEntry.self, WorkoutActivityTiming.self,
            SessionTargetSnapshot.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        return ModelContext(container)
    }

    private func session(
        context: ModelContext,
        date: Date,
        planID: String = "monday",
        duration: Int = 1_800,
        sets: [LoggedSet]
    ) throws -> WorkoutSession {
        let plan = SessionPlan(
            dayID: planID,
            dayName: "Monday",
            category: .strength,
            wave: 1,
            isTestWeek: false,
            roundStyle: .stations,
            items: []
        )
        let session = WorkoutSession(date: date, plan: plan)
        session.durationSeconds = duration
        session.isComplete = true
        let round = WorkoutRound(roundNumber: 1, startedAt: date)
        round.session = session
        round.sets = sets
        session.rounds = [round]
        sets.forEach { $0.round = round }
        context.insert(session)
        context.insert(round)
        sets.forEach(context.insert)
        try context.save()
        return session
    }

    private func strengthSet(
        date: Date,
        load: Double,
        reps: Int,
        itemID: String = UUID().uuidString
    ) -> LoggedSet {
        LoggedSet(
            date: date,
            exerciseID: "barbell-back-squat",
            exerciseName: "Barbell Back Squat",
            plannedItemID: itemID,
            patternID: "squat",
            pattern: "Squat",
            fields: [
                .weight(id: LoggedSetField.totalLoadID, label: "load", value: load, unit: .lbs),
                .number(id: LoggedSetField.repsID, label: "reps", value: Double(reps)),
            ]
        )
    }

    func testStrengthSessionRecognizesLoadRepRangeRepAndEstimatedStrengthRecords() throws {
        let context = try makeContext()
        let priorDate = Date(timeIntervalSince1970: 1_000_000)
        let currentDate = priorDate.addingTimeInterval(7 * 86_400)
        _ = try session(context: context, date: priorDate, sets: [strengthSet(date: priorDate, load: 135, reps: 8)])
        let current = try session(context: context, date: currentDate, sets: [
            strengthSet(date: currentDate, load: 155, reps: 8),
            strengthSet(date: currentDate, load: 135, reps: 10),
        ])

        let kinds = Set(TrainingAchievementEngine.personalRecords(session: current, context: context).map(\.kind))
        XCTAssertTrue(kinds.contains(.heaviestLoad))
        XCTAssertTrue(kinds.contains(.repRangeRecord))
        XCTAssertTrue(kinds.contains(.moreReps))
        XCTAssertTrue(kinds.contains(.estimatedStrength))
    }

    func testCompletionProgressUsesHeaviestSetInsteadOfHighestEstimatedStrengthSet() throws {
        let context = try makeContext()
        let priorDate = Date(timeIntervalSince1970: 1_000_000)
        let currentDate = priorDate.addingTimeInterval(7 * 86_400)
        _ = try session(context: context, date: priorDate, sets: [
            strengthSet(date: priorDate, load: 40, reps: 12),
            strengthSet(date: priorDate, load: 45, reps: 6),
        ])
        let current = try session(context: context, date: currentDate, sets: [
            strengthSet(date: currentDate, load: 45, reps: 12),
            strengthSet(date: currentDate, load: 50, reps: 6),
        ])

        let comparison = try XCTUnwrap(
            CompletedWorkoutProgressEngine.comparisons(
                session: current,
                targetSnapshots: [],
                context: context,
                unit: .lbs
            ).first
        )

        XCTAssertEqual(comparison.actualText, "50 lbs x 6 reps")
        XCTAssertEqual(comparison.previousText, "45 lbs x 6 reps")
        XCTAssertEqual(comparison.progressText, "+5 lbs at the same or more reps")
    }

    func testExerciseRecordBookKeepsIndependentFiveEightAndTenRepRecords() {
        let date = Date(timeIntervalSince1970: 1_000_000)
        let records = ExercisePersonalRecordEngine.records(
            sets: [
                strengthSet(date: date, load: 175, reps: 5),
                strengthSet(date: date, load: 155, reps: 8),
                strengthSet(date: date, load: 135, reps: 10),
                strengthSet(date: date, load: 135, reps: 12),
            ],
            bodyWeightEntries: [],
            unit: .lbs
        )

        XCTAssertEqual(records.repRangeLoads.map(\.reps), [5, 8, 10])
        XCTAssertEqual(records.repRangeLoads.map(\.load), [175, 155, 135])
        XCTAssertTrue(records.repsAtLoads.contains { $0.load == 135 && $0.reps == 12 })
    }

    func testAssistedExerciseRecognizesLessAssistance() throws {
        let context = try makeContext()
        let priorDate = Date(timeIntervalSince1970: 1_000_000)
        let currentDate = priorDate.addingTimeInterval(7 * 86_400)
        func assisted(date: Date, assistance: Double) -> LoggedSet {
            LoggedSet(
                date: date,
                exerciseID: "assisted-pull-up",
                exerciseName: "Assisted Pull-Up",
                patternID: "vertical-pull",
                pattern: "Vertical Pull",
                fields: [
                    .weight(id: LoggedSetField.assistanceLoadID, label: "assist", value: assistance, unit: .lbs, contributesToTotalLoad: false),
                    .number(id: LoggedSetField.repsID, label: "reps", value: 8),
                ]
            )
        }
        _ = try session(context: context, date: priorDate, sets: [assisted(date: priorDate, assistance: 50)])
        let current = try session(context: context, date: currentDate, sets: [assisted(date: currentDate, assistance: 40)])

        XCTAssertTrue(TrainingAchievementEngine.personalRecords(session: current, context: context).contains { $0.kind == .leastAssistance })
    }

    func testLiveEngineCoversProgressDurationAndFirstTimeFamilies() {
        let date = Date(timeIntervalSince1970: 1_000_000)
        let priorSix = strengthSet(date: date, load: 100, reps: 6)
        XCTAssertEqual(
            LiveTrainingAchievementEngine.win(
                current: strengthSet(date: date, load: 105, reps: 6),
                previous: priorSix,
                history: [priorSix]
            )?.kind,
            .heavierLoad
        )
        XCTAssertEqual(
            LiveTrainingAchievementEngine.win(
                current: strengthSet(date: date, load: 100, reps: 7),
                previous: priorSix,
                history: [priorSix]
            )?.kind,
            .moreReps
        )
        let priorEight = strengthSet(date: date, load: 100, reps: 8)
        XCTAssertEqual(
            LiveTrainingAchievementEngine.win(
                current: strengthSet(date: date, load: 105, reps: 8),
                previous: priorEight,
                history: [priorEight]
            )?.kind,
            .repRangeRecord
        )
        func assisted(_ assistance: Double) -> LoggedSet {
            LoggedSet(
                date: date,
                exerciseID: "assisted-pull-up",
                exerciseName: "Assisted Pull-Up",
                patternID: "vertical-pull",
                pattern: "Vertical Pull",
                fields: [
                    .weight(id: LoggedSetField.assistanceLoadID, label: "assist", value: assistance, unit: .lbs, contributesToTotalLoad: false),
                    .number(id: LoggedSetField.repsID, label: "reps", value: 8),
                ]
            )
        }
        XCTAssertEqual(
            LiveTrainingAchievementEngine.win(
                current: assisted(40),
                previous: assisted(50),
                history: [assisted(50)]
            )?.kind,
            .lessAssistance
        )

        func duration(seconds: Int) -> LoggedSet {
            LoggedSet(
                date: date,
                exerciseID: "plank",
                exerciseName: "Plank",
                patternID: "core",
                pattern: "Core",
                fields: [.number(id: LoggedSetField.repsID, label: "sec", value: Double(seconds))]
            )
        }
        XCTAssertEqual(
            LiveTrainingAchievementEngine.win(
                current: duration(seconds: 45),
                previous: duration(seconds: 30),
                history: [duration(seconds: 30)]
            )?.kind,
            .durationRecord
        )
        // A first exposure is a first-time win, never a record or progress.
        XCTAssertEqual(
            LiveTrainingAchievementEngine.win(
                current: strengthSet(date: date, load: 100, reps: 6),
                previous: nil,
                history: []
            )?.kind,
            .firstTime
        )
    }

    func testLiveEngineRecognizesMobilityControlledDuration() {
        let date = Date(timeIntervalSince1970: 1_000_000)
        func mobility(duration: Int) -> LoggedSet {
            LoggedSet(
                date: date,
                exerciseID: "calf-stretch",
                exerciseName: "Calf Stretch",
                patternID: "ankle-mobility",
                pattern: "Ankle Mobility",
                fields: [.number(id: LoggedSetField.repsID, label: "reps", value: 3)],
                recordedDurations: [duration, duration, duration],
                side: .left,
                targetReps: 3
            )
        }
        let prior = mobility(duration: 5)
        XCTAssertEqual(
            LiveTrainingAchievementEngine.win(
                current: mobility(duration: 7),
                previous: prior,
                history: [prior]
            )?.kind,
            .mobilityRecord
        )
    }

    func testSessionDensityComparesOnlyPriorRunsOfSamePlan() throws {
        let context = try makeContext()
        let priorDate = Date(timeIntervalSince1970: 1_000_000)
        let currentDate = priorDate.addingTimeInterval(7 * 86_400)
        let priorSets = (0..<6).map { _ in strengthSet(date: priorDate, load: 100, reps: 5) }
        let currentSets = (0..<6).map { _ in strengthSet(date: currentDate, load: 100, reps: 5) }
        _ = try session(context: context, date: priorDate, duration: 1_800, sets: priorSets)
        let current = try session(context: context, date: currentDate, duration: 600, sets: currentSets)

        XCTAssertTrue(TrainingAchievementEngine.personalRecords(session: current, context: context).contains { $0.kind == .sessionDensity })
    }

    func testFrozenTargetsCountLoadEffortAndAssistanceDirection() throws {
        let context = try makeContext()
        let date = Date(timeIntervalSince1970: 2_000_000)
        let squat = strengthSet(date: date, load: 140, reps: 8, itemID: "squat-item")
        let assisted = LoggedSet(
            date: date,
            exerciseID: "assisted-pull-up",
            exerciseName: "Assisted Pull-Up",
            plannedItemID: "pull-item",
            patternID: "vertical-pull",
            pattern: "Vertical Pull",
            fields: [
                .weight(id: LoggedSetField.assistanceLoadID, label: "assist", value: 40, unit: .lbs, contributesToTotalLoad: false),
                .number(id: LoggedSetField.repsID, label: "reps", value: 8),
            ]
        )
        let workout = try session(context: context, date: date, sets: [squat, assisted])
        let snapshots = [
            SessionTargetSnapshot(sessionID: workout.id, plannedItemID: "squat-item", exerciseID: squat.exerciseID, loadValue: 135, effortValue: 8, loadFieldID: LoggedSetField.totalLoadID, loadUnit: .lbs, effortUnitLabel: "reps", source: .lastSame),
            SessionTargetSnapshot(sessionID: workout.id, plannedItemID: "pull-item", exerciseID: assisted.exerciseID, loadValue: 45, effortValue: 8, loadFieldID: LoggedSetField.assistanceLoadID, loadUnit: .lbs, effortUnitLabel: "reps", source: .lastSame),
        ]

        XCTAssertEqual(
            TrainingAchievementEngine.targetAttainment(session: workout, snapshots: snapshots),
            WorkoutTargetAttainment(achieved: 2, prescribed: 2)
        )

        let store = ProgramProgressStore(backing: InMemoryProgramProgressBacking(), clock: ManualClock(now: date))
        store.setStartDate(date.mondayWeekStart(), for: ProgramLibrary.planID)
        let wins = TrainingAchievementEngine.completedWins(
            session: workout,
            targetSnapshots: snapshots,
            comparisons: [],
            context: context,
            programStore: store
        )
        XCTAssertTrue(wins.highlights.contains { $0.kind == .allTargets })
    }

    func testCompletedWinsRetainsWhichMovementImprovedAndHow() throws {
        let context = try makeContext()
        let date = Date(timeIntervalSince1970: 2_500_000)
        let workout = try session(
            context: context,
            date: date,
            sets: [strengthSet(date: date, load: 145, reps: 8)]
        )
        let comparison = CompletedExerciseProgress(
            exerciseID: "barbell-back-squat",
            exerciseName: "Barbell Back Squat",
            actualText: "145 lb × 8",
            previousText: "135 lb × 8",
            progressText: "+10 lb at the same or more reps",
            outcome: .improved
        )

        let wins = TrainingAchievementEngine.completedWins(
            session: workout,
            targetSnapshots: [],
            comparisons: [comparison],
            context: context
        )

        XCTAssertEqual(wins.improvedMovementCount, 1)
        XCTAssertEqual(wins.improvedMovements.first?.exerciseName, "Barbell Back Squat")
        XCTAssertEqual(wins.improvedMovements.first?.progressText, "+10 lb at the same or more reps")
    }

    func testAMoveWithNoHistoryIsAFirstTimeWinAndAKnownMoveIsNot() throws {
        let context = try makeContext()
        let priorDate = Date(timeIntervalSince1970: 2_700_000)
        _ = try session(context: context, date: priorDate, sets: [strengthSet(date: priorDate, load: 100, reps: 8)])
        let date = priorDate.addingTimeInterval(7 * 86_400)
        func newMove(_ id: String, _ name: String, after seconds: TimeInterval) -> LoggedSet {
            LoggedSet(
                date: date.addingTimeInterval(seconds), exerciseID: id, exerciseName: name,
                plannedItemID: id, patternID: "squat", pattern: "Squat",
                fields: [.number(id: LoggedSetField.repsID, label: "reps", value: 3)]
            )
        }
        let one = try session(context: context, date: date, sets: [
            strengthSet(date: date, load: 100, reps: 8),
            newMove("home-db-rfe-split-squat", "Split Squat (Home)", after: 60),
            newMove("home-db-rfe-split-squat", "Split Squat (Home)", after: 120),
        ])
        let single = TrainingAchievementEngine.personalRecords(session: one, context: context).filter { $0.kind == .firstTime }
        XCTAssertEqual(single.map(\.title), ["First Split Squat (Home)"])

        let later = date.addingTimeInterval(7 * 86_400)
        let two = try session(context: context, date: later, sets: [
            newMove("home-db-rfe-split-squat", "Split Squat (Home)", after: 7 * 86_400),
            newMove("ring-hamstring-curl", "Ring Hamstring Curl", after: 7 * 86_400 + 120),
            newMove("ring-row", "Ring Row", after: 7 * 86_400 + 60),
        ])
        let grouped = TrainingAchievementEngine.personalRecords(session: two, context: context).filter { $0.kind == .firstTime }
        XCTAssertEqual(grouped.map(\.title), ["2 first-time moves"])
        XCTAssertEqual(grouped.first?.detail, "Ring Row · Ring Hamstring Curl")

        let live = LiveTrainingAchievementEngine.win(current: newMove("x", "Ring Row", after: 0), previous: nil, history: [])
        XCTAssertEqual(live?.kind, .firstTime)
        XCTAssertEqual(live?.detail, "Ring Row")
    }

    func testLiveWinIsRestrainedToOnePerExerciseInDrivenSession() throws {
        let context = try makeContext()
        let priorDate = Date(timeIntervalSince1970: 3_000_000)
        _ = try session(context: context, date: priorDate, sets: [strengthSet(date: priorDate, load: 100, reps: 5)])

        let clock = ManualClock(now: priorDate.addingTimeInterval(7 * 86_400))
        let engine = SessionEngine(
            clock: clock,
            programStore: ProgramProgressStore(backing: InMemoryProgramProgressBacking(), clock: clock),
            announcer: SilentAnnouncer()
        )
        engine.modelContext = context
        let item = PlannedItem(
            id: "set-1", round: 1, role: .work, slotID: "slot",
            exerciseID: "barbell-back-squat", exerciseName: "Barbell Back Squat",
            prescription: .effort(reps: 5...5, note: nil), optional: false
        )
        let plan = SessionPlan(dayID: "monday", dayName: "Monday", category: .strength, wave: 1, isTestWeek: false, roundStyle: .stations, items: [item])
        XCTAssertTrue(engine.start(plan: plan))
        engine.setLoad(110, field: LoggedSetField.totalLoadID, for: item.id)
        engine.setEffort(5, for: item.id)
        engine.confirmEntry(for: item)

        XCTAssertEqual(engine.liveWinSequence, 1)
        XCTAssertEqual(engine.liveWin?.exerciseID, item.exerciseID)
        XCTAssertEqual(engine.setCompletionSequence, 1)
    }

    // MARK: - Timed holds are seconds, never reps

    private func carrySet(date: Date, seconds: Int, side: ExerciseSide? = nil) -> LoggedSet {
        LoggedSet(
            date: date,
            exerciseID: "suitcase-hold-carry",
            exerciseName: "Suitcase Carry",
            plannedItemID: UUID().uuidString,
            patternID: "carry",
            pattern: "Carry / Core",
            fields: [
                .weight(id: LoggedSetField.totalLoadID, label: "load", value: 60, unit: .lbs),
                .number(id: LoggedSetField.repsID, label: "sec", value: Double(seconds)),
            ],
            side: side
        )
    }

    func testATimedHoldIsNeverDescribedInReps() throws {
        let context = try makeContext()
        let priorDate = Date(timeIntervalSince1970: 1_000_000)
        let currentDate = priorDate.addingTimeInterval(7 * 86_400)
        _ = try session(context: context, date: priorDate, sets: [carrySet(date: priorDate, seconds: 8)])
        let current = try session(context: context, date: currentDate, sets: [
            carrySet(date: currentDate, seconds: 10, side: .left),
            carrySet(date: currentDate, seconds: 10, side: .right),
        ])

        let comparison = try XCTUnwrap(
            CompletedWorkoutProgressEngine.comparisons(
                session: current, targetSnapshots: [], context: context, unit: .lbs
            ).first
        )
        XCTAssertEqual(comparison.progressText, "+2 sec at the same load")

        let records = TrainingAchievementEngine.personalRecords(session: current, context: context, unit: .lbs)
        XCTAssertFalse(records.contains { $0.kind == .repRangeRecord }, "10 seconds is not a 10-rep set")
        let hold = try XCTUnwrap(records.first { $0.kind == .moreReps })
        XCTAssertEqual(hold.title, "Longest hold at this load")
        XCTAssertEqual(hold.detail, "Suitcase Carry · 10 sec at 60 lbs")
        for record in records {
            XCTAssertFalse("\(record.title) \(record.detail)".lowercased().contains("rep"), "\(record.title) · \(record.detail)")
        }

        let book = ExercisePersonalRecordEngine.records(
            sets: current.loggedSets, bodyWeightEntries: [], unit: .lbs
        )
        XCTAssertTrue(book.repRangeLoads.isEmpty)
        XCTAssertTrue(book.repsAtLoads.isEmpty)
        XCTAssertEqual(book.bestControlledDuration, 10)
    }
}
