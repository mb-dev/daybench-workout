import SwiftData
import XCTest
import WorkoutCore
import WorkoutFlow
@testable import WorkoutApp

/// SwiftData delete-rule invariants for `WorkoutSession` and its
/// children — deleting a session must cascade to every child record, but
/// deleting a child (a cardio log) must never take the parent session
/// with it.
final class PersistenceCascadeTests: XCTestCase {
    @MainActor
    func testDeletingWorkoutSessionCascadesLoggedData() throws {
        let container = try makeTestContainer()
        let context = container.mainContext
        let session = WorkoutSession(plan: TestFixture.strengthPlan)
        session.isComplete = true
        session.durationSeconds = 900

        let round = WorkoutRound(roundNumber: 1)
        let set = LoggedSet(
            exerciseID: "front-squat",
            exerciseName: "Barbell Back Squat",
            patternID: "squat",
            pattern: "Squat",
            fields: [
                .weight(id: LoggedSetField.totalLoadID, label: "load", value: 135, unit: .lbs),
                .number(id: LoggedSetField.repsID, label: "reps", value: 5),
            ]
        )
        let techniquePass = LoggedSet(
            exerciseID: "calf-stretch",
            exerciseName: "Calf Stretch",
            patternID: "pike",
            pattern: "Pike",
            fields: [.number(id: LoggedSetField.repsID, label: "reps", value: 1)],
            targetReps: 1
        )
        let cardioLog = CardioSessionLog(
            planID: "sunday",
            workoutName: "Zone-2 Base Ride",
            totalDurationSeconds: 1_200,
            source: .iphone
        )
        let timing = WorkoutActivityTiming(
            activityIndex: 0,
            kind: .superset,
            label: "Giant Set"
        )

        session.rounds.append(round)
        round.session = session
        round.sets.append(set)
        set.round = round
        round.sets.append(techniquePass)
        techniquePass.round = round
        session.cardioLogs.append(cardioLog)
        cardioLog.session = session
        session.activityTimings.append(timing)
        timing.session = session

        context.insert(session)
        context.insert(round)
        context.insert(set)
        context.insert(techniquePass)
        context.insert(cardioLog)
        context.insert(timing)
        try context.save()

        context.delete(session)
        try context.save()

        XCTAssertEqual(try context.fetch(FetchDescriptor<WorkoutSession>()).count, 0)
        XCTAssertEqual(try context.fetch(FetchDescriptor<WorkoutRound>()).count, 0)
        XCTAssertEqual(try context.fetch(FetchDescriptor<LoggedSet>()).count, 0)
        XCTAssertEqual(try context.fetch(FetchDescriptor<CardioSessionLog>()).count, 0)
        XCTAssertEqual(try context.fetch(FetchDescriptor<WorkoutActivityTiming>()).count, 0)
    }

    @MainActor
    func testDeletingEmbeddedCardioLogKeepsParentWorkoutSession() throws {
        let container = try makeTestContainer()
        let context = container.mainContext
        let session = WorkoutSession(plan: TestFixture.strengthPlan)
        session.isComplete = true
        let cardioLog = CardioSessionLog(
            planID: "sunday",
            workoutName: "Zone-2 Base Ride",
            totalDurationSeconds: 1_200,
            source: .iphone
        )
        session.cardioLogs.append(cardioLog)
        cardioLog.session = session

        context.insert(session)
        context.insert(cardioLog)
        try context.save()

        context.delete(cardioLog)
        try context.save()

        XCTAssertEqual(try context.fetch(FetchDescriptor<WorkoutSession>()).count, 1)
        XCTAssertEqual(try context.fetch(FetchDescriptor<CardioSessionLog>()).count, 0)
    }
}
