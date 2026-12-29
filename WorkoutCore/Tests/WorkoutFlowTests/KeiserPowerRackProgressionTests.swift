import XCTest
@testable import WorkoutCore
@testable import WorkoutFlow

final class KeiserPowerRackProgressionTests: XCTestCase {
    private var utcCalendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        calendar.firstWeekday = 2
        return calendar
    }

    @MainActor
    func testTopSetProgressesTheDisplayedPneumaticResistanceByOnePound() throws {
        let start = try XCTUnwrap(
            utcCalendar.date(from: DateComponents(year: 2026, month: 1, day: 7))
        ) // Wednesday
        let driver = ScenarioDriver(anchorDate: start, calendar: utcCalendar)
        XCTAssertTrue(driver.startTodaysWorkout())

        for (round, resistance) in [20.0, 25.0, 30.0, 35.0].enumerated() {
            let items = driver.currentSession().stationItems
            let pressIndex = try XCTUnwrap(items.firstIndex {
                $0.exerciseID == "keiser-single-arm-shoulder-press"
            })
            let press = items[pressIndex]
            driver.engine.setLoad(
                resistance,
                field: LoggedSetField.airLoadID,
                for: press.id
            )
            for index in items.indices {
                driver.logSet(slot: index, load: index == pressIndex ? nil : 50, reps: 10)
            }
            driver.completeRound()
            if round < 3 {
                driver.advanceExercise() // between-round mobility drill
            }
        }
        XCTAssertTrue(driver.endSession())

        driver.advance(days: 7)
        XCTAssertTrue(driver.startTodaysWorkout())
        let presses = try XCTUnwrap(driver.engine.state?.plan.items.filter {
            $0.role == .work && $0.exerciseID == "keiser-single-arm-shoulder-press"
        })
        XCTAssertEqual(presses.count, 4)

        let targets = presses.map { driver.engine.target(for: $0).loadValue }
        XCTAssertEqual(targets, [31, 33, 36, 32])
        XCTAssertEqual(
            driver.engine.targets.progressionInput(
                for: presses[2],
                exercise: driver.engine.exercise(for: presses[2])
            ).loadStep,
            1
        )
    }
}
