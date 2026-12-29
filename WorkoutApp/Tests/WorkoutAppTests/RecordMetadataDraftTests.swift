import XCTest
import WorkoutCore
import WorkoutFlow
@testable import WorkoutApp

final class RecordMetadataDraftTests: XCTestCase {
    func testDraftAppliesTrimmedEditableMetadata() {
        let session = WorkoutSession(date: Date(timeIntervalSince1970: 100), plan: TestFixture.strengthPlan)
        session.isComplete = false
        var draft = RecordMetadataDraft(session: session)
        draft.workoutName = "  Rack Day  "
        draft.date = Date(timeIntervalSince1970: 500)
        draft.durationMinutes = 31
        draft.durationRemainderSeconds = 75
        draft.averageHeartRateText = " 134.5 "
        draft.note = "  knees felt good  "

        XCTAssertTrue(draft.canSave)
        draft.apply(to: session)

        XCTAssertEqual(session.workoutName, "Rack Day")
        XCTAssertEqual(session.date, Date(timeIntervalSince1970: 500))
        XCTAssertTrue(session.isComplete)
        XCTAssertEqual(session.durationSeconds, 31 * 60 + 59)
        XCTAssertEqual(session.averageHeartRate, 134.5)
        XCTAssertEqual(session.note, "knees felt good")
    }

    func testDraftDateEditShiftsChildWorkoutTimestampsTogether() {
        let originalDate = Date(timeIntervalSince1970: 100)
        let editedDate = Date(timeIntervalSince1970: 1_100)
        let shift = editedDate.timeIntervalSince(originalDate)
        let session = WorkoutSession(date: originalDate, plan: TestFixture.strengthPlan)
        let round = WorkoutRound(roundNumber: 1, startedAt: Date(timeIntervalSince1970: 120))
        round.completedAt = Date(timeIntervalSince1970: 240)
        let set = LoggedSet(
            date: Date(timeIntervalSince1970: 180),
            exerciseID: "front-squat",
            exerciseName: "Barbell Back Squat",
            patternID: "squat",
            pattern: "Squat",
            fields: [
                .weight(id: LoggedSetField.totalLoadID, label: "load", value: 185, unit: .lbs),
                .number(id: LoggedSetField.repsID, label: "reps", value: 5),
            ]
        )
        let techniquePass = LoggedSet(
            date: Date(timeIntervalSince1970: 210),
            exerciseID: "fold-lift",
            exerciseName: "Fold Lift",
            patternID: "pike",
            pattern: "Pike",
            fields: [.number(id: LoggedSetField.repsID, label: "reps", value: 4)],
            targetReps: 4
        )
        let log = CardioSessionLog(
            date: Date(timeIntervalSince1970: 260),
            planID: "sunday",
            workoutName: "Base Ride"
        )
        let timing = WorkoutActivityTiming(
            activityIndex: 0,
            kind: .superset,
            label: "Giant Set",
            startedAt: Date(timeIntervalSince1970: 120)
        )
        timing.endedAt = Date(timeIntervalSince1970: 240)

        set.round = round
        techniquePass.round = round
        round.session = session
        log.session = session
        timing.session = session
        round.sets.append(set)
        round.sets.append(techniquePass)
        session.rounds.append(round)
        session.cardioLogs.append(log)
        session.activityTimings.append(timing)

        var draft = RecordMetadataDraft(session: session)
        draft.date = editedDate
        draft.apply(to: session)

        XCTAssertEqual(session.date, editedDate)
        XCTAssertEqual(round.startedAt, Date(timeIntervalSince1970: 120 + shift))
        XCTAssertEqual(round.completedAt, Date(timeIntervalSince1970: 240 + shift))
        XCTAssertEqual(set.date, Date(timeIntervalSince1970: 180 + shift))
        XCTAssertEqual(techniquePass.date, Date(timeIntervalSince1970: 210 + shift))
        XCTAssertEqual(log.date, Date(timeIntervalSince1970: 260 + shift))
        XCTAssertEqual(timing.startedAt, Date(timeIntervalSince1970: 120 + shift))
        XCTAssertEqual(timing.endedAt, Date(timeIntervalSince1970: 240 + shift))
    }

    func testDraftKeepsLinkedCardioLogInSyncForCardioSessions() {
        let session = WorkoutSession(date: Date(timeIntervalSince1970: 100), plan: ProgramBlueprints.sunday.plan(at: ProgramClock(anchorDate: .now).position(on: .now)))
        let log = CardioSessionLog(
            date: Date(timeIntervalSince1970: 100),
            planID: "sunday",
            workoutName: "Zone-2 Base Ride",
            totalDurationSeconds: 1_800,
            pausedDurationSeconds: 120,
            mainPhaseDurationSeconds: 1_200,
            averageHeartRate: 128,
            source: .iphone,
            note: "Before"
        )
        log.session = session
        session.cardioLogs.append(log)

        var draft = RecordMetadataDraft(session: session)
        draft.workoutName = "  Base Ride Edited  "
        draft.date = Date(timeIntervalSince1970: 900)
        draft.durationMinutes = 20
        draft.durationRemainderSeconds = 0
        draft.averageHeartRateText = "136"
        draft.note = "  smoother cadence  "

        draft.apply(to: session)

        XCTAssertEqual(session.workoutName, "Base Ride Edited")
        XCTAssertEqual(session.durationSeconds, 1_200)
        XCTAssertEqual(session.averageHeartRate, 136)
        XCTAssertEqual(log.workoutName, "Base Ride Edited")
        XCTAssertEqual(log.date, Date(timeIntervalSince1970: 900))
        XCTAssertEqual(log.totalDurationSeconds, 1_200)
        XCTAssertEqual(log.pausedDurationSeconds, 120)
        XCTAssertEqual(log.mainPhaseDurationSeconds, 1_200)
        XCTAssertEqual(log.averageHeartRate, 136)
        XCTAssertEqual(log.note, "smoother cadence")
    }

