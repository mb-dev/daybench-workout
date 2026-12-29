import XCTest
@testable import WorkoutCore
@testable import WorkoutFlow

final class EntryKeypadInputTests: XCTestCase {
    private func fields(load: String = "135", reps: String = "-") -> [ExerciseEntryEditorField] {
        [
            ExerciseEntryEditorField(id: "load:total", label: "load", valueText: load),
            ExerciseEntryEditorField(id: "effort", label: "reps", valueText: reps),
        ]
    }

    func testOperatorWithNothingTypedStartsFromTheShownValue() {
        var input = EntryKeypadInput(selectedFieldID: "load:total", draft: "")
        XCTAssertEqual(input.apply(key: "+", valueFields: fields()), .draftChanged)
        XCTAssertEqual(input.draft, "135+")
        input.apply(key: "1", valueFields: fields())
        input.apply(key: "0", valueFields: fields())
        XCTAssertEqual(NumericExpression.parse(input.draft).value, 145)
    }

    func testOperatorWithNoValueAndNoDraftIsIgnored() {
        var input = EntryKeypadInput(selectedFieldID: "effort", draft: "")
        input.apply(key: "×", valueFields: fields())
        XCTAssertEqual(input.draft, "")
    }

    func testOperatorAfterTypingKeepsTheDraftNotTheShownValue() {
        var input = EntryKeypadInput(selectedFieldID: "load:total", draft: "")
        input.apply(key: "9", valueFields: fields())
        input.apply(key: "5", valueFields: fields())
        input.apply(key: "-", valueFields: fields())
        XCTAssertEqual(input.draft, "95-")
    }

    func testNextWrapsAndClearsTheDraftWithoutReportingAChange() {
        var input = EntryKeypadInput(selectedFieldID: "load:total", draft: "22")
        XCTAssertEqual(input.apply(key: "next", valueFields: fields()), .selectionMoved)
        XCTAssertEqual(input.selectedFieldID, "effort")
        XCTAssertEqual(input.draft, "")
        input.apply(key: "next", valueFields: fields())
        XCTAssertEqual(input.selectedFieldID, "load:total", "wraps around")
    }

    func testDecimalPointOncePerNumber() {
        var input = EntryKeypadInput(selectedFieldID: "effort", draft: "")
        input.apply(key: ".", valueFields: fields())
        input.apply(key: ".", valueFields: fields())
        XCTAssertEqual(input.draft, "0.")
        input.apply(key: "5", valueFields: fields())
        input.apply(key: "+", valueFields: fields())
        input.apply(key: ".", valueFields: fields())
        XCTAssertEqual(input.draft, "0.5+0.")
    }
}
