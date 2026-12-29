import SwiftData
import XCTest
import WorkoutCore
import WorkoutFlow
@testable import WorkoutApp

@MainActor
final class PersistenceModelTests: XCTestCase {
    func testSwiftDataPersistsWorkoutSnapshotAndExerciseIDs() throws {
        let container = try makeTestContainer()
        let context = ModelContext(container)

        let session = WorkoutSession(plan: TestFixture.strengthPlan)
        let start = Date(timeIntervalSince1970: 100)
        let round = WorkoutRound(roundNumber: 1, startedAt: start)
        round.finish(at: start.addingTimeInterval(180))
        let timing = WorkoutActivityTiming(
            activityIndex: 0,
            kind: .superset,
            label: "Giant Set",
            startedAt: start
        )
        timing.finish(at: start.addingTimeInterval(180))
        let station = Catalog.exercise(id: "front-squat")!
        let set = LoggedSet(
            exerciseID: station.id,
            exerciseName: station.name,
            patternID: station.patternID,
            pattern: station.pattern,
            fields: [
                .weight(id: LoggedSetField.totalLoadID, label: "load", value: 180, unit: .lbs),
                .number(id: LoggedSetField.repsID, label: "reps", value: 5),
            ]
        )

        session.note = "Felt good after warmup."
        session.durationSeconds = 1800
        session.averageHeartRate = 128
        session.heartRateSamples = [
            HeartRateSample(elapsedSeconds: 30, bpm: 120),
            HeartRateSample(elapsedSeconds: 60, bpm: 136),
        ]
        round.session = session
        timing.session = session
        set.round = round
        round.sets.append(set)
        session.rounds.append(round)
        session.activityTimings.append(timing)
        context.insert(session)
        context.insert(round)
        context.insert(timing)
        context.insert(set)
        try context.save()

        let fetched = try XCTUnwrap(try context.fetch(FetchDescriptor<WorkoutSession>()).first)
        XCTAssertEqual(fetched.planID, "test-strength-workout")
        XCTAssertEqual(fetched.plan?.items.first?.exerciseID, "front-squat")
        XCTAssertEqual(fetched.note, "Felt good after warmup.")
        XCTAssertEqual(fetched.durationSeconds, 1800)
        XCTAssertEqual(fetched.averageHeartRate, 128)
        XCTAssertEqual(fetched.heartRateSamples.count, 2)
        XCTAssertEqual(fetched.peakHeartRate, 136)
        let fetchedSet = try XCTUnwrap(fetched.rounds.first?.sets.first)
        XCTAssertEqual(fetchedSet.exerciseID, "front-squat")
        XCTAssertEqual(fetchedSet.patternID, "squat")
        XCTAssertEqual(fetchedSet.totalLoad(in: .lbs), 180, accuracy: 0.01)
        XCTAssertEqual(fetched.rounds.first?.durationSeconds, 180)
        XCTAssertEqual(fetched.activityTimings.first?.kind, .superset)
        XCTAssertEqual(fetched.activityTimings.first?.durationSeconds, 180)
    }

