import XCTest
@testable import WorkoutCore

final class SlotRotationTests: XCTestCase {
    func testCadenceOneAdvancesOneVariantPerWave() {
        let rotation = SlotRotation(
            id: "mon-a1",
            role: "A1 · Squat anchor",
            variants: ["back-squat", "front-squat", "split-squat"],
            cadenceWaves: 1,
            scheme: RepScheme(rounds: 4, reps: 4...6)
        )

        XCTAssertEqual(rotation.variantID(absoluteWave: 0), "back-squat")
        XCTAssertEqual(rotation.variantID(absoluteWave: 1), "front-squat")
        XCTAssertEqual(rotation.variantID(absoluteWave: 2), "split-squat")
        XCTAssertEqual(rotation.variantID(absoluteWave: 3), "back-squat", "wraps after variants.count waves")
    }

    func testCadenceTwoAdvancesEveryOtherWave() {
        let rotation = SlotRotation(
            id: "wed-a2",
            role: "A2",
            variants: ["keiser-press", "bravo-press"],
            cadenceWaves: 2,
            scheme: RepScheme(rounds: 4, reps: 6...10)
        )

        XCTAssertEqual(rotation.variantID(absoluteWave: 0), "keiser-press")
        XCTAssertEqual(rotation.variantID(absoluteWave: 1), "keiser-press", "still wave 0 of the rotation's own clock")
        XCTAssertEqual(rotation.variantID(absoluteWave: 2), "bravo-press")
        XCTAssertEqual(rotation.variantID(absoluteWave: 3), "bravo-press")
        XCTAssertEqual(rotation.variantID(absoluteWave: 4), "keiser-press", "wraps after 2 variants * cadence 2 = 4 waves")
    }

    func testExtraOffsetShiftsTheRotation() {
        let rotation = SlotRotation(
            id: "fri-a1",
            role: "A1",
            variants: ["rdl", "deficit-deadlift", "sumo-deadlift"],
            scheme: RepScheme(rounds: 4, reps: 5...8)
        )

        XCTAssertEqual(rotation.variantID(absoluteWave: 0, extraOffset: 1), "deficit-deadlift")
        XCTAssertEqual(rotation.variantID(absoluteWave: 0, extraOffset: 2), "sumo-deadlift")
        XCTAssertEqual(rotation.variantID(absoluteWave: 0, extraOffset: 3), "rdl", "offset also wraps")
    }

    func testModuloWrapsForNegativeOffsets() {
        let rotation = SlotRotation(
            id: "fri-a1",
            role: "A1",
            variants: ["rdl", "deficit-deadlift", "sumo-deadlift"],
            scheme: RepScheme(rounds: 4, reps: 5...8)
        )

        XCTAssertEqual(rotation.variantID(absoluteWave: 0, extraOffset: -1), "sumo-deadlift")
        XCTAssertEqual(rotation.variantID(absoluteWave: 0, extraOffset: -3), "rdl")
    }

    func testSchemeByWaveOverridesBaseScheme() {
        let base = RepScheme(rounds: 4, reps: 4...6)
        let waveThreeHeavy = RepScheme(rounds: 4, reps: 2...4, note: "heaviest wave")
        let rotation = SlotRotation(
            id: "mon-a1",
            role: "A1",
            variants: ["back-squat"],
            scheme: base,
            schemeByWave: [3: waveThreeHeavy]
        )

        XCTAssertEqual(rotation.scheme(forWave: 1).reps, 4...6)
        XCTAssertEqual(rotation.scheme(forWave: 3).reps, 2...4)
        XCTAssertEqual(rotation.scheme(forWave: 3).note, "heaviest wave")
        XCTAssertEqual(rotation.scheme(forWave: 4).reps, 4...6, "wave 4 has no override, falls back to base")
    }

    func testRepGuidanceTextFormatting() {
        let scheme = RepScheme(rounds: 4, reps: 4...6)
        XCTAssertEqual(scheme.repGuidanceText(wave: 2), "4×4–6 · wave 2/4")

        let fixedReps = RepScheme(rounds: 4, reps: 5...5, note: "bodyweight test this week")
        XCTAssertEqual(fixedReps.repGuidanceText(wave: 4), "4×5 · wave 4/4 · bodyweight test this week")
    }
}

final class DayPlanResolverStrengthTests: XCTestCase {
    private func makeExercise(_ id: String) -> Exercise {
        Exercise(id: id, name: id.capitalized, patternID: "squat", pattern: "Squat", category: .strength)
    }

    private func makeDay(pool: [Exercise], rotation: SlotRotation) -> (day: DayPlan, lookup: (String) -> Exercise?) {
        let byID = Dictionary(uniqueKeysWithValues: pool.map { ($0.id, $0) })
        let day = DayPlan(
            id: "mon",
            name: "Monday",
            category: .strength,
            roundStyle: .stations,
            slots: [PlanSlot(rotation: rotation, pool: pool.map(\.id))]
        )
        return (day, { byID[$0] })
    }

