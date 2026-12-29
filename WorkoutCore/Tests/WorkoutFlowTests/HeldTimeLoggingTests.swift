import XCTest
import SwiftData
@testable import WorkoutFlow
@testable import WorkoutCore

/// Mobility is dosed in minutes actually held, so every tempo row must
/// carry the engine-measured seconds, partial work must survive a skip,
/// and an asserted ✓ must never masquerade as a measurement.
@MainActor
final class HeldTimeLoggingTests: XCTestCase {
    private typealias F = HeldTimeFixtures

    private func driver(
        _ items: [PlannedItem],
        category: WorkoutCategory = .mobility,
        roundStyle: RoundStyle = .circuit
    ) -> ScenarioDriver {
        let driver = ScenarioDriver(anchorDate: F.start, calendar: F.calendar)
        XCTAssertTrue(driver.engine.start(plan: F.plan(category: category, roundStyle: roundStyle, items: items)))
        return driver
    }

    private func tempoItem(_ id: String = "drill", _ exerciseID: String = F.bilateralDrill, role: PlanRole = .work) -> PlannedItem {
        F.item(id, exerciseID: exerciseID, role: role, prescription: .tempo)
    }

    func testRunningADrillToTheEndLogsMeasuredHeldSecondsPerSideWithRegion() throws {
        let item = tempoItem("lat", F.perSideDrill)
        let driver = driver([item])
        driver.engine.toggleTempo(for: item)
        F.run(driver, seconds: 40)
        XCTAssertEqual(driver.engine.entry(for: item.id).tempo?.mode, .paused, "waits at the side switch")
        driver.engine.toggleTempo(for: item)
        F.run(driver, seconds: 40)
        XCTAssertEqual(driver.engine.entry(for: item.id).tempo?.mode, .complete)

        driver.engine.completeTempoItem(item)
        XCTAssertTrue(driver.endSession())

        let rows = F.sets(driver, itemID: item.id)
        XCTAssertEqual(rows.map(\.side), [.left, .right])
        XCTAssertEqual(rows.map(\.heldSeconds), [40, 40])
        XCTAssertEqual(rows.map(\.reps), [1, 1])
        XCTAssertEqual(rows.map(\.regionID), ["lats-shoulders", "lats-shoulders"])
    }

    func testPausedTimeIsNotHeldTime() throws {
        let item = tempoItem()
        let driver = driver([item])
        driver.engine.toggleTempo(for: item)
        F.run(driver, seconds: 5)
        driver.engine.toggleTempo(for: item)          // pause
        F.run(driver, seconds: 100)
        driver.engine.toggleTempo(for: item)          // resume
        F.run(driver, seconds: 3)

        driver.engine.skipCurrentStep()

        XCTAssertEqual(F.sets(driver, itemID: item.id).map(\.heldSeconds), [8])
    }

    func testSkippingAfterTheTimerRanKeepsPartialWork() throws {
        let item = tempoItem()
        let driver = driver([item])
        driver.engine.toggleTempo(for: item)
        F.run(driver, seconds: 12)

        driver.engine.skipCurrentStep()

        let row = try XCTUnwrap(F.sets(driver, itemID: item.id).first)
        XCTAssertEqual(row.heldSeconds, 12)
        XCTAssertEqual(row.reps, 0, "no pass finished")
        XCTAssertEqual(row.targetReps, 1)
        XCTAssertEqual(row.regionID, "adductors")
        XCTAssertEqual(driver.engine.entry(for: item.id).status, .skipped)
    }

