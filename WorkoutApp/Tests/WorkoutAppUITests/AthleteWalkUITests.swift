import XCTest

/// The athlete walk (docs/athlete-walk.md), mechanized: drive the real
/// app through TODAY's workout the way the athlete will — start,
/// confirm every station of every round, let rest auto-run, finish —
/// and fail on anything a hand walk would catch: a wedged round
/// boundary, a missing control, a crash at Finish.
///
/// The walk deliberately follows whatever day the program says today
/// is (strength, mobility, ride) rather than forcing a fixture: the
/// gate then always rehearses the exact day the owner faces next.
/// Strength-specific assertions engage only when strength chrome is
/// on screen.
final class AthleteWalkUITests: XCTestCase {

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    func testWalkTodaysWorkoutToFinish() throws {
        let app = XCUIApplication.onPracticeProgram()
        // Rest/timed countdowns clamp to seconds instead of minutes —
        // the walk exercises the auto-run transition itself, not the
        // athlete's actual recovery time.
        app.launchEnvironment["UITEST_FAST_TIMERS"] = "1"
        app.launch()

        // A workout left over from an earlier run greets the launch with a
        // question; the walk ends it, which keeps what was logged.
        let endWorkout = app.buttons["End workout"].firstMatch
        if endWorkout.waitForExistence(timeout: 5) { endWorkout.tap() }

        // Home: today's card must offer Start.
        let start = app.buttons["start-workout"].firstMatch
        XCTAssertTrue(start.waitForExistence(timeout: 10), "Home shows no Start for today")
        start.tap()

        // Session begins: the End control is the session screen's anchor.
        XCTAssertTrue(app.buttons["end-session"].waitForExistence(timeout: 10),
                      "Start did not land on a live session")

        // The first workout on a phone asks for Apple Health access, over
        // the session. The walk declines it: training works without.
        answerHealthRequest(in: app)

        // Walk: confirm whatever station the session offers, let rest
        // auto-run (clamped), repeat until the session completes
        // NATURALLY — confirming the last station of the last round must
        // land on the summary with no extra taps. The footer "Finish"
        // (visible throughout as the early-escape for a partial session)
        // is deliberately NOT tapped here; the cap is generous, so a
        // wedged round boundary exhausts it and fails.
        let summary = app.staticTexts["session-summary-title"]
        var steps = 0
        // Hard wall-clock budget: 16 straight sets need about four minutes;
        // anything longer IS the failure (wedged boundary, dead control),
        // reported fast instead of after minutes of polite polling.
        let deadline = Date().addingTimeInterval(300)
        while !summary.exists && steps < 100 && Date() < deadline {
            let keypadLog = app.buttons["keypad-log"].firstMatch
            let confirm = app.buttons["confirm-station"].firstMatch
            let advance = app.buttons["advance-activity"].firstMatch
            let skip = app.buttons["Skip"].firstMatch
            let alertOK = app.alerts.buttons["OK"].firstMatch
            if alertOK.exists && alertOK.isHittable {
                // Any stray alert gets the athlete's response: OK, move on.
                alertOK.tap()
            } else if keypadLog.exists && keypadLog.isHittable {
                // A station with no computed target opened the entry
                // sheet — key a plausible weight and log it, the same
                // two taps the athlete makes.
                let two = app.buttons["2"].firstMatch
                let zero = app.buttons["0"].firstMatch
                if two.exists && two.isHittable { two.tap() }
                if zero.exists && zero.isHittable { zero.tap() }
                // A first set of a rep range has no reps filled in either.
                if !keypadLog.isEnabled {
                    app.buttons["Next field"].firstMatch.tap()
                    app.buttons["8"].firstMatch.tap()
                }
                keypadLog.tap()
                // Asking a closing sheet where its key is fails the test.
                _ = keypadLog.waitForNonExistence(timeout: 3)
            } else if confirm.exists && confirm.isHittable {
                confirm.tap()
            } else if advance.exists && advance.isHittable {
                // The manual complete-and-advance ✓ — the walk's default
                // for tempo drills: it tests the TRANSITION (log, move
                // on) without sitting through even a clamped autopilot;
                // the autopilot's own sequencing is unit-tested where
                // time is cheap. The walk deliberately NEVER taps a
                // drill's ▶ — a started autopilot outlives the budget.
                advance.tap()
            } else if skip.exists && skip.isHittable {
                // A timed exercise: the product's own Skip is the walk's
                // move — the timed countdown itself is engine-tested.
                skip.tap()
            } else if confirm.exists || advance.exists || skip.exists {
                // A needed control exists but sits outside the visible
                // fold — jiggle the scroll alternately (current work can
                // be clipped above OR below) until it is hittable.
                if steps % 2 == 0 { app.swipeDown() } else { app.swipeUp() }
            } else {
                // Condition-wait (predicate-polled, never a sleep): the
                // clamped rest auto-runs and re-presents either a
                // confirmable station or the summary.
                _ = confirm.waitForExistence(timeout: 2)
            }
            steps += 1
        }

        if !summary.exists {
            // Failure artifacts, so a wedge diagnoses itself: the visible
            // element tree in the log and a screenshot on disk.
            try? XCUIScreen.main.screenshot().pngRepresentation
                .write(to: URL(fileURLWithPath: "/tmp/walk-wedge.png"))
            print("WALK WEDGED after \(steps) steps. Visible tree:\n\(app.debugDescription)")
        }

        XCTAssertTrue(summary.exists,
                      "Session never reached its summary after \(steps) interactions — wedged round boundary, missing control, or crash")
    }

    private func answerHealthRequest(in app: XCUIApplication) {
        guard app.navigationBars["Health Access"].waitForExistence(timeout: 5) else { return }
        // Below the fold, and not in the tree until it is scrolled to.
        let decline = app.buttons["UIA.Health.DoNotAllow.Button"].firstMatch
        for _ in 0..<4 where !(decline.exists && decline.isHittable) { app.swipeUp() }
        decline.tap()
        let ok = app.alerts.buttons["OK"].firstMatch
        if ok.waitForExistence(timeout: 3) { ok.tap() }
    }
}
