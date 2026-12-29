import XCTest
import SwiftData
@testable import WorkoutFlow
@testable import WorkoutCore

/// A finished strength row stays editable *during the live session*, not
/// only after the fact. The rail must surface a done station as an
/// editable row — logged-value pills read from the persisted set, an edit
/// handle — and an edit must rewrite that same `LoggedSet` in place,
/// visible immediately in the row model the UI re-renders from. This is
/// the mid-session analog of `EditPersistedRoundScenarioTests`, proven at
/// the `engine.rows` / `engine.loggedSet(for:)` boundary the views bind to.
final class MidSessionEditScenarioTests: XCTestCase {
    private var utcCalendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        calendar.firstWeekday = 2
        return calendar
    }

    private func date(year: Int, month: Int, day: Int) -> Date {
        utcCalendar.date(from: DateComponents(year: year, month: month, day: day))!
    }

    @MainActor
    private func advanceToNextStationsRound(_ driver: ScenarioDriver) {
        while driver.currentSession().phase != .superset, driver.currentSession().phase != .complete {
            driver.engine.skipCurrentStep()
        }
    }

    @MainActor
    private func stationRow(_ driver: ScenarioDriver, itemID: String) -> ExerciseRowModel? {
        driver.engine.rows.compactMap { row -> ExerciseRowModel? in
            if case .exercise(let model) = row, model.itemID == itemID { return model }
            return nil
        }.first
    }

    @MainActor
    func testFinishedStationBecomesAnEditableRowAndEditsRewriteTheLoggedSet() throws {
        let start = date(year: 2026, month: 1, day: 5) // Monday
        let driver = ScenarioDriver(anchorDate: start, calendar: utcCalendar)

        XCTAssertTrue(driver.startTodaysWorkout())
        advanceToNextStationsRound(driver) // step to round 1

        let round1Items = driver.currentSession().stationItems
        let firstItem = try XCTUnwrap(round1Items.first)

        // A round still in progress has no persisted set yet — the row is
        // live, not editable-in-place.
        XCTAssertNil(driver.engine.loggedSet(for: firstItem), "a not-yet-logged station has no set to edit")
        XCTAssertNil(stationRow(driver, itemID: firstItem.id)?.editableSetID)

        for index in round1Items.indices {
            driver.logSet(slot: index, load: 100, reps: 5)
        }
        driver.completeRound()
        advanceToNextStationsRound(driver) // move on so round 1 is now "done"

        // The rail renders round 1's first station as a done, editable row
        // carrying its logged 100 × 5.
        let doneRow = try XCTUnwrap(stationRow(driver, itemID: firstItem.id))
        XCTAssertEqual(doneRow.placement, .done)
        let originalSetID = try XCTUnwrap(doneRow.editableSetID, "a finished strength row is editable in place")
        XCTAssertTrue(doneRow.pills.contains { $0.value.contains("100") }, "the done row shows its logged load")
        XCTAssertTrue(doneRow.pills.contains { $0.value == "5" }, "the done row shows its logged reps")

        // Edit it — the mid-session equivalent of tapping the done row and
        // correcting the numbers.
        driver.engine.editLoggedSet(for: firstItem, loadValue: 205, reps: 9)

        let set = try XCTUnwrap(driver.engine.loggedSet(for: firstItem))
        XCTAssertEqual(set.totalLoad(in: .lbs), 205, accuracy: 0.01, "the persisted set is rewritten in place")
        XCTAssertEqual(set.reps, 9)
        XCTAssertEqual(set.id, originalSetID, "same set — edited, not re-inserted")

        // And the row model (what the rail re-renders from) reflects it.
        let editedRow = try XCTUnwrap(stationRow(driver, itemID: firstItem.id))
        XCTAssertEqual(editedRow.editableSetID, originalSetID)
        XCTAssertTrue(editedRow.pills.contains { $0.value.contains("205") }, "the edit shows immediately on the rail")
        XCTAssertTrue(editedRow.pills.contains { $0.value == "9" })

        // The edit survives to history — same store Progress reads from.
        XCTAssertTrue(driver.endSession())
        let persisted = try XCTUnwrap(driver.fetchLoggedSets().first { $0.id == originalSetID })
        XCTAssertEqual(persisted.totalLoad(in: .lbs), 205, accuracy: 0.01)
        XCTAssertEqual(persisted.reps, 9)
    }
}
