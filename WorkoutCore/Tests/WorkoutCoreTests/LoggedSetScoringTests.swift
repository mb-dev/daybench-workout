import XCTest
@testable import WorkoutCore

/// `LoggedSetScoring` semantics — which sets count
/// toward strength progress vs. relative-strength vs. loaded-duration vs.
/// plain hard-set volume, and the field math (assistance, bodyweight,
/// e1RM) behind each. `LoggedSetScoring` is the pure struct the
/// SwiftData `LoggedSet` (app-side) delegates every computed property to,
/// so these tests exercise the real scoring logic without a
/// `ModelContainer`.
final class LoggedSetScoringTests: XCTestCase {
    func testLoggedRowsUseExerciseIDsWithFieldLoads() throws {
        let scoring = LoggedSetScoring(
            exerciseID: "front-squat",
            fields: [
                .weight(id: LoggedSetField.totalLoadID, label: "load", value: 180, unit: .lbs),
                .number(id: LoggedSetField.repsID, label: "reps", value: 5),
            ]
        )

        XCTAssertEqual(scoring.exerciseID, "front-squat")
        XCTAssertEqual(scoring.reps, 5)
        XCTAssertEqual(scoring.totalLoad(in: .lbs), 180, accuracy: 0.01)
        XCTAssertTrue(scoring.contributesToStrengthProgress)
    }

    /// A carry logs seconds, not reps — the catalog declares it, the
    /// recorder labels the effort field with the unit's own name, and
    /// the scoring routes it to loaded-duration progress.
    func testLoadedHoldUsesSecondsInsteadOfReps() throws {
        let carry = try XCTUnwrap(Catalog.exercise(id: "suitcase-hold-carry"))
        XCTAssertEqual(carry.effortUnit, .seconds)

        let scoring = LoggedSetScoring(
            exerciseID: carry.id,
            fields: [
                .weight(id: LoggedSetField.totalLoadID, label: "load", value: 50, unit: .lbs),
                .number(id: LoggedSetField.repsID, label: carry.effortUnit.inputLabel, value: 30),
            ]
        )

        XCTAssertEqual(scoring.resultDisplay(unit: .lbs, decimals: 0), "50 lbs x 30 sec")
        XCTAssertFalse(scoring.contributesToStrengthProgress)
        XCTAssertTrue(scoring.contributesToLoadedDurationProgress)
        XCTAssertEqual(scoring.loadDurationScoreKgSeconds, LoggedWeight(value: 50, unit: .lbs).value(in: .kg) * 30, accuracy: 0.01)
    }

    func testUnloadedHoldUsesDurationProgressWithoutFakeStrengthLoad() {
        let scoring = LoggedSetScoring(
            exerciseID: "dead-hang",
            fields: [
                .number(id: LoggedSetField.repsID, label: "sec", value: 45),
            ]
        )

        XCTAssertTrue(scoring.isDurationBased)
        XCTAssertFalse(scoring.isRepetitionBased)
        XCTAssertFalse(scoring.contributesToStrengthProgress)
        XCTAssertFalse(scoring.contributesToLoadedDurationProgress)
        XCTAssertTrue(scoring.contributesToHardSetVolume)
        XCTAssertEqual(scoring.resultDisplay(unit: .lbs, decimals: 0), "45 sec")
    }

    func testBodyweightStrengthUsesBodyWeightInsteadOfAddedLoadOnly() throws {
        // A real catalog id: continuum membership is catalog-declared
        // (`movesBodyweight`), so a synthetic id would not be a member —
        // by design, not by accident.
        let scoring = LoggedSetScoring(
            exerciseID: "pull-up",
            fields: [
                .weight(id: LoggedSetField.totalLoadID, label: "added", value: 10, unit: .kg),
                .number(id: LoggedSetField.repsID, label: "reps", value: 6),
            ]
        )
        let bodyWeight = LoggedWeight(value: 80, unit: .kg)

        XCTAssertFalse(scoring.contributesToStrengthProgress)
        XCTAssertTrue(scoring.contributesToRelativeStrengthProgress)
        XCTAssertEqual(try XCTUnwrap(scoring.relativeStrengthLoad(in: .kg, bodyWeight: bodyWeight)), 90, accuracy: 0.01)
        XCTAssertEqual(try XCTUnwrap(scoring.estimatedProgress1RM(bodyWeight: bodyWeight)), 90 * (1 + 6.0 / 30.0), accuracy: 0.01)
        XCTAssertNil(scoring.estimatedProgress1RM(bodyWeight: nil))
    }