    func testUndoingASkipRemovesItsPartialRowsSoTheDrillLogsOnlyOnce() throws {
        let item = tempoItem()
        let later = tempoItem("later")
        let driver = driver([item, later])
        driver.engine.toggleTempo(for: item)
        F.run(driver, seconds: 12)
        driver.engine.skipCurrentStep()
        XCTAssertEqual(F.sets(driver, itemID: item.id).count, 1)
        XCTAssertTrue(driver.engine.canUndoSkip)

        XCTAssertTrue(driver.engine.undoSkip())
        XCTAssertTrue(driver.fetchLoggedSets().isEmpty, "the skip's partial row is withdrawn with the skip")
        let tempo = try XCTUnwrap(driver.engine.entry(for: item.id).tempo)
        XCTAssertEqual(tempo.mode, .paused)
        XCTAssertEqual(tempo.heldSeconds, 12, "measured time is kept for the resumed drill")

        driver.engine.toggleTempo(for: item)
        F.run(driver, seconds: 5)
        driver.engine.skipCurrentStep()
        XCTAssertEqual(F.sets(driver, itemID: item.id).map(\.heldSeconds), [17])
    }

    func testSkippingOneSideAfterTheOtherFinishedKeepsOnlyTheWorkedSide() throws {
        let item = tempoItem("lat", F.perSideDrill)
        let driver = driver([item])
        driver.engine.toggleTempo(for: item)
        F.run(driver, seconds: 40)

        driver.engine.skipCurrentStep()

        let rows = F.sets(driver, itemID: item.id)
        XCTAssertEqual(rows.map(\.side), [.left])
        XCTAssertEqual(rows.map(\.heldSeconds), [40])
        XCTAssertEqual(rows.map(\.reps), [1])
    }

    func testSkippingANeverStartedDrillStillWritesNothing() throws {
        let item = tempoItem()
        let driver = driver([item])
        driver.engine.skipCurrentStep()
        XCTAssertTrue(driver.fetchLoggedSets().isEmpty)
    }

    func testManualCheckOnANeverStartedDrillAssertsPassesButMeasuresNothing() throws {
        let item = tempoItem()
        let driver = driver([item])
        driver.engine.completeTempoItem(item)

        let row = try XCTUnwrap(F.sets(driver, itemID: item.id).first)
        XCTAssertEqual(row.reps, 1, "the athlete's assertion is still logged")
        XCTAssertNil(row.heldSeconds, "an assertion is not a measurement")
        XCTAssertEqual(row.regionID, "adductors", "region is stamped even when nothing was measured")
    }

    func testRestStretchWithATempoSpecRecordsHeldSeconds() throws {
        let stretch = tempoItem("stretch", F.bilateralDrill, role: .restStretch)
        let driver = driver([stretch], category: .strength)
        XCTAssertEqual(driver.engine.phase, .exercise)
        driver.engine.toggleTempo(for: stretch)
        F.run(driver, seconds: 46)
        XCTAssertEqual(driver.engine.entry(for: stretch.id).tempo?.mode, .complete)

        driver.engine.completeTempoItem(stretch)

        let row = try XCTUnwrap(F.sets(driver, itemID: stretch.id).first)
        XCTAssertEqual(row.heldSeconds, 46, "6 s Enter + 40 s Hold")
        XCTAssertEqual(row.reps, 1)
    }

    func testHeldTimeSurvivesTheSessionStateEncodeDecodeCrashRestoreUses() throws {
        let item = tempoItem()
        let driver = driver([item])
        driver.engine.toggleTempo(for: item)
        F.run(driver, seconds: 7)

        // `SessionStateStore` is one shared UserDefaults key, so round-trip
        // the engine's state directly rather than reading the global slot.
        let live = try XCTUnwrap(driver.engine.state)
        let restored = try JSONDecoder().decode(SessionState.self, from: JSONEncoder().encode(live))
        XCTAssertEqual(restored.entries[item.id]?.tempo?.heldSeconds, 7)
        driver.reset()
    }

    func testStationRowsCarryTheExercisesRegion() throws {
        let station = F.item(
            "hip", exerciseID: "practice-rest-hip-switch", prescription: .effort(reps: 1...1, note: nil)
        )
        let driver = driver([station], category: .strength, roundStyle: .stations)
        driver.engine.setEffort(1, for: station.id)
        driver.engine.confirmEntry(for: station)
        XCTAssertTrue(driver.endSession())

        let row = try XCTUnwrap(F.sets(driver, itemID: station.id).first)
        XCTAssertEqual(row.regionID, "hip-rotators")
        XCTAssertNil(row.heldSeconds)
    }
}
