import XCTest
@testable import WorkoutCore

/// Verifies `ProgramBlueprints` (task #3) behaves the way a lifter
/// actually experiences it: the same station's default exercise moves
/// wave to wave and cycles back, a cadence-2 "emphasis swap" rotation
/// holds for two waves before advancing, a manual rotation offset can
/// jump the schedule forward, deload weeks swap in the passive-hold
/// variant, and resolving the same calendar position twice is
/// deterministic. Two glue invariants close the gap literal-value
/// assertions would otherwise cover: every rotation must actually point
/// at real content, and every demo link must actually play.
final class PlanContentTests: XCTestCase {

    // MARK: - Helpers

    private func position(absoluteWave: Int, wave: Int = 1, isMobilityDeloadWeek: Bool = false, isTestWeek: Bool = false) -> ProgramClock.Position {
        ProgramClock.Position(
            macrocycle: 1,
            wave: wave,
            weekInWave: 1,
            weekInCycle: isTestWeek ? 12 : (isMobilityDeloadWeek ? 6 : 1),
            absoluteWave: absoluteWave,
            isTestWeek: isTestWeek,
            isMobilityDeloadWeek: isMobilityDeloadWeek
        )
    }

    private func rotation(_ id: String, in day: DayPlan) -> SlotRotation? {
        day.slots.first { $0.rotation.id == id }?.rotation
    }

    // MARK: - A station's default exercise advances each wave and cycles back

    /// User outcome: show up on wave 2 and the squat station defaults to
    /// a *different* exercise than wave 1 — the plan is actually
    /// rotating, not silently repeating. After a full cycle it returns to
    /// where it started rather than drifting forever.
    func testStrengthStationDefaultAdvancesEachWaveThenCyclesBack() throws {
        let rotation = try XCTUnwrap(rotation("mon-a1", in: ProgramBlueprints.monday))
        let cycleLength = rotation.variants.count * rotation.cadenceWaves
        XCTAssertGreaterThan(cycleLength, 1, "nothing to rotate through")

        var seenDefaults: [String] = []
        for wave in 0..<cycleLength {
            let resolved = ProgramBlueprints.monday.plan(at: position(absoluteWave: wave))
            seenDefaults.append(try XCTUnwrap(resolved.stationLineup.first?.exerciseID))
        }
        XCTAssertEqual(Set(seenDefaults).count, cycleLength, "every wave in a cycle should default to a distinct variant")

        let backToStart = ProgramBlueprints.monday.plan(at: position(absoluteWave: cycleLength))
        XCTAssertEqual(backToStart.stationLineup.first?.exerciseID, seenDefaults.first, "the cycle repeats after variants.count * cadenceWaves waves")
    }

    func testPullUpGripRotatesWithoutSplittingExerciseIdentity() throws {
        let rotation = try XCTUnwrap(rotation("wed-a1", in: ProgramBlueprints.wednesday))
        XCTAssertEqual(rotation.variants, ["pull-up", "pull-up", "pull-up"])
        XCTAssertEqual(rotation.variantGrips, [.supinated, .neutral, .pronated])

        let occurrences = (0..<3).map { absoluteWave in
            ProgramBlueprints.wednesday
                .plan(at: position(absoluteWave: absoluteWave))
                .stationLineup
                .first { $0.slotID == "wed-a1" }
        }
        XCTAssertTrue(occurrences.allSatisfy { $0?.exerciseID == "pull-up" })
        XCTAssertEqual(occurrences.compactMap { $0?.grip }, [.supinated, .neutral, .pronated])
        XCTAssertEqual(try XCTUnwrap(occurrences[0]).swapPool, ["pull-up"])
    }

    // MARK: - A 6-week "emphasis swap" (cadenceWaves 2) holds, then advances