    func testCardioLogDraftKeepsCardioOnlySessionSummaryInSync() {
        let session = WorkoutSession(date: Date(timeIntervalSince1970: 100), plan: ProgramBlueprints.sunday.plan(at: ProgramClock(anchorDate: .now).position(on: .now)))
        let log = CardioSessionLog(
            date: Date(timeIntervalSince1970: 100),
            planID: "sunday",
            workoutName: "Zone-2 Base Ride",
            totalDurationSeconds: 1_800,
            mainPhaseDurationSeconds: 1_500,
            averageHeartRate: 128,
            source: .iphone,
            note: "Before"
        )
        log.session = session
        session.cardioLogs.append(log)

        var draft = RecordMetadataDraft(log: log)
        draft.workoutName = "  Base Ride Edited  "
        draft.date = Date(timeIntervalSince1970: 900)
        draft.durationMinutes = 22
        draft.durationRemainderSeconds = 0
        draft.conditioningMinutes = 20
        draft.conditioningRemainderSeconds = 0
        draft.averageHeartRateText = "136"
        draft.distanceMilesText = "3.1"
        draft.note = "  smoother cadence  "

        XCTAssertTrue(draft.canSave)
        draft.apply(to: log)

        XCTAssertEqual(log.workoutName, "Base Ride Edited")
        XCTAssertEqual(log.totalDurationSeconds, 1_320)
        XCTAssertEqual(log.mainPhaseDurationSeconds, 1_200)
        XCTAssertEqual(log.averageHeartRate, 136)
        XCTAssertEqual(log.distanceMiles ?? 0, 3.1, accuracy: 0.001)
        XCTAssertEqual(log.note, "smoother cadence")
        XCTAssertEqual(session.workoutName, "Base Ride Edited")
        XCTAssertEqual(session.date, Date(timeIntervalSince1970: 900))
        XCTAssertEqual(session.durationSeconds, 1_320)
        XCTAssertEqual(session.averageHeartRate, 136)
        XCTAssertEqual(session.note, "smoother cadence")
        XCTAssertTrue(session.isComplete)
    }

    func testCardioDistanceRequiresPositiveNumericMiles() {
        let log = CardioSessionLog(planID: "run", workoutName: "Run", totalDurationSeconds: 1_800)
        var draft = RecordMetadataDraft(log: log)

        draft.distanceMilesText = "three"
        XCTAssertFalse(draft.distanceMilesIsValid)
        XCTAssertFalse(draft.canSave)

        draft.distanceMilesText = "3.0"
        XCTAssertTrue(draft.distanceMilesIsValid)
        XCTAssertTrue(draft.canSave)
    }

    func testCardioLogDraftDoesNotOverwriteMixedStrengthSessionSummary() {
        let session = WorkoutSession(date: Date(timeIntervalSince1970: 100), plan: TestFixture.strengthPlan)
        session.workoutName = "Workout 1"
        session.durationSeconds = 2_400
        session.averageHeartRate = nil
        session.note = "Strength notes"
        session.rounds.append(WorkoutRound(roundNumber: 1))
        let log = CardioSessionLog(
            date: Date(timeIntervalSince1970: 200),
            planID: "sunday",
            workoutName: "Zone-2 Base Ride",
            totalDurationSeconds: 600,
            mainPhaseDurationSeconds: 480,
            averageHeartRate: 120,
            source: .iphone
        )
        log.session = session
        session.cardioLogs.append(log)

        var draft = RecordMetadataDraft(log: log)
        draft.workoutName = "  Finisher Edited  "
        draft.date = Date(timeIntervalSince1970: 900)
        draft.durationMinutes = 12
        draft.durationRemainderSeconds = 0
        draft.conditioningMinutes = 10
        draft.conditioningRemainderSeconds = 0
        draft.averageHeartRateText = "130"
        draft.note = "  bike finisher  "

        XCTAssertTrue(draft.canSave)
        draft.apply(to: log)

        XCTAssertEqual(log.workoutName, "Finisher Edited")
        XCTAssertEqual(log.totalDurationSeconds, 720)
        XCTAssertEqual(log.mainPhaseDurationSeconds, 600)
        XCTAssertEqual(log.averageHeartRate, 130)
        XCTAssertEqual(log.note, "bike finisher")
        XCTAssertEqual(session.workoutName, "Workout 1")
        XCTAssertEqual(session.date, Date(timeIntervalSince1970: 100))
        XCTAssertEqual(session.durationSeconds, 2_400)
        XCTAssertNil(session.averageHeartRate)
        XCTAssertEqual(session.note, "Strength notes")
    }

    func testDraftAllowsBlankOptionalFieldsButRequiresWorkoutName() {
        let session = WorkoutSession(plan: TestFixture.strengthPlan)
        var draft = RecordMetadataDraft(session: session)

        draft.averageHeartRateText = ""
        draft.note = "   "
        XCTAssertTrue(draft.canSave)

        draft.workoutName = "   "
        XCTAssertFalse(draft.canSave)

        draft.workoutName = "Workout"
        draft.averageHeartRateText = "not a number"
        XCTAssertFalse(draft.canSave)
    }
}
