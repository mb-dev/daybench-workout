import Foundation
@testable import WorkoutFlow
@testable import WorkoutCore

/// Plans and helpers shared by the held-time / ended-early / timed-routing
/// tests. All exercises are real catalog entries:
/// - `practice-butterfly-rest`: bilateral, an entry then a fixed hold, adductors.
/// - `practice-rest-side-reach`: alternating, one fixed hold per side,
///   lats-shoulders.
/// - `base-ride-easy-start` / `base-ride-cooldown`: 300 s / 180 s timed.
enum HeldTimeFixtures {
    static let bilateralDrill = "practice-butterfly-rest"
    static let perSideDrill = "practice-rest-side-reach"

    static var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        calendar.firstWeekday = 2
        return calendar
    }

    static var start: Date {
        calendar.date(from: DateComponents(year: 2026, month: 1, day: 6, hour: 12))!
    }

    static func item(
        _ id: String,
        exerciseID: String,
        role: PlanRole = .work,
        prescription: Prescription,
        round: Int = 1,
        optional: Bool = false
    ) -> PlannedItem {
        PlannedItem(
            id: id, round: round, role: role, exerciseID: exerciseID,
            exerciseName: exerciseID, prescription: prescription, optional: optional
        )
    }

    static func plan(
        category: WorkoutCategory = .mobility,
        roundStyle: RoundStyle = .circuit,
        items: [PlannedItem]
    ) -> SessionPlan {
        SessionPlan(
            dayID: "test-\(category.rawValue)", dayName: "Test", category: category,
            wave: 1, isTestWeek: false, roundStyle: roundStyle, items: items
        )
    }

    /// Runs the current tempo item's countdown for `seconds` of wall time.
    @MainActor
    static func run(_ driver: ScenarioDriver, seconds: Int) {
        driver.clock.advance(by: TimeInterval(seconds))
        driver.engine.tick()
    }

    @MainActor
    static func sets(_ driver: ScenarioDriver, itemID: String) -> [LoggedSet] {
        driver.fetchLoggedSets()
            .filter { $0.plannedItemID == itemID }
            .sorted { ($0.side == .right ? 1 : 0) < ($1.side == .right ? 1 : 0) }
    }
}