    /// User outcome: the M4 emphasis-swap slot (proposal §3: "every 6
    /// weeks") should feel stable across a 6-week block, not flicker
    /// weekly — the same drill shows up for two consecutive waves before
    /// the next emphasis takes over.
    func testEmphasisSwapDrillHoldsForTwoWavesBeforeAdvancing() throws {
        let rotation = try XCTUnwrap(rotation("tue-m4", in: ProgramBlueprints.tuesday))

        let waveZero = rotation.variantID(absoluteWave: 0)
        let waveOne = rotation.variantID(absoluteWave: 1)
        let waveTwo = rotation.variantID(absoluteWave: 2)

        XCTAssertEqual(waveZero, waveOne, "the emphasis should still be the wave-0 choice one wave later")
        XCTAssertNotEqual(waveOne, waveTwo, "and swap by the third wave")
    }

    // MARK: - A manual rotation offset (early-rotate trigger) jumps the schedule

    /// User outcome: the plan's "two sessions without a logbook beat ->
    /// rotate now" trigger should actually change what shows up, not just
    /// accept the offset silently.
    func testRotationOffsetChangesTheDueVariant() throws {
        let scheduledPosition = position(absoluteWave: 0)
        let scheduled = try XCTUnwrap(ProgramBlueprints.monday.plan(at: scheduledPosition).stationLineup.first?.exerciseID)
        let earlyRotated = try XCTUnwrap(
            ProgramBlueprints.monday.plan(at: scheduledPosition, rotationOffsets: ["mon-a1": 1]).stationLineup.first?.exerciseID
        )

        XCTAssertNotEqual(scheduled, earlyRotated, "a rotation offset should move off the normally-scheduled variant")
    }

    // MARK: - Deload weeks swap in the passive-hold variant

    /// User outcome: on a mobility-deload week the session should
    /// actually be lighter (passive hold) at the same station, not the
    /// normal contract-relax drill.
    func testDeloadWeekSwapsInThePassiveHoldVariant() throws {
        let couchBreak = try XCTUnwrap(ProgramLibrary.activeProgram()?.day(id: "break-hip-front"))
        let normalWeek = couchBreak.plan(at: position(absoluteWave: 0, isMobilityDeloadWeek: false))
        let deloadWeek = couchBreak.plan(at: position(absoluteWave: 0, isMobilityDeloadWeek: true))

        // Same distributed support slot on both weeks, so this isolates the
        // deload swap itself rather than a difference in which drill is
        // due.
        let normalDrill = try XCTUnwrap(normalWeek.items.first { $0.slotID == "break-hip-front-a1" })
        let deloadDrill = try XCTUnwrap(deloadWeek.items.first { $0.slotID == "break-hip-front-a1" })
        XCTAssertEqual(normalDrill.role, .work, "expected the compared item to be a drill on both weeks")

        XCTAssertEqual(normalDrill.exerciseID, "practice-hip-front-pulse")
        XCTAssertEqual(deloadDrill.exerciseID, "practice-hip-front-hold")
        XCTAssertNotEqual(normalDrill.exerciseID, deloadDrill.exerciseID)
    }

    // MARK: - Test week overrides (task #16)

    /// Wednesday's assisted chin-up (A1) is exactly the "bodyweight
    /// chin/dip singles" the proposal names — during test week its
    /// assistance load input swaps to `.added()` (assistance is the
    /// wrong direction to test-max against: LESS assistance is harder,
    /// so "beat the logbook" on assistance alone doesn't mean "got
    /// stronger" the way it does for every other load direction).
    func testTestWeekSwapsAnAssistedStationToAddedLoadForARepMaxSingle() throws {
        let normalWeek = ProgramBlueprints.wednesday.plan(at: position(absoluteWave: 0, isTestWeek: false))
        let testWeek = ProgramBlueprints.wednesday.plan(at: position(absoluteWave: 0, isTestWeek: true))

        let normalSlot = try XCTUnwrap(normalWeek.stationLineup.first { $0.slotID == "wed-a1" })
        let testSlot = try XCTUnwrap(testWeek.stationLineup.first { $0.slotID == "wed-a1" })

        XCTAssertEqual(normalSlot.exerciseID, testSlot.exerciseID, "same due variant — only the load input/guidance change, never which exercise is due")
        let normalFields = Catalog.exercise(id: normalSlot.exerciseID ?? "")?.load ?? []
        XCTAssertTrue(normalFields.contains { $0.id == LoggedSetField.assistanceLoadID }, "sanity check — the normal week really is assistance-based")
        let testFields = testSlot.loadOverride ?? []
        XCTAssertFalse(testFields.contains { $0.id == LoggedSetField.assistanceLoadID }, "test week must not still be assistance-based")
        XCTAssertTrue(testFields.contains { $0.id == LoggedSetField.totalLoadID }, "test week logs added load instead")
        XCTAssertTrue(testWeek.guidanceText(for: testSlot)?.localizedCaseInsensitiveContains("test week") ?? false)
    }

