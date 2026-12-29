import XCTest
@testable import WorkoutCore

/// `RotationTimeline` — the pure math behind the Program tab's rotation
/// table. The critical invariant: the table can never disagree with what
/// a lifter actually gets served, so `currentName`/`nextName` are
/// cross-checked directly against `DayPlan.resolve` at the same
/// position rather than trusted in isolation.
final class RotationTimelineTests: XCTestCase {
    private func position(absoluteWave: Int, weekInWave: Int, wave: Int = 1) -> ProgramClock.Position {
        ProgramClock.Position(
            macrocycle: 1,
            wave: wave,
            weekInWave: weekInWave,
            weekInCycle: (wave - 1) * PeriodizationStructure.classic.weeksPerWave + weekInWave,
            absoluteWave: absoluteWave,
            isTestWeek: false,
            isMobilityDeloadWeek: false
        )
    }

    // MARK: - weeksUntilRotation math

    func testCadenceOneRotatesInThreeTwoOneAcrossAWave() {
        let rotation = SlotRotation(
            id: "test-a1",
            role: "A1",
            variants: ["a", "b", "c"],
            cadenceWaves: 1,
            scheme: RepScheme(rounds: 4, reps: 4...6)
        )

        XCTAssertEqual(RotationTimeline.weeksUntilRotation(rotation: rotation, position: position(absoluteWave: 0, weekInWave: 1)), 3)
        XCTAssertEqual(RotationTimeline.weeksUntilRotation(rotation: rotation, position: position(absoluteWave: 0, weekInWave: 2)), 2)
        XCTAssertEqual(RotationTimeline.weeksUntilRotation(rotation: rotation, position: position(absoluteWave: 0, weekInWave: 3)), 1)
    }

    func testCadenceTwoRotationMidHoldCountsBothRemainingWaves() {
        let rotation = SlotRotation(
            id: "test-m4",
            role: "M4",
            variants: ["a", "b", "c"],
            cadenceWaves: 2,
            scheme: RepScheme(rounds: 3, reps: 6...8)
        )

        // absoluteWave 0: first of the 2-wave hold. weekInWave 1 -> the
        // full hold (2 waves) is still ahead: 2 waves * 3 weeks = 6.
        XCTAssertEqual(RotationTimeline.weeksUntilRotation(rotation: rotation, position: position(absoluteWave: 0, weekInWave: 1)), 6)
        // absoluteWave 1: second (last) wave of the hold, weekInWave 2 ->
        // only that wave's remaining weeks count: 3-2+1 = 2.
        XCTAssertEqual(RotationTimeline.weeksUntilRotation(rotation: rotation, position: position(absoluteWave: 1, weekInWave: 2, wave: 2)), 2)
        // absoluteWave 2: a fresh hold starts (rotation just advanced),
        // weekInWave 1 -> back to the full 6-week count.
        XCTAssertEqual(RotationTimeline.weeksUntilRotation(rotation: rotation, position: position(absoluteWave: 2, weekInWave: 1, wave: 3)), 6)
    }

    // MARK: - previous/current/next naming

    func testCurrentNameResolvesToTheDueVariantsDisplayName() {
        let rotation = SlotRotation(
            id: "test-a1",
            role: "A1",
            variants: ["ex-a", "ex-b", "ex-c"],
            cadenceWaves: 1,
            scheme: RepScheme(rounds: 4, reps: 4...6)
        )
        let names = ["ex-a": "Exercise A", "ex-b": "Exercise B", "ex-c": "Exercise C"]
        let timeline = RotationTimeline(rotation: rotation, position: position(absoluteWave: 1, weekInWave: 1, wave: 2)) { names[$0] ?? $0 }

        XCTAssertEqual(timeline.previousName, "Exercise A")
        XCTAssertEqual(timeline.currentName, "Exercise B")
        XCTAssertEqual(timeline.nextName, "Exercise C")
    }

