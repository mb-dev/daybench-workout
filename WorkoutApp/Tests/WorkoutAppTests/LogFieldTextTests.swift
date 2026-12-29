import XCTest
@testable import WorkoutApp

final class LogFieldTextTests: XCTestCase {
    func testEmptyDraftClearsNumericValueWithoutReplacingText() {
        let result = LogFieldText.editResult(for: "", range: 0...1200)

        XCTAssertEqual(result.value, 0)
        XCTAssertNil(result.replacementText)
        XCTAssertEqual(LogFieldText.displayText(for: 0), "")
    }

    func testDecimalDraftParsesWithoutReplacement() {
        let result = LogFieldText.editResult(for: "8.5", range: 0...10)

        XCTAssertEqual(result.value, 8.5)
        XCTAssertNil(result.replacementText)
    }

    func testOutOfRangeDraftClampsAndReplacesText() {
        let result = LogFieldText.editResult(for: "5850", range: 0...100)

        XCTAssertEqual(result.value, 100)
        XCTAssertEqual(result.replacementText, "100")
    }
}
