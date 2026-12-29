import XCTest
@testable import WorkoutCore

final class WatchTodayTests: XCTestCase {
    private let calendar = Calendar(identifier: .gregorian)
    private let monday = Date(timeIntervalSince1970: 1_800_000_000)

    private func plan() -> SessionPlan {
        func item(_ id: String, _ exercise: String, _ round: Int) -> PlannedItem {
            PlannedItem(
                id: id, round: round, role: .work, exerciseID: exercise, exerciseName: exercise.capitalized,
                prescription: .effort(reps: 8...10, note: nil)
            )
        }
        return SessionPlan(
            dayID: "pull", dayName: "Pull", category: .strength, wave: 1, isTestWeek: false, roundStyle: .stations,
            items: [
                item("a1", "row", 1), item("b1", "curl", 1),
                PlannedItem(id: "r1", round: 1, role: .rest, prescription: .rest(seconds: 60)),
                item("a2", "row", 2), item("b2", "curl", 2),
            ]
        )
    }

    func testAWorkoutIsNamedWithItsSizeAndCanBeStarted() {
        let day = WatchToday.day(on: monday, start: plan(), isOpen: true, done: [], next: "Next: Legs, Friday")
        XCTAssertEqual(day.detail, "2 exercises, 4 sets")
        XCTAssertEqual(day.exercises, ["Row", "Curl"])
        XCTAssertTrue(day.canStart)
    }

    func testARestDayAndADoneDayCannotBeStarted() {
        let rest = WatchToday.day(on: monday, start: plan(), isOpen: false, done: [], next: "Next: Legs, Friday")
        XCTAssertEqual(rest, .init(date: monday, title: "Rest day", detail: "Next: Legs, Friday"))
        let done = WatchToday.day(on: monday, start: plan(), isOpen: false, done: ["Pull, 16 sets"], next: nil)
        XCTAssertEqual(done.title, "Done today: Pull, 16 sets")
        XCTAssertFalse(done.canStart)
    }

    func testAnotherDayIsNeverShownAsToday() {
        let today = WatchToday(days: [.init(date: monday, title: "Pull")])
        XCTAssertEqual(today.day(on: monday.addingTimeInterval(60), calendar: calendar)?.title, "Pull")
        XCTAssertNil(today.day(on: monday.addingTimeInterval(86_400), calendar: calendar))
        XCTAssertNil(today.day(on: monday.addingTimeInterval(-86_400), calendar: calendar))
    }

    func testWhatIsSentArrivesTheSame() {
        let today = WatchToday(days: [.init(date: monday, title: "Pull", detail: "2 exercises", exercises: ["Row"], canStart: true)])
        XCTAssertEqual(WatchTodayCodec.decode(WatchToday.self, from: WatchTodayCodec.encode(today)), today)
        XCTAssertNil(WatchTodayCodec.decode(WatchToday.self, from: nil))
    }
}