    // MARK: - Cross-check against DayPlan.resolve (the "can't disagree with Home" invariant)

    func testStrengthAnchorTimelineCurrentNameMatchesResolvedSlot() {
        let waveTwoPosition = position(absoluteWave: 1, weekInWave: 1, wave: 2)

        guard let mondayA1 = ProgramBlueprints.monday.slots.first(where: { $0.rotation.id == "mon-a1" }) else {
            return XCTFail("missing mon-a1 rotation")
        }
        let timeline = RotationTimeline(slot: mondayA1, at: waveTwoPosition)
        let resolvedSlot = ProgramBlueprints.monday.plan(at: waveTwoPosition).stationLineup.first

        XCTAssertEqual(timeline.currentName, resolvedSlot?.exerciseName)
    }

    func testMobilityEmphasisTimelineCurrentNameMatchesResolvedActivity() throws {
        let waveOnePosition = position(absoluteWave: 0, weekInWave: 1, wave: 1)

        guard let tueM4 = ProgramBlueprints.tuesday.slots.first(where: { $0.rotation.id == "tue-m4" }) else {
            return XCTFail("missing tue-m4 rotation")
        }
        let timeline = RotationTimeline(slot: tueM4, at: waveOnePosition)

        let resolved = ProgramBlueprints.tuesday.plan(at: waveOnePosition)
        let m4Item = try XCTUnwrap(resolved.items.first { $0.slotID == "tue-m4" && $0.round == 1 })

        XCTAssertEqual(timeline.currentName, m4Item.exerciseName)
    }

    // MARK: - trackedTimelines coverage

    func testTrackedTimelinesCoversAllSevenNamedRotations() {
        let timelines = RotationTimeline.trackedTimelines(at: position(absoluteWave: 0, weekInWave: 1))

        XCTAssertEqual(timelines.map(\.timeline.rotationID).sorted(), [
            "fri-a1", "mon-a1", "sat-m4", "thu-m4", "tue-m4", "wed-a1", "wed-a4",
        ])
    }

    // MARK: - Manual rotation offset flow (early-rotate accept)

    /// The tab-equals-Home invariant extended to a nonzero offset: once a
    /// slot has an accepted early-rotate offset, `DayPlan.resolve`
    /// and `RotationTimeline` must still agree on which variant is due.
    func testStrengthAnchorTimelineWithOffsetMatchesResolvedSlotWithSameOffset() {
        let position = position(absoluteWave: 0, weekInWave: 1)

        guard let mondayA1 = ProgramBlueprints.monday.slots.first(where: { $0.rotation.id == "mon-a1" }) else {
            return XCTFail("missing mon-a1 rotation")
        }
        let timeline = RotationTimeline(slot: mondayA1, at: position, extraOffset: 1)
        let resolvedSlot = ProgramBlueprints.monday.plan(at: position, rotationOffsets: ["mon-a1": 1]).stationLineup.first

        XCTAssertEqual(timeline.currentName, resolvedSlot?.exerciseName)
        XCTAssertEqual(timeline.currentExerciseID, resolvedSlot?.exerciseID)
        // Confirms the offset actually moved something, not a no-op.
        let unoffsetTimeline = RotationTimeline(slot: mondayA1, at: position)
        XCTAssertNotEqual(timeline.currentExerciseID, unoffsetTimeline.currentExerciseID)
    }

    func testTrackedTimelinesHonorsStoredRotationOffsets() {
        let position = position(absoluteWave: 0, weekInWave: 1)
        let timelines = RotationTimeline.trackedTimelines(at: position, rotationOffsets: ["mon-a1": 2])
        let mondayTimeline = timelines.first { $0.timeline.rotationID == "mon-a1" }?.timeline

        let resolvedSlot = ProgramBlueprints.monday.plan(at: position, rotationOffsets: ["mon-a1": 2]).stationLineup.first

        XCTAssertEqual(mondayTimeline?.currentExerciseID, resolvedSlot?.exerciseID)
    }
}