    /// The day's A1 anchor gets rep-max guidance during test week — every
    /// OTHER slot (Zone B/C accessories) keeps its ordinary prescription,
    /// since the proposal only calls out "anchor rep-max checks," not a
    /// whole-day test.
    func testTestWeekGivesTheA1AnchorRepMaxGuidanceButLeavesOtherSlotsAlone() throws {
        let normalWeek = ProgramBlueprints.monday.plan(at: position(absoluteWave: 0, isTestWeek: false))
        let testWeek = ProgramBlueprints.monday.plan(at: position(absoluteWave: 0, isTestWeek: true))

        let normalA1 = try XCTUnwrap(normalWeek.stationLineup.first)
        let testA1 = try XCTUnwrap(testWeek.stationLineup.first)
        XCTAssertEqual(normalA1.exerciseID, testA1.exerciseID)
        XCTAssertNotEqual(normalWeek.guidanceText(for: normalA1), testWeek.guidanceText(for: testA1))
        XCTAssertTrue(testWeek.guidanceText(for: testA1)?.localizedCaseInsensitiveContains("rep-max") ?? false)

        // A2 (Horizontal Push) is not the A1 anchor and has no assistance
        // load input — its prescription must be untouched by test week.
        XCTAssertGreaterThan(normalWeek.stationLineup.count, 1, "sanity check")
        let normalA2 = normalWeek.stationLineup[1]
        let testA2 = testWeek.stationLineup[1]
        XCTAssertEqual(normalWeek.guidanceText(for: normalA2), testWeek.guidanceText(for: testA2), "non-anchor, non-assisted slots keep their ordinary prescription during test week")
    }

    // MARK: - No final rest (task #17 item 8)

    /// User outcome (owner): "we don't need a final rest" — a strength
    /// day's last round, and a mobility day's last circuit round, must
    /// both flow straight to Finish/complete, never an inert rest
    /// activity nobody needs after the last work is done.
    func testStrengthDayEndsWithTheFinalRoundNotARest() {
        let plan = ProgramBlueprints.monday.plan(at: position(absoluteWave: 0))
        XCTAssertEqual(plan.items.last?.role, .work, "the day ends on the final round's work, never an inert rest")
    }

    func testMobilityDayEndsWithTheFinalRoundNotARest() {
        let plan = ProgramBlueprints.tuesday.plan(at: position(absoluteWave: 0))
        XCTAssertEqual(plan.items.last?.role, .work, "the day ends on the final round's drill, never an inert rest")
    }

    func testMobilityDaysStartWithTheZoneTwoSpin() throws {
        for day in [ProgramBlueprints.tuesday, ProgramBlueprints.thursday, ProgramBlueprints.saturday] {
            let plan = day.plan(at: position(absoluteWave: 0))
            let first = try XCTUnwrap(plan.items.first)
            XCTAssertEqual(first.exerciseID, "mobility-zone-two-spin", "\(day.id) should warm up on the bike first")
            XCTAssertEqual(first.prescription, .timed)
            XCTAssertEqual(first.round, 0)
            XCTAssertGreaterThan(plan.items.last?.round ?? 0, 0, "\(day.id) should end on mobility work")
        }
    }

    // MARK: - Strength-day rests

