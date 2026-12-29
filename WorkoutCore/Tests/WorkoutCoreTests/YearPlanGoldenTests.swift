import XCTest
@testable import WorkoutCore

/// Pins a year of plans by date, from the made-up program. The Android tests
/// read the same file, so it is what both platforms must agree on. Rewrite it
/// with `UPDATE_PLAN_GOLDENS=1`.
final class YearPlanGoldenTests: XCTestCase {
    private struct Walk: Codable, Equatable {
        var name: String
        var calendar: String
        var anchorDate: String
        var totalDays: Int
        var records: [Record]
    }

    private struct Record: Codable, Equatable {
        struct Position: Codable, Equatable {
            var absoluteWave: Int
            var isMobilityDeloadWeek: Bool
            var isTestWeek: Bool
            var macrocycle: Int
            var wave: Int
            var weekInCycle: Int
            var weekInWave: Int
        }

        var offset: Int
        var date: String
        var weekdayID: String
        var dayID: String
        var category: String
        var position: Position
        var wave: Int
        var isTestWeek: Bool
        var roundStyle: String
        var ordering: String
        var itemCount: Int
        var totalRounds: Int
        var workRoundCount: Int
        var stationCount: Int
        var circuitDrillCount: Int
        var timedExerciseCount: Int
        var lineupNames: [String]
        var firstStationExerciseID: String?
    }

    private static let fixture = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()
        .appendingPathComponent("Fixtures/year/full-year-plan-walk.json")

    private func walk() throws -> Walk {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "UTC"))
        calendar.firstWeekday = 2
        let anchor = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 1, day: 5)))
        let store = ProgramProgressStore(backing: InMemoryProgramProgressBacking())
        store.setStartDate(anchor, for: ProgramLibrary.activePlanID(store: store))

        let day = DateFormatter()
        day.calendar = calendar
        day.timeZone = calendar.timeZone
        day.locale = Locale(identifier: "en_US_POSIX")
        day.dateFormat = "yyyy-MM-dd"
        let weekdays = ["sunday", "monday", "tuesday", "wednesday", "thursday", "friday", "saturday"]

        let records = try (0..<(7 * 53)).map { offset in
            let date = try XCTUnwrap(calendar.date(byAdding: .day, value: offset, to: anchor))
            let plan = ProgramLibrary.plan(
                on: date, calendar: calendar, store: store,
                weekPlans: nil, overrides: nil, moves: nil, coach: nil
            )
            let position = ProgramLibrary.clock(store: store).position(on: date, calendar: calendar)
            let stations = plan.roundStyle == .stations ? plan.stationLineup : []
            return Record(
                offset: offset,
                date: day.string(from: date),
                weekdayID: weekdays[calendar.component(.weekday, from: date) - 1],
                dayID: plan.dayID,
                category: plan.category.rawValue,
                position: .init(
                    absoluteWave: position.absoluteWave,
                    isMobilityDeloadWeek: position.isMobilityDeloadWeek,
                    isTestWeek: position.isTestWeek,
                    macrocycle: position.macrocycle,
                    wave: position.wave,
                    weekInCycle: position.weekInCycle,
                    weekInWave: position.weekInWave
                ),
                wave: plan.wave,
                isTestWeek: plan.isTestWeek,
                roundStyle: plan.roundStyle.rawValue,
                ordering: plan.ordering.rawValue,
                itemCount: plan.items.count,
                totalRounds: plan.totalRounds,
                workRoundCount: plan.workRounds.count,
                stationCount: stations.count,
                circuitDrillCount: plan.circuitDrillIDs.count,
                timedExerciseCount: plan.timedExerciseIDs.count,
                lineupNames: plan.lineupNames,
                firstStationExerciseID: stations.first?.exerciseID
            )
        }
        return Walk(
            name: "full-year-plan-walk", calendar: "gregorian-utc-monday-first",
            anchorDate: day.string(from: anchor), totalDays: records.count, records: records
        )
    }

    func testEveryDateOfAYearMatchesTheGoldenWalk() throws {
        let computed = try walk()
        if ProcessInfo.processInfo.environment["UPDATE_PLAN_GOLDENS"] == "1" {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            try encoder.encode(computed).write(to: Self.fixture, options: .atomic)
        }
        let golden = try JSONDecoder().decode(Walk.self, from: try Data(contentsOf: Self.fixture))
        XCTAssertEqual(computed.records.count, golden.records.count)
        XCTAssertEqual(computed.anchorDate, golden.anchorDate)
        for (now, pinned) in zip(computed.records, golden.records) where now != pinned {
            return XCTFail("\(now.date) diverged from the golden walk: \(now) vs \(pinned)")
        }
    }
}