    func testAssistedDipCountsAssistanceAgainstBodyWeight() throws {
        let dip = try XCTUnwrap(Catalog.exercise(id: "dip"))
        XCTAssertEqual(dip.load.first?.id, LoggedSetField.assistanceLoadID)
        XCTAssertEqual(dip.load.first?.label, "assist")

        let scoring = LoggedSetScoring(
            exerciseID: "dip",
            fields: [
                .weight(id: LoggedSetField.assistanceLoadID, label: "assist", value: 25, unit: .kg, contributesToTotalLoad: false),
                .number(id: LoggedSetField.repsID, label: "reps", value: 8),
            ]
        )

        XCTAssertEqual(scoring.totalLoad(in: .kg), 0, accuracy: 0.01)
        XCTAssertEqual(scoring.assistanceLoad(in: .kg), 25, accuracy: 0.01)
        XCTAssertEqual(try XCTUnwrap(scoring.relativeStrengthLoad(in: .kg, bodyWeight: LoggedWeight(value: 80, unit: .kg))), 55, accuracy: 0.01)
        XCTAssertEqual(scoring.resultDisplay(unit: .kg, decimals: 0), "assist 25 kg x 8 reps")
    }

    func testDisplayPillsUseCanonicalSplitLoadAndAssistanceGrammar() {
        let keiser = LoggedSetScoring(
            exerciseID: "keiser-press",
            fields: [
                .weight(id: LoggedSetField.ironLoadID, label: "Iron", value: 20, unit: .lbs),
                .weight(id: LoggedSetField.airLoadID, label: "Air", value: 30, unit: .lbs),
                .number(id: LoggedSetField.repsID, label: "reps", value: 5),
            ]
        )

        XCTAssertEqual(keiser.resultDisplay(unit: .lbs, decimals: 0), "50 lbs x 5 reps")
        XCTAssertEqual(keiser.splitLoadDisplay(), "Iron 20 lbs + Air 30 lbs")
        XCTAssertEqual(keiser.displayPills(unit: .lbs, decimals: 0), [
            LoggedSetDisplayPill(id: LoggedSetField.totalLoadID, label: "load", value: "50 lbs", isPlaceholder: false),
            LoggedSetDisplayPill(id: "split-load", label: "split", value: "Iron 20 lbs + Air 30 lbs", isPlaceholder: false),
            LoggedSetDisplayPill(id: LoggedSetField.repsID, label: "reps", value: "5", isPlaceholder: false),
        ])

        let assisted = LoggedSetScoring(
            exerciseID: "assisted-pull-up",
            fields: [
                .weight(id: LoggedSetField.assistanceLoadID, label: "assist", value: 40, unit: .lbs, contributesToTotalLoad: false),
                .number(id: LoggedSetField.repsID, label: "reps", value: 5),
            ]
        )

        XCTAssertEqual(assisted.resultDisplay(unit: .lbs, decimals: 0), "assist 40 lbs x 5 reps")
        XCTAssertEqual(assisted.displayPills(unit: .lbs, decimals: 0), [
            LoggedSetDisplayPill(id: LoggedSetField.assistanceLoadID, label: "assist", value: "40 lbs", isPlaceholder: false),
            LoggedSetDisplayPill(id: LoggedSetField.repsID, label: "reps", value: "5", isPlaceholder: false),
        ])
    }