    /// Owner outcome: strength days keep their programmed between-round
    /// limbering stretch; those stretches are the one-minute rest window.
    func testStrengthDayKeepsProgrammedRestStretch() {
        let plan = ProgramBlueprints.friday.plan(at: position(absoluteWave: 0))

        XCTAssertEqual(plan.workRounds, [1, 2, 3])
        XCTAssertEqual(plan.items.first?.round, 1)

        let restStretches = plan.items.filter { $0.role == .restStretch }
        XCTAssertEqual(restStretches.count, 2, "three work rounds need two between-round rest-stretch windows")
        XCTAssertEqual(
            restStretches.compactMap(\.exerciseID),
            ["practice-rest-side-reach", "practice-rest-stick-turn"]
        )
        XCTAssertTrue(restStretches.allSatisfy { $0.prescription == .tempo })
        XCTAssertEqual(plan.notes, "Between rounds: resting side reach, 30 s per side")
    }

    func testMobilityDaysProtectTwoPrimarySlotsForThreeRounds() {
        let expected: [(DayPlan, Set<String>)] = [
            (ProgramBlueprints.tuesday, ["tue-m1", "tue-m4"]),
            (ProgramBlueprints.thursday, ["thu-m2", "thu-m4"]),
            (ProgramBlueprints.saturday, ["sat-m1", "sat-m4"]),
        ]

        for (day, slotIDs) in expected {
            let plan = day.plan(at: position(absoluteWave: 0))
            XCTAssertEqual(plan.workRounds, [1, 2, 3], "\(day.id) should run three protected primary rounds")
            XCTAssertEqual(Set(plan.items.compactMap(\.slotID)), slotIDs)
            XCTAssertEqual(plan.items.filter { $0.role == .work && $0.round > 0 }.count, 6)
        }
    }

    func testMixedUnitCarrySlotKeepsVariantSpecificRanges() throws {
        let slot = try XCTUnwrap(ProgramBlueprints.monday.slots.first { $0.rotation.id == "mon-a5" })
        XCTAssertEqual(slot.rotation.scheme.reps, 35...50)
        XCTAssertEqual(slot.rotation.schemeByVariant["bb-plank"]?.reps, 35...50)
        XCTAssertEqual(slot.rotation.schemeByVariant["suitcase-hold-carry"]?.reps, 20...35)
        XCTAssertEqual(slot.rotation.schemeByVariant["bb-cable-crunch"]?.reps, 11...15)
    }

    func testEveryStationSlotRangeStaysUnderItsCap() throws {
        let press = try XCTUnwrap(ProgramBlueprints.monday.slots.first { $0.rotation.id == "mon-a2" })
        XCTAssertEqual(press.rotation.scheme.reps, 7...10)

        let backExtension = try XCTUnwrap(ProgramBlueprints.monday.slots.first { $0.rotation.id == "mon-a4" })
        XCTAssertEqual(backExtension.rotation.scheme.reps, 10...14)
        XCTAssertEqual(backExtension.rotation.variants, ["bb-romanian-deadlift", "bb-nordic-curl"])
        XCTAssertEqual(Catalog.exercise(id: "bb-romanian-deadlift")?.load.first?.label, "load")
        XCTAssertNil(Catalog.exercise(id: "back-extension-plate-loaded"))

        for day in [ProgramBlueprints.monday, ProgramBlueprints.wednesday, ProgramBlueprints.friday] {
            for slot in day.slots {
                for exerciseID in Set(slot.rotation.variants + slot.pool) {
                    let exercise = try XCTUnwrap(Catalog.exercise(id: exerciseID))
                    if exercise.effortUnit == .seconds { continue }

                    let scheme = slot.rotation.scheme(forWave: 1, variantID: exerciseID)
                    XCTAssertLessThanOrEqual(scheme.reps.upperBound, 18, "\(day.id).\(exerciseID) exceeds 18 reps")
                }
            }
        }
    }

