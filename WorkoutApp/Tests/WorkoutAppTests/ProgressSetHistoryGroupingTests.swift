import XCTest
import WorkoutCore
import WorkoutFlow
@testable import WorkoutApp

/// Tracker #37 Part B: the pattern/exercise history pages used to render
/// one bare row per `LoggedSet` — a confirmed misread,
/// since it reads as though every logged set were its own separate
/// workout. `groupLoggedSetsBySession`/`groupExerciseEntriesBySession`
/// are the pure grouping logic behind the fix (one card per real
/// `WorkoutSession`); these tests cover the invariants that matter —
/// correct session bucketing, newest-first ordering, simple round labels,
/// and that a set with no round/session is preserved (never silently
/// dropped) rather than crashing the grouping.
final class ProgressSetHistoryGroupingTests: XCTestCase {
    private func makeSession(name: String, date: Date) -> WorkoutSession {
        WorkoutSession(
            date: date,
            planID: "test-workout",
            workoutName: name,
            workoutCategory: .strength,
            planVersion: 1
        )
    }

    private func makeSet(date: Date) -> LoggedSet {
        LoggedSet(
            date: date,
            exerciseID: "front-squat",
            exerciseName: "Barbell Back Squat",
            patternID: "squat",
            pattern: "Squat",
            fields: [
                .weight(id: LoggedSetField.totalLoadID, label: "load", value: 95, unit: .lbs),
                .number(id: LoggedSetField.repsID, label: "reps", value: 5),
            ]
        )
    }

    private func attach(_ set: LoggedSet, toRoundNumber roundNumber: Int, in session: WorkoutSession) {
        let round = WorkoutRound(roundNumber: roundNumber, startedAt: set.date)
        round.session = session
        set.round = round
        round.sets = [set]
        session.rounds.append(round)
    }

    func testSetsGroupBySessionAndSessionsSortNewestFirst() {
        let older = makeSession(name: "Monday", date: Date(timeIntervalSince1970: 1_000))
        let newer = makeSession(name: "Wednesday", date: Date(timeIntervalSince1970: 2_000))
        let oldSet = makeSet(date: Date(timeIntervalSince1970: 1_000))
        let newSet = makeSet(date: Date(timeIntervalSince1970: 2_000))
        attach(oldSet, toRoundNumber: 1, in: older)
        attach(newSet, toRoundNumber: 1, in: newer)

        let (groups, orphaned) = groupLoggedSetsBySession([oldSet, newSet])

        XCTAssertTrue(orphaned.isEmpty)
        XCTAssertEqual(groups.map(\.session.workoutName), ["Wednesday", "Monday"], "newest session's card must come first")
    }

    func testSetsFromTheSameSessionAcrossTwoRoundsGroupIntoOneCardTwoRounds() {
        let session = makeSession(name: "Monday", date: Date(timeIntervalSince1970: 1_000))
        let roundOneSet = makeSet(date: Date(timeIntervalSince1970: 1_000))
        let roundTwoSet = makeSet(date: Date(timeIntervalSince1970: 1_500))
        attach(roundOneSet, toRoundNumber: 1, in: session)
        attach(roundTwoSet, toRoundNumber: 2, in: session)

        let (groups, _) = groupLoggedSetsBySession([roundOneSet, roundTwoSet])

        XCTAssertEqual(groups.count, 1, "one session, however many rounds, is one card")
        XCTAssertEqual(groups.first?.rounds.map(\.roundNumber), [1, 2], "rounds ordered ascending within the card")
    }

    func testRoundTagsMirrorStoredRoundNumbers() {
        XCTAssertEqual(RoundDisplay.setHistoryTag(roundNumber: 1), "Round 1")
        XCTAssertEqual(RoundDisplay.setHistoryTag(roundNumber: 4), "Round 4")
    }

    func testSetsWithNoRoundOrSessionAreReturnedOrphanedNotDropped() {
        let orphanSet = makeSet(date: .now)

        let (groups, orphaned) = groupLoggedSetsBySession([orphanSet])

        XCTAssertTrue(groups.isEmpty)
        XCTAssertEqual(orphaned.map(\.id), [orphanSet.id], "a set with no session is preserved as a bare-row fallback, not silently lost")
    }

    /// The merged ledger's technique passes group through the SAME
    /// grouper as loaded sets — one path, side chips and x/y reps just
    /// render differently.
    func testTechniquePassesGroupBySessionThroughTheOneGrouper() {
        let older = makeSession(name: "Tuesday Mobility", date: Date(timeIntervalSince1970: 1_000))
        let round = WorkoutRound(roundNumber: 1, startedAt: Date(timeIntervalSince1970: 1_000))
        round.session = older
        older.rounds.append(round)
        let pass = LoggedSet(
            date: Date(timeIntervalSince1970: 1_000),
            exerciseID: "hip-front-stretch",
            exerciseName: "Hip Front Stretch",
            patternID: "hip-flexor",
            pattern: "Hip Flexor",
            fields: [.number(id: LoggedSetField.repsID, label: "reps", value: 1)],
            targetReps: 1
        )
        pass.round = round
        round.sets.append(pass)

        let (groups, orphaned) = groupLoggedSetsBySession([pass])

        XCTAssertTrue(orphaned.isEmpty)
        XCTAssertEqual(groups.map(\.session.workoutName), ["Tuesday Mobility"])
        XCTAssertEqual(groups.first?.rounds.first?.sets.first?.targetReps, 1)
    }
}