    /// Task #23 (calculating-1rep-max.md): "one continuum, one axis" —
    /// once a chin/dip lifter has graduated off the assistance machine
    /// and is logging added weight instead, that added weight must count
    /// toward the SAME relative-strength line, not vanish. Previously,
    /// any exerciseID merely containing the substring "assisted" forced
    /// `totalLoad`/`relativeStrengthLoad` to ignore a real added-load
    /// field entirely (the bug that made the chart "reset" crossing from
    /// assistance to the weight belt) — fixed by keying off the actual
    /// `assistanceLoadID` field's presence, never the exercise's name.
    func testAssistedMovementsCombineAddedLoadWithBodyweightOnceGraduatedPastAssistance() {
        let scoring = LoggedSetScoring(
            exerciseID: "dip",
            fields: [
                .weight(id: LoggedSetField.totalLoadID, label: "added", value: 25, unit: .kg),
                .number(id: LoggedSetField.repsID, label: "reps", value: 8),
            ]
        )

        XCTAssertEqual(scoring.assistanceLoad(in: .kg), 0, accuracy: 0.01)
        XCTAssertEqual(scoring.totalLoad(in: .kg), 25, accuracy: 0.01, "graduated added weight is real load, not hidden")
        XCTAssertEqual(try XCTUnwrap(scoring.relativeStrengthLoad(in: .kg, bodyWeight: LoggedWeight(value: 80, unit: .kg))), 105, accuracy: 0.01, "bodyweight + added, one continuous line")
        XCTAssertEqual(scoring.resultDisplay(unit: .kg, decimals: 0), "25 kg x 8 reps")
    }

    /// Ring Pull-Up, Feet-Assisted has no quantifiable assistance field
    /// at all (`loadInputs: []` — the assistance level lives in a
    /// free-text setup note) and its
    /// exerciseID's "assisted" substring must NOT be read as "give full
    /// bodyweight credit" — calculating-1rep-max.md explicitly excludes
    /// this exercise from the numeric e1RM line.
    func testRingFeetAssistedWorkIsExcludedFromTheNumericLine() {
        let scoring = LoggedSetScoring(
            exerciseID: "ring-pullup-feet-assisted",
            fields: [
                .number(id: LoggedSetField.repsID, label: "reps", value: 8),
            ]
        )

        XCTAssertFalse(scoring.isAssistedBodyweightMovement)
        XCTAssertFalse(scoring.isBodyweightPlusLoadMovement)
        XCTAssertFalse(scoring.requiresBodyWeightForStrengthProgress)
        XCTAssertFalse(scoring.contributesToRelativeStrengthProgress)
        XCTAssertNil(scoring.relativeStrengthLoad(in: .kg, bodyWeight: LoggedWeight(value: 80, unit: .kg)))
        XCTAssertNil(scoring.estimatedProgress1RM(bodyWeight: LoggedWeight(value: 80, unit: .kg)))
        XCTAssertNil(scoring.percentOfBodyweightSingle(bodyWeight: LoggedWeight(value: 80, unit: .kg)))
    }

    // MARK: - e1RM

    func testEstimated1RMUsesLoggedReps() {
        let scoring = LoggedSetScoring(
            exerciseID: "front-squat",
            fields: [
                .weight(id: LoggedSetField.totalLoadID, label: "load", value: 100, unit: .kg),
                .number(id: LoggedSetField.repsID, label: "reps", value: 5),
            ]
        )
        XCTAssertEqual(scoring.estimated1RM, 100 * (1 + 5.0 / 30.0), accuracy: 0.01)
    }