    private func position(absoluteWave: Int, wave: Int = 1) -> ProgramClock.Position {
        ProgramClock.Position(
            macrocycle: 1,
            wave: wave,
            weekInWave: 1,
            weekInCycle: 1,
            absoluteWave: absoluteWave,
            isTestWeek: false,
            isMobilityDeloadWeek: false
        )
    }

    func testWaveOneDefaultsToFirstVariant() {
        let pool = [makeExercise("variant-a"), makeExercise("variant-b"), makeExercise("variant-c")]
        let rotation = SlotRotation(
            id: "mon-a1",
            role: "A1 · Squat anchor",
            variants: pool.map(\.id),
            scheme: RepScheme(rounds: 4, reps: 4...6)
        )
        let (day, lookup) = makeDay(pool: pool, rotation: rotation)

        let plan = day.plan(at: position(absoluteWave: 0, wave: 1), lookup: lookup)

        XCTAssertEqual(plan.stationLineup.first?.exerciseID, "variant-a")
        XCTAssertEqual(plan.stationLineup.first.map { plan.guidanceText(for: $0) }, "4×4–6 · wave 1/4")
        XCTAssertEqual(plan.stationLineup.first?.swapPool.count, 3, "other options are preserved for manual override")
        XCTAssertTrue(plan.name.contains("Wave 1"))
    }

    func testWaveTwoAdvancesToSecondVariant() {
        let pool = [makeExercise("variant-a"), makeExercise("variant-b"), makeExercise("variant-c")]
        let rotation = SlotRotation(
            id: "mon-a1",
            role: "A1 · Squat anchor",
            variants: pool.map(\.id),
            scheme: RepScheme(rounds: 4, reps: 4...6)
        )
        let (day, lookup) = makeDay(pool: pool, rotation: rotation)

        let plan = day.plan(at: position(absoluteWave: 1, wave: 2), lookup: lookup)

        XCTAssertEqual(plan.stationLineup.first?.exerciseID, "variant-b")
        XCTAssertEqual(plan.stationLineup.first.map { plan.guidanceText(for: $0) }, "4×4–6 · wave 2/4")
        XCTAssertTrue(plan.name.contains("Wave 2"))
    }

    func testMissingVariantFallsBackToFirstOptionWithoutCrashing() {
        // The pool is missing "variant-b", which is due at absoluteWave 1.
        let pool = [makeExercise("variant-a")]
        let rotation = SlotRotation(
            id: "mon-a1",
            role: "A1",
            variants: ["variant-a", "variant-b", "variant-c"],
            scheme: RepScheme(rounds: 4, reps: 4...6)
        )
        let (day, lookup) = makeDay(pool: pool, rotation: rotation)

        let plan = day.plan(at: position(absoluteWave: 1, wave: 2), lookup: lookup)

        XCTAssertEqual(plan.stationLineup.first?.exerciseID, "variant-a")
    }

    func testEmptyOptionsPoolResolvesToPlaceholderSlotWithoutCrashing() {
        let rotation = SlotRotation(
            id: "mon-a1",
            role: "A1",
            variants: ["variant-a"],
            scheme: RepScheme(rounds: 4, reps: 4...6)
        )
        let (day, lookup) = makeDay(pool: [], rotation: rotation)

        let plan = day.plan(at: position(absoluteWave: 0, wave: 1), lookup: lookup)

        // Nothing in the pool resolves — the slot stays with its due id
        // (there is nothing better to say) and downstream renders it as
        // the honest placeholder.
        XCTAssertEqual(plan.stationLineup.count, 1)
        XCTAssertEqual(plan.stationLineup.first?.exerciseID, "variant-a")
    }
}

final class DayPlanResolverMobilityTests: XCTestCase {
    private func makeExercise(_ id: String, name: String? = nil) -> Exercise {
        Exercise(
            id: id,
            name: name ?? id.capitalized,
            pattern: "Mobility",
            category: .mobility,
            cue: "Test cue.",
            tempo: ExerciseTempo(steps: [.fixed("Hold", seconds: 30)], repetitions: 1)
        )
    }

    private func position(absoluteWave: Int = 0, isMobilityDeloadWeek: Bool = false) -> ProgramClock.Position {
        ProgramClock.Position(
            macrocycle: 1,
            wave: 1,
            weekInWave: 1,
            weekInCycle: isMobilityDeloadWeek ? 6 : 1,
            absoluteWave: absoluteWave,
            isTestWeek: false,
            isMobilityDeloadWeek: isMobilityDeloadWeek
        )
    }

