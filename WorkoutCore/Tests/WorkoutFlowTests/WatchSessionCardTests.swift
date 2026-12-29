import XCTest
import WorkoutCore
@testable import WorkoutFlow

/// The Watch card is derived from the phone's own rows: these tests walk the
/// v3 Monday Priority plan and compare the card with what the rail shows.
@MainActor
final class WatchSessionCardTests: XCTestCase {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/Los_Angeles")!
        calendar.firstWeekday = 2
        return calendar
    }

    private func mondayDriver() throws -> ScenarioDriver {
        let anchor = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 11, day: 9)))
        let driver = ScenarioDriver(anchorDate: anchor, today: anchor, calendar: calendar, programID: "practice-visits")
        let plan = try XCTUnwrap(ProgramLibrary.plan(
            dayID: "monday", on: driver.clock.now(), calendar: calendar,
            store: driver.programStore, overrides: driver.dayOverrides
        ))
        XCTAssertTrue(driver.engine.start(plan: plan))
        return driver
    }

    private func currentStationRows(_ engine: SessionEngine) -> [ExerciseRowModel] {
        engine.rows.compactMap { row in
            if case .exercise(let model) = row, model.placement == .current, model.usesStationControls { return model }
            return nil
        }
    }

    func testNoCardBeforeStartAndAfterCompletion() throws {
        let driver = try mondayDriver()
        let fresh = ScenarioDriver(anchorDate: driver.clock.now(), today: driver.clock.now(), calendar: calendar, programID: "practice-visits")
        XCTAssertNil(fresh.engine.watchSessionCard)
        driveCurrentWorkoutToCompletion(driver)
        XCTAssertEqual(driver.currentSession().phase, .complete)
        XCTAssertNil(driver.engine.watchSessionCard)
    }

    func testFirstRoundLinesAreThatRoundsStationsInOrder() throws {
        let driver = try mondayDriver()
        XCTAssertEqual(driver.currentSession().phase, .superset)
        let card = try XCTUnwrap(driver.engine.watchSessionCard)
        let rows = currentStationRows(driver.engine)
        XCTAssertFalse(rows.isEmpty)
        XCTAssertEqual(card.lines.map(\.id), rows.map(\.itemID))
        XCTAssertEqual(card.lines.map(\.name), rows.map(\.title))
        XCTAssertTrue(card.lines.allSatisfy { $0.scheme != nil })
        XCTAssertTrue(card.heading.hasPrefix("Round 1"), card.heading)
        XCTAssertNil(card.countdownEndsAt)
        XCTAssertEqual(card.sessionID, driver.engine.state?.sessionRowID)
    }

    func testConfirmingOneStationMarksOnlyThatLineDone() throws {
        let driver = try mondayDriver()
        let before = try XCTUnwrap(driver.engine.watchSessionCard)
        XCTAssertTrue(driver.logSet(slot: 0, load: 100, reps: 8))
        let after = try XCTUnwrap(driver.engine.watchSessionCard)
        XCTAssertEqual(after.lines.map(\.isDone), [true] + Array(repeating: false, count: before.lines.count - 1))
        XCTAssertEqual(after.heading, before.heading)
        for (b, a) in zip(before.lines, after.lines) {
            var expected = b
            expected.isDone = a.isDone
            // The plate guide and last-result text may legitimately follow the
            // confirmed load; the identity, scheme, and name never change.
            XCTAssertEqual(a.id, expected.id)
            XCTAssertEqual(a.name, expected.name)
            XCTAssertEqual(a.scheme, expected.scheme)
        }
        XCTAssertEqual(Array(after.lines.dropFirst()), Array(before.lines.dropFirst()))
        XCTAssertEqual(after.lines.first?.target, "100 lbs × 8")
    }

    func testTypedLoadAndRepsShowInTarget() throws {
        let driver = try mondayDriver()
        let item = try XCTUnwrap(driver.stationItems().first)
        let field = try XCTUnwrap(driver.engine.targets.primaryLoadField(for: item, exercise: driver.engine.exercise(for: item)))
        driver.engine.setLoad(137.5, field: field.id, for: item.id)
        driver.engine.setEffort(7, for: item.id)
        let target = try XCTUnwrap(driver.engine.watchSessionCard?.lines.first?.target)
        XCTAssertTrue(target.contains("137.5"), target)
        XCTAssertTrue(target.hasSuffix("× 7"), target)
    }

    func testBarbellLineCarriesPlatesAndDumbbellLineDoesNot() throws {
        let driver = try mondayDriver()
        let card = try XCTUnwrap(driver.engine.watchSessionCard)
        let rows = currentStationRows(driver.engine)
        var sawBarbell = false
        var sawOther = false
        for (line, row) in zip(card.lines, rows) {
            if row.barbellPlateLayout != nil {
                sawBarbell = true
                let plates = try XCTUnwrap(line.plates)
                XCTAssertTrue(plates.hasSuffix("per side") || plates == "bar only", plates)
            } else {
                sawOther = true
                XCTAssertNil(line.plates, line.name)
            }
        }
        XCTAssertTrue(sawBarbell || sawOther)
        // Dumbbell exercises never get a plate layout.
        for row in rows where row.title.lowercased().contains("dumbbell") {
            XCTAssertNil(card.lines.first { $0.id == row.itemID }?.plates)
        }
    }

    func testRestBetweenBlocksShowsRestHeadingCountdownAndNextRound() throws {
        let driver = try mondayDriver()
        var guardSteps = 0
        while driver.currentSession().phase != .rest, guardSteps < 100 {
            switch driver.currentSession().phase {
            case .superset:
                for slot in driver.stationItems().indices { driver.logSet(slot: slot, load: 50, reps: 8) }
                driver.completeRound()
            case .exercise: driver.advanceExercise()
            case .timed, .notStarted, .complete, .rest: guardSteps = 100
            }
            guardSteps += 1
        }
        guard driver.currentSession().phase == .rest else {
            return XCTFail("Monday Priority never reached a rest step")
        }
        let card = try XCTUnwrap(driver.engine.watchSessionCard)
        XCTAssertEqual(card.heading, "Rest")
        XCTAssertEqual(card.countdownEndsAt, driver.engine.liveActivitySnapshot?.countdownEndsAt)
        XCTAssertNotNil(card.countdownEndsAt)
        XCTAssertFalse(card.lines.isEmpty)
        XCTAssertTrue(card.lines.allSatisfy { !$0.isDone })
    }

    func testTwoReadsOneTickApartAreEqual() throws {
        let driver = try mondayDriver()
        let first = driver.engine.watchSessionCard
        driver.clock.advance(by: 1)
        driver.engine.tick()
        XCTAssertEqual(driver.engine.watchSessionCard, first)
    }

    func testTimedCardioStepHasNoCard() throws {
        let anchor = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 11, day: 9)))
        let driver = ScenarioDriver(anchorDate: anchor, today: anchor, calendar: calendar, programID: "practice-visits")
        var started = false
        for day in ["tuesday", "thursday", "saturday", "sunday"] {
            guard let plan = ProgramLibrary.plan(
                dayID: day, on: anchor, calendar: calendar,
                store: driver.programStore, overrides: driver.dayOverrides
            ), plan.items.contains(where: { $0.prescription == .timed }) else { continue }
            XCTAssertTrue(driver.engine.start(plan: plan))
            started = true
            break
        }
        try XCTSkipUnless(started, "no timed-cardio day in the v3 program")
        var guardSteps = 0
        while driver.currentSession().phase != .timed, guardSteps < 100 {
            driver.advanceExercise()
            guardSteps += 1
        }
        try XCTSkipUnless(driver.currentSession().phase == .timed)
        XCTAssertNil(driver.engine.watchSessionCard)
    }

    func testCodecRoundTripAndNoCrossDecoding() throws {
        let card = WatchSessionCard(
            sessionID: "s1", heading: "Round 2 of 3",
            countdownEndsAt: Date(timeIntervalSinceReferenceDate: 1_000),
            lines: [.init(id: "a", name: "Bench", variation: "Neutral", target: "125 lbs × 8",
                          scheme: "3 × 8–10 reps", plates: "35 + 5 per side", last: "Last: 125 lbs × 8", isDone: true)]
        )
        let cardData = try XCTUnwrap(WatchSessionCardCodec.encode(card))
        XCTAssertEqual(WatchSessionCardCodec.decode(cardData), card)
        XCTAssertEqual(WatchSessionCardCodec.decode(try XCTUnwrap(WatchSessionCardCodec.encode(.empty()))), .empty())

        let message = WatchCompanionMessage(kind: .heartbeat, status: .connected, sessionID: "s1")
        let messageData = try XCTUnwrap(WatchCompanionMessageCodec.encode(message))
        let schedule = WatchHapticSchedule(sessionID: "s1", generation: "g", events: [.init(date: .now, cue: .completion)])
        let scheduleData = try XCTUnwrap(WatchHapticScheduleCodec.encode(schedule))

        XCTAssertNil(WatchCompanionMessageCodec.decode(cardData))
        XCTAssertNil(WatchHapticScheduleCodec.decode(cardData))
        XCTAssertNil(WatchSessionCardCodec.decode(messageData))
        XCTAssertNil(WatchHapticScheduleCodec.decode(messageData))
        XCTAssertNil(WatchSessionCardCodec.decode(scheduleData))
        XCTAssertNil(WatchCompanionMessageCodec.decode(scheduleData))
    }
}
