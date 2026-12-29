import XCTest

extension XCUIApplication {
    /// The app on the made-up program of the package tests. The scheme gives
    /// its environment to the test runner only, so it is handed on here;
    /// without it the app opens on the starter program.
    static func onPracticeProgram() -> XCUIApplication {
        let app = XCUIApplication()
        for name in ["WORKOUT_CONTENT_DIR", "WORKOUT_DEFAULT_PROGRAM"] {
            app.launchEnvironment[name] = ProcessInfo.processInfo.environment[name]
        }
        return app
    }
}