    /// "% of a bodyweight single" milestone: once the relative-strength
    /// e1RM reaches bodyweight, a strict bodyweight single is predicted.
    func testPercentOfBodyweightSingleMilestone() throws {
        let atBodyweight = LoggedSetScoring(
            exerciseID: "pull-up",
            fields: [
                .number(id: LoggedSetField.repsID, label: "reps", value: 1),
            ]
        )
        let bodyWeight = LoggedWeight(value: 80, unit: .kg)
        // Bodyweight single, 1 rep, no added/assistance: relative load =
        // 80 kg, e1RM = 80 × (1 + 1/30) ≈ 82.67 kg — just over 100% of a
        // bodyweight single, since a 1-rep set at exactly bodyweight
        // predicts a hair more than bodyweight for a true 1RM.
        let percent = try XCTUnwrap(atBodyweight.percentOfBodyweightSingle(bodyWeight: bodyWeight))
        XCTAssertGreaterThan(percent, 1.0)

        let farBelow = LoggedSetScoring(
            exerciseID: "dip",
            fields: [
                .weight(id: LoggedSetField.assistanceLoadID, label: "assist", value: 40, unit: .kg, contributesToTotalLoad: false),
                .number(id: LoggedSetField.repsID, label: "reps", value: 6),
            ]
        )
        let farPercent = try XCTUnwrap(farBelow.percentOfBodyweightSingle(bodyWeight: bodyWeight))
        XCTAssertLessThanOrEqual(farPercent, 0.6, "heavily assisted work should read well under a bodyweight single")

        XCTAssertNil(LoggedSetScoring(exerciseID: "front-squat", fields: [
            .weight(id: LoggedSetField.totalLoadID, label: "load", value: 100, unit: .kg),
            .number(id: LoggedSetField.repsID, label: "reps", value: 5),
        ]).percentOfBodyweightSingle(bodyWeight: bodyWeight), "a plain loaded lift isn't on the bodyweight continuum at all")
    }

    /// Continuum membership is catalog data (`movesBodyweight`), never
    /// name inference — parity with the members the old substring list
    /// matched, plus the calf raise it wrongly excluded, minus the ring
    /// pull-up whose exclusion used to hang on a hyphen.
    func testBodyweightPlusLoadMembershipIsDeclaredInCatalog() {
        let members = Catalog.bodyweightPlusLoadExerciseIDs
        XCTAssertTrue(members.contains("pull-up"))
        XCTAssertTrue(members.contains("dip"))
        XCTAssertFalse(members.contains("assisted-chin-up-pronated"))
        XCTAssertFalse(members.contains("assisted-chin-up-neutral"))
        XCTAssertFalse(members.contains("assisted-chin-up"))
        XCTAssertFalse(members.contains("assisted-dip"))
        XCTAssertTrue(members.contains("practice-one-leg-calf-raise"))
        XCTAssertFalse(members.contains("ring-pullup-feet-assisted"))
        XCTAssertFalse(members.contains("lat-pulldown"))
    }

    /// A loaded single-leg calf raise moves bodyweight + dumbbell: its
    /// e1RM runs on the relative line (bodyweight − assistance + added),
    /// never the dumbbell alone — 8 reps with 20 lbs added at 180 lbs
    /// bodyweight is a ~253 lb effective e1RM, not 25.
    func testCalfRaiseE1RMUsesEffectiveLoad() {
        let scoring = LoggedSetScoring(
            exerciseID: "practice-one-leg-calf-raise",
            fields: [
                .weight(id: LoggedSetField.totalLoadID, label: "load", value: 20, unit: .lbs),
                .number(id: LoggedSetField.repsID, label: "reps", value: 8),
            ]
        )
        XCTAssertFalse(scoring.contributesToStrengthProgress)
        XCTAssertTrue(scoring.contributesToRelativeStrengthProgress)

        let bodyWeight = LoggedWeight(value: 180, unit: .lbs)
        let e1rm = scoring.estimatedProgress1RM(bodyWeight: bodyWeight)
        XCTAssertNotNil(e1rm)
        let expectedKg = LoggedWeight(value: 200, unit: .lbs).value(in: .kg) * (1.0 + 8.0 / 30.0)
        XCTAssertEqual(e1rm!, expectedKg, accuracy: 0.5)
    }
}