final class HomeWaveStrengthSummaryTests: XCTestCase {
    private func makeSet(
        day: TimeInterval,
        exerciseID: String,
        exerciseName: String,
        patternID: String = "hinge",
        pattern: String = "Hinge",
        load: Double,
        reps: Double
    ) -> LoggedSet {
        LoggedSet(
            date: Date(timeIntervalSince1970: day),
            exerciseID: exerciseID,
            exerciseName: exerciseName,
            patternID: patternID,
            pattern: pattern,
            fields: [
                .weight(id: LoggedSetField.totalLoadID, label: "load", value: load, unit: .lbs),
                .number(id: LoggedSetField.repsID, label: "reps", value: reps),
            ]
        )
    }

    func testWaveUsesHighestScoringExerciseAndIgnoresAccessoryForPatternDelta() throws {
        let priorRDL = makeSet(
            day: 1_000,
            exerciseID: "romanian-deadlift",
            exerciseName: "Romanian Deadlift",
            load: 200,
            reps: 5
        )
        let latestRDL = makeSet(
            day: 200_000,
            exerciseID: "romanian-deadlift",
            exerciseName: "Romanian Deadlift",
            load: 205,
            reps: 5
        )
        let todaysBackExtension = makeSet(
            day: 300_000,
            exerciseID: "back-extension-bodyweight",
            exerciseName: "45° Back Extension",
            load: 25,
            reps: 8
        )

        let summary = try XCTUnwrap(currentWaveStrengthSummaries(
            loggedSets: [priorRDL, latestRDL, todaysBackExtension],
            bodyWeightEntries: [],
            waveExerciseIDs: ["romanian-deadlift", "back-extension-bodyweight"]
        ).first)

        XCTAssertEqual(summary.latestExercise, "Romanian Deadlift")
        XCTAssertEqual(try XCTUnwrap(summary.e1rm), latestRDL.estimated1RM, accuracy: 0.001)
        XCTAssertEqual(
            try XCTUnwrap(summary.trend),
            latestRDL.estimated1RM - priorRDL.estimated1RM,
            accuracy: 0.001,
            "Home must compare the representative RDL with its own prior best, never today's back extension"
        )
    }

    func testComparisonUsesBestExactExerciseResultFromAllEarlierHistory() throws {
        let oldBest = makeSet(
            day: 1_000,
            exerciseID: "barbell-back-squat",
            exerciseName: "Front Squat",
            patternID: "squat",
            pattern: "Squat",
            load: 150,
            reps: 5
        )
        let priorLowerResult = makeSet(
            day: 100_000,
            exerciseID: "barbell-back-squat",
            exerciseName: "Front Squat",
            patternID: "squat",
            pattern: "Squat",
            load: 140,
            reps: 5
        )
        let current = makeSet(
            day: 300_000,
            exerciseID: "barbell-back-squat",
            exerciseName: "Front Squat",
            patternID: "squat",
            pattern: "Squat",
            load: 155,
            reps: 5
        )

        let summary = try XCTUnwrap(currentWaveStrengthSummaries(
            loggedSets: [oldBest, priorLowerResult, current],
            bodyWeightEntries: [],
            waveExerciseIDs: ["barbell-back-squat"]
        ).first)

        XCTAssertEqual(
            try XCTUnwrap(summary.trend),
            current.estimated1RM - oldBest.estimated1RM,
            accuracy: 0.001,
            "the wave selects the exercise, but prior-best history does not reset at the wave boundary"
        )
    }

    func testNonWaveExerciseCannotBecomeHomeRepresentative() throws {
        let waveRDL = makeSet(
            day: 200_000,
            exerciseID: "romanian-deadlift",
            exerciseName: "Romanian Deadlift",
            load: 200,
            reps: 5
        )
        let heavierNonWaveDeadlift = makeSet(
            day: 300_000,
            exerciseID: "conventional-deadlift",
            exerciseName: "Conventional Deadlift",
            load: 300,
            reps: 5
        )

        let summary = try XCTUnwrap(currentWaveStrengthSummaries(
            loggedSets: [waveRDL, heavierNonWaveDeadlift],
            bodyWeightEntries: [],
            waveExerciseIDs: ["romanian-deadlift"]
        ).first)

        XCTAssertEqual(summary.latestExercise, "Romanian Deadlift")
        XCTAssertNil(summary.trend)
    }

    func testProgressTrackContainsOnlyRepresentativeExercisesFullHistory() throws {
        let priorRDL = makeSet(
            day: 1_000,
            exerciseID: "romanian-deadlift",
            exerciseName: "Romanian Deadlift",
            load: 200,
            reps: 5
        )
        let latestRDL = makeSet(
            day: 200_000,
            exerciseID: "romanian-deadlift",
            exerciseName: "Romanian Deadlift",
            load: 205,
            reps: 5
        )
        let backExtension = makeSet(
            day: 300_000,
            exerciseID: "back-extension-bodyweight",
            exerciseName: "45° Back Extension",
            load: 25,
            reps: 8
        )

        let track = try XCTUnwrap(currentWaveStrengthTracks(
            loggedSets: [priorRDL, latestRDL, backExtension],
            bodyWeightEntries: [],
            waveExerciseIDs: ["romanian-deadlift", "back-extension-bodyweight"]
        ).first)

        XCTAssertEqual(track.exerciseID, "romanian-deadlift")
        XCTAssertEqual(track.samples.map(\.set.exerciseID), ["romanian-deadlift", "romanian-deadlift"])
        XCTAssertEqual(Set(track.samples.map(\.set.id)), Set([priorRDL.id, latestRDL.id]))
    }
}