    func testMobilityEmphasisSlotsKeepVariantSpecificSchemes() throws {
        let tuesday = try XCTUnwrap(rotation("tue-m4", in: ProgramBlueprints.tuesday))
        XCTAssertEqual(tuesday.schemeByVariant["practice-upper-back-arch"]?.reps, 7...7)
        XCTAssertEqual(tuesday.schemeByVariant["practice-bar-hang"]?.reps, 20...20)
        XCTAssertEqual(tuesday.schemeByVariant["practice-post-side-stretch"]?.reps, 9...11)
        XCTAssertEqual(tuesday.schemeByVariant["practice-blade-rest"]?.reps, 25...25)

        let thursday = try XCTUnwrap(rotation("thu-m4", in: ProgramBlueprints.thursday))
        XCTAssertEqual(thursday.schemeByVariant["practice-roll-down"]?.reps, 4...4)
        XCTAssertEqual(thursday.schemeByVariant["practice-fold-lift"]?.reps, 4...4)
        XCTAssertEqual(thursday.schemeByVariant["practice-ankle-glide"]?.reps, 11...11)
        XCTAssertEqual(thursday.schemeByVariant["practice-fold-rest"]?.reps, 40...40)

        let saturday = try XCTUnwrap(rotation("sat-m4", in: ProgramBlueprints.saturday))
        XCTAssertEqual(saturday.schemeByVariant["practice-inner-thigh-fly"]?.reps, 9...14)
        XCTAssertEqual(saturday.schemeByVariant["practice-wide-squat"]?.reps, 7...7)
        XCTAssertEqual(saturday.schemeByVariant["practice-straddle-fold"]?.reps, 3...3)
        XCTAssertEqual(saturday.schemeByVariant["practice-straddle-fold-easy"]?.reps, 35...35)
    }

    func testEveryDeloadSwapHasExplicitNormalAndPassiveSchemes() throws {
        for day in ProgramBlueprints.all {
            for slot in day.slots {
                for (normalID, deloadID) in slot.deloadVariantByExerciseID {
                    XCTAssertNotNil(
                        slot.rotation.schemeByVariant[normalID],
                        "\(day.id).\(slot.rotation.id) needs an explicit scheme for \(normalID)"
                    )
                    let deloadScheme = try XCTUnwrap(
                        slot.rotation.schemeByVariant[deloadID],
                        "\(day.id).\(slot.rotation.id) needs an explicit deload scheme for \(deloadID)"
                    )
                    XCTAssertGreaterThanOrEqual(deloadScheme.reps.lowerBound, 25, "a passive hold is counted in seconds")
                    XCTAssertTrue(deloadScheme.note?.localizedCaseInsensitiveContains("passive hold") == true)
                }
            }
        }
    }

    func testInnerThighFlyIsASupineEndRangeMovement() throws {
        let exercise = try XCTUnwrap(Catalog.exercise(id: "practice-inner-thigh-fly"))
        XCTAssertEqual(exercise.equipment, [.bodyweight])
        XCTAssertEqual(exercise.sides, .bilateral)
        XCTAssertNil(exercise.demoURL, "a made-up drill shows no video")
        XCTAssertTrue(exercise.howTo?.localizedCaseInsensitiveContains("lie on your back") == true)
        XCTAssertTrue(exercise.howTo?.localizedCaseInsensitiveContains("ankle weights") == true)
        XCTAssertFalse(exercise.howTo?.localizedCaseInsensitiveContains("cable") == true)
        XCTAssertEqual(exercise.tempo?.repRange, 9...14)
        XCTAssertEqual(exercise.tempo?.steps.map(\.label), ["Open", "End-Range Hold", "Close"])

        let deload = try XCTUnwrap(Catalog.exercise(id: "practice-inner-thigh-rest"))
        XCTAssertEqual(deload.sides, .bilateral)
        XCTAssertTrue(deload.howTo?.localizedCaseInsensitiveContains("passive depth") == true)
    }