    func testRoundsTimesDrillsPlusRestInterleaving() {
        let content = [
            makeExercise("drill-a"),
            makeExercise("drill-b"),
            Exercise(
                id: "zone-spin",
                name: "Zone Spin",
                pattern: "Bike",
                category: .cardio,
                durationSeconds: 600
            ),
        ]
        let byID = Dictionary(uniqueKeysWithValues: content.map { ($0.id, $0) })
        let lookup: (String) -> Exercise? = { byID[$0] }
        let day = DayPlan(
            id: "tue",
            name: "Tuesday",
            category: .mobility,
            roundStyle: .circuit,
            items: [
                .rounds(PlanRoundGroup(
                    count: 3,
                    items: [
                        .slot(PlanSlot(rotation: SlotRotation(id: "tue-m1", role: "M1", variants: ["drill-a"], scheme: RepScheme(rounds: 3, reps: 1...1)))),
                        .slot(PlanSlot(rotation: SlotRotation(id: "tue-m2", role: "M2", variants: ["drill-b"], scheme: RepScheme(rounds: 3, reps: 1...1)))),
                    ],
                    betweenRounds: [.rest(PlanRest(seconds: 60))]
                )),
                .exercise(PlanExercise(exerciseID: "zone-spin")),
            ]
        )

        let plan = day.plan(at: position(), lookup: lookup)

        // 2 rounds * (2 drills + 1 rest) + 1 final round * (2
        // drills, no rest) + one authored timed exercise = 6 + 2 + 1
        // = 9 items. The timed exercise stays where the program put it.
        XCTAssertEqual(plan.items.count, 9)
        XCTAssertTrue(plan.stationLineup.isEmpty || plan.roundStyle == RoundStyle.circuit)

        // First round: drill-a, drill-b, rest.
        XCTAssertEqual(plan.items[0].exerciseID, "drill-a")
        XCTAssertEqual(plan.items[1].exerciseID, "drill-b")
        guard case .rest(let restSeconds) = plan.items[2].prescription else {
            return XCTFail("expected a rest after round 1")
        }
        XCTAssertEqual(restSeconds, 60)

        // Round 3 (the last round) ends with the round itself; the
        // ordinary timed exercise follows outside the round count.
        XCTAssertEqual(plan.items[6].exerciseID, "drill-a")
        XCTAssertEqual(plan.items[7].exerciseID, "drill-b")
        XCTAssertEqual(plan.items[7].role, PlanRole.work)
        XCTAssertEqual(plan.items[8].exerciseID, "zone-spin")
        XCTAssertEqual(plan.items[8].round, 0)
        guard case .timed = plan.items[8].prescription else {
            return XCTFail("expected timed exercise at authored position")
        }
        XCTAssertTrue(plan.name.contains("Wave 1"))
    }

    func testDeloadWeekSwapsInPassiveHoldSpec() {
        let content = [makeExercise("drill-a", name: "Active Drill"), makeExercise("drill-a-deload", name: "Passive Hold Drill")]
        let byID = Dictionary(uniqueKeysWithValues: content.map { ($0.id, $0) })
        let lookup: (String) -> Exercise? = { byID[$0] }
        let day = DayPlan(
            id: "thu",
            name: "Thursday",
            category: .mobility,
            roundStyle: .circuit,
            slots: [
                PlanSlot(
                    rotation: SlotRotation(id: "thu-m1", role: "M1", variants: ["drill-a"], scheme: RepScheme(rounds: 1, reps: 1...1)),
                    deloadVariantByExerciseID: ["drill-a": "drill-a-deload"]
                ),
            ]
        )

        let normalWeekPlan = day.plan(at: position(isMobilityDeloadWeek: false), lookup: lookup)
        let deloadWeekPlan = day.plan(at: position(isMobilityDeloadWeek: true), lookup: lookup)

        XCTAssertEqual(normalWeekPlan.items[0].exerciseID, "drill-a")
        XCTAssertEqual(deloadWeekPlan.items[0].exerciseID, "drill-a-deload")
    }

    func testDeloadWeekWithoutDeloadSpecFallsBackToNormalSpec() {
        let content = [makeExercise("drill-a")]
        let byID = Dictionary(uniqueKeysWithValues: content.map { ($0.id, $0) })
        let lookup: (String) -> Exercise? = { byID[$0] }
        let day = DayPlan(
            id: "sat",
            name: "Saturday",
            category: .mobility,
            roundStyle: .circuit,
            slots: [
                PlanSlot(rotation: SlotRotation(id: "sat-m1", role: "M1", variants: ["drill-a"], scheme: RepScheme(rounds: 1, reps: 1...1))),
            ]
        )

        let deloadWeekPlan = day.plan(at: position(isMobilityDeloadWeek: true), lookup: lookup)

        XCTAssertEqual(deloadWeekPlan.items[0].exerciseID, "drill-a")
        XCTAssertEqual(deloadWeekPlan.items[0].role, .work)
    }
}
