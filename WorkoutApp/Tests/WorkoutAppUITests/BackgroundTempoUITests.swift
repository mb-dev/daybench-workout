import XCTest

final class BackgroundTempoUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    @MainActor
    func testTempoReconcilesAfterTemporarilySwitchingApps() {
        let app = XCUIApplication.onPracticeProgram()
        app.launchEnvironment["UITEST_BACKGROUND_TEMPO"] = "1"
        app.launch()

        let seconds = app.staticTexts["tempo-seconds"].firstMatch
        XCTAssertTrue(seconds.waitForExistence(timeout: 10))
        let before = seconds.label

        XCUIDevice.shared.press(.home)
        let elapsed = expectation(description: "Tempo runs while another app is visible")
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { elapsed.fulfill() }
        wait(for: [elapsed], timeout: 4)

        app.activate()
        XCTAssertTrue(seconds.waitForExistence(timeout: 10))
        XCTAssertNotEqual(
            seconds.label,
            before,
            "foreground reconciliation must consume background wall time instead of restarting the phase"
        )
    }
}