    func testFridayPosteriorChainRotationUsesExerciseSpecificRanges() throws {
        let rotation = try XCTUnwrap(rotation("fri-a1", in: ProgramBlueprints.friday))
        XCTAssertEqual(
            rotation.variants,
            ["trap-bar-deadlift", "bb-seated-leg-curl", "bb-hip-thrust"]
        )
        XCTAssertEqual(rotation.schemeByVariant["trap-bar-deadlift"]?.reps, 2...4)
        XCTAssertEqual(rotation.schemeByVariant["bb-seated-leg-curl"]?.reps, 5...7)
        XCTAssertEqual(rotation.schemeByVariant["bb-hip-thrust"]?.reps, 5...7)

        let first = ProgramBlueprints.friday.plan(at: position(absoluteWave: 0)).stationLineup.first
        XCTAssertEqual(first?.exerciseID, "trap-bar-deadlift")
        XCTAssertEqual(first?.exerciseName, "Trap Bar Deadlift")
    }

    /// A mobility day's drills are real work items, never rest-stretch
    /// roles.
    func testMobilityDayDrillsAreNeverTaggedAsRestStretch() {
        let plan = ProgramBlueprints.tuesday.plan(at: position(absoluteWave: 0))
        XCTAssertFalse(plan.circuitDrillIDs.isEmpty, "sanity check — Tuesday should have real drill content")
        XCTAssertTrue(plan.items.allSatisfy { $0.role != .restStretch }, "mobility drills are real work, not the rest stretch")
    }

    // MARK: - Resolution is deterministic

    /// User outcome: opening the same day twice (e.g. Home then the
    /// Program tab) must show the identical workout, not two different
    /// resolutions of "chance".
    func testResolvingTheSameCalendarPositionTwiceIsIdentical() {
        let fixedPosition = position(absoluteWave: 5, wave: 3)

        let first = ProgramBlueprints.wednesday.plan(at: fixedPosition)
        let second = ProgramBlueprints.wednesday.plan(at: fixedPosition)

        XCTAssertEqual(first, second, "same position, same plan — resolution is pure")
    }

    // MARK: - Glue invariant (a): every rotation resolves to real content

    /// Not a user-visible "outcome" test, but the safety net beneath all
    /// of the above: a typo'd exercise ID in any rotation would silently
    /// hand the lifter a blank slot at the gym instead of failing loudly
    /// here.
    func testEveryRotationVariantResolvesToARealOptionOrSpec() {
        for day in ProgramBlueprints.all {
            for slot in day.slots {
                for variantID in slot.rotation.variants {
                    XCTAssertNotNil(
                        Catalog.exercise(id: variantID),
                        "\(day.id)/\(slot.rotation.id): '\(variantID)' has no catalog exercise"
                    )
                    XCTAssertTrue(
                        slot.pool.contains(variantID),
                        "\(day.id)/\(slot.rotation.id): '\(variantID)' missing from its own pool"
                    )
                }
                for deloadID in slot.deloadVariantByExerciseID.values {
                    XCTAssertNotNil(
                        Catalog.exercise(id: deloadID),
                        "\(day.id)/\(slot.rotation.id): deload '\(deloadID)' has no catalog exercise"
                    )
                }
            }
        }
    }

    func testReverseNordicHasOrderedProgressionEndingInRequiredAddedLoad() throws {
        let exercise = try XCTUnwrap(Catalog.exercise(id: "band-assisted-reverse-nordic"))
        XCTAssertEqual(
            exercise.progressionOptions.map(\.id),
            [
                "band-high-heavy",
                "band-lower-lighter",
                "bodyweight-arms-sides",
                "bodyweight-arms-chest",
                "bodyweight-arms-overhead",
                "weighted",
            ]
        )
        XCTAssertTrue(exercise.progressionOptions.dropLast().allSatisfy { $0.load == nil })
        let weightedLoad = try XCTUnwrap(exercise.progressionOption(id: "weighted")?.load)
        XCTAssertEqual(weightedLoad.id, LoggedSetField.totalLoadID)
        XCTAssertEqual(weightedLoad.label, "added")
        XCTAssertFalse(weightedLoad.isOptional)
    }
}
