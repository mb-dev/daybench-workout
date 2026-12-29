import XCTest
import WorkoutCore
import WorkoutFlow
@testable import WorkoutApp

final class BodyWeightEntryDraftTests: XCTestCase {
    func testDraftAppliesEditedNativeUnitAndTrimmedNote() {
        let entry = BodyWeightEntry(
            date: Date(timeIntervalSince1970: 100),
            weight: LoggedWeight(value: 80, unit: .kg),
            note: "Before"
        )

        var draft = BodyWeightEntryDraft(entry: entry)
        draft.date = Date(timeIntervalSince1970: 500)
        draft.weightText = " 181.5 "
        draft.unit = .lbs
        draft.note = "  Morning weigh-in  "

        XCTAssertTrue(draft.canSave)
        draft.apply(to: entry)

        XCTAssertEqual(entry.date, Date(timeIntervalSince1970: 500))
        XCTAssertEqual(entry.weight.value, 181.5, accuracy: 0.01)
        XCTAssertEqual(entry.weight.unit, .lbs)
        XCTAssertEqual(entry.note, "Morning weigh-in")
    }

    func testDraftAllowsBlankNote() {
        let entry = BodyWeightEntry(weight: LoggedWeight(value: 180, unit: .lbs), note: "Before")
        var draft = BodyWeightEntryDraft(entry: entry)

        draft.note = "   "
        draft.apply(to: entry)

        XCTAssertNil(entry.note)
    }

    func testDraftRejectsBlankInvalidAndOutOfRangeWeight() {
        var draft = BodyWeightEntryDraft(weight: LoggedWeight(value: 180, unit: .lbs))

        draft.weightText = ""
        XCTAssertFalse(draft.canSave)

        draft.weightText = "abc"
        XCTAssertFalse(draft.canSave)

        draft.weightText = "0"
        XCTAssertFalse(draft.canSave)

        draft.weightText = "1000.5"
        XCTAssertFalse(draft.canSave)

        draft.weightText = "199.5"
        XCTAssertTrue(draft.canSave)
    }
}