    /// A cardio log persists timed exercise readings and exports them
    /// with the owning workout session.
    func testSwiftDataPersistsUpgradedCardioLog() throws {
        let container = try makeTestContainer()
        let context = ModelContext(container)
        let plan = ProgramBlueprints.sunday.plan(at: ProgramClock(anchorDate: .now).position(on: .now))
        let mainSetID = try XCTUnwrap(plan.timedExerciseIDs.first)
        let mainSet = try XCTUnwrap(Catalog.exercise(id: mainSetID))
        let session = WorkoutSession(plan: plan)
        let log = CardioSessionLog(
            planID: plan.dayID,
            workoutName: plan.name,
            totalDurationSeconds: 600,
            pausedDurationSeconds: 30,
            mainPhaseDurationSeconds: 570,
            averageHeartRate: 132,
            activityKind: .running,
            distanceMeters: 4_828.032,
            activeEnergyKilocalories: 345,
            source: .watch,
            externalIdentifier: "watch-session-1",
            note: "Watch ride",
            readings: [
                CardioMetricReading(
                    elapsedSeconds: 60,
                    phaseID: mainSet.id,
                    phaseName: mainSet.name,
                    resistance: 40,
                    cadence: 85,
                    wattage: 130,
                    heartRate: 128,
                    heartRateZoneIndex: 2
                ),
            ],
            heartRateSamples: [HeartRateSample(elapsedSeconds: 60, bpm: 128)],
            zoneSamples: [HeartRateZoneSample(elapsedSeconds: 60, zoneCount: 5, currentZoneIndex: 2, durations: [0, 10, 50, 0, 0])],
            events: [
                CardioSessionEvent(elapsedSeconds: 0, kind: .started, phaseID: mainSet.id, note: nil),
                CardioSessionEvent(elapsedSeconds: 300, kind: .paused, phaseID: mainSet.id, note: nil),
                CardioSessionEvent(elapsedSeconds: 300, kind: .resumed, phaseID: mainSet.id, note: nil),
            ]
        )

        log.session = session
        session.cardioLogs.append(log)
        context.insert(session)
        context.insert(log)
        try context.save()

        let fetched = try XCTUnwrap(try context.fetch(FetchDescriptor<CardioSessionLog>()).first)
        XCTAssertEqual(fetched.planID, "sunday")
        XCTAssertEqual(fetched.pausedDurationSeconds, 30)
        XCTAssertEqual(fetched.conditioningDurationSeconds, 570)
        XCTAssertEqual(fetched.activityKind, .running)
        XCTAssertEqual(fetched.distanceMeters, 4_828.032)
        XCTAssertEqual(fetched.activeEnergyKilocalories, 345)
        XCTAssertEqual(fetched.source, .watch)
        XCTAssertEqual(fetched.externalIdentifier, "watch-session-1")
        XCTAssertEqual(fetched.note, "Watch ride")
        XCTAssertEqual(fetched.readings.first?.phaseID, mainSet.id)
        XCTAssertEqual(fetched.heartRateSamples.first?.bpm, 128)
        XCTAssertEqual(fetched.zoneSamples.first?.currentZoneIndex, 2)
        XCTAssertEqual(fetched.events.map(\.kind), [.started, .paused, .resumed])
    }

    func testSwiftDataPersistsBodyWeightEntries() throws {
        let container = try makeTestContainer()
        let context = ModelContext(container)
        let entry = BodyWeightEntry(
            date: Date(timeIntervalSince1970: 200),
            weight: LoggedWeight(value: 181.5, unit: .lbs),
            note: "Morning"
        )

        context.insert(entry)
        try context.save()

        let fetched = try XCTUnwrap(try context.fetch(FetchDescriptor<BodyWeightEntry>()).first)
        XCTAssertEqual(fetched.weight.value, 181.5, accuracy: 0.01)
        XCTAssertEqual(fetched.weight.unit, .lbs)
        XCTAssertEqual(fetched.note, "Morning")
    }

    func testSwiftDataPersistsMobilityProgressFields() throws {
        let container = try makeTestContainer()
        let context = ModelContext(container)
        let pass = LoggedSet(
            date: Date(timeIntervalSince1970: 250),
            exerciseID: "practice-fold-lift",
            exerciseName: "Fold Lift",
            patternID: "pike",
            pattern: "Pike",
            fields: [.number(id: LoggedSetField.repsID, label: "reps", value: 3)],
            recordedDurations: [4, 5, 7],
            note: "Right tighter",
            side: .right,
            targetReps: 3,
            measurementLabel: "Reach Depth",
            measurementValue: -1.5,
            measurementUnit: "in"
        )

        context.insert(pass)
        try context.save()

        let fetched = try XCTUnwrap(try context.fetch(FetchDescriptor<LoggedSet>()).first)
        XCTAssertEqual(fetched.side, .right)
        XCTAssertEqual(fetched.sideLabel, "R")
        XCTAssertEqual(fetched.targetReps, 3)
        XCTAssertEqual(fetched.measurementLabel, "Reach Depth")
        XCTAssertEqual(fetched.measurementValue, -1.5)
        XCTAssertEqual(fetched.measurementUnit, "in")
        XCTAssertEqual(fetched.measurementDisplay, "-1.5 in")
        XCTAssertEqual(try XCTUnwrap(fetched.averageRecordedDuration), 16.0 / 3.0, accuracy: 0.01)
    }

}
