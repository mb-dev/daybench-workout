import XCTest
@testable import WorkoutCore

/// PERMANENT pins: the checked-in fixtures are `plan(at:)`'s output for
/// every day across the position matrix. They freeze the owner's
/// resolved plans through the loader flip, the statics deletion, and
/// every future refactor — a change here means athlete-visible plan
/// content changed and must be deliberate. Comparison is VALUE equality
/// on decoded `SessionPlan`s, never raw bytes.
final class SessionPlanGoldenTests: XCTestCase {
    static let fixturesDirectory = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()
        .appendingPathComponent("Fixtures/plans")

    private struct GoldenCase {
        var name: String
        var position: ProgramClock.Position
        var rotationOffsets: [String: Int] = [:]
    }

    private static func position(
        absoluteWave: Int,
        weekInWave: Int = 1,
        isTestWeek: Bool = false,
        isDeload: Bool = false
    ) -> ProgramClock.Position {
        ProgramClock.Position(
            macrocycle: absoluteWave / 4 + 1,
            wave: absoluteWave % 4 + 1,
            weekInWave: weekInWave,
            weekInCycle: (absoluteWave % 4) * 3 + weekInWave,
            absoluteWave: absoluteWave,
            isTestWeek: isTestWeek,
            isMobilityDeloadWeek: isDeload
        )
    }

    /// Must mirror the generator's matrix exactly.
    private static let goldenCases: [GoldenCase] =
        (0..<8).map { GoldenCase(name: "wave\($0)", position: position(absoluteWave: $0)) } + [
            GoldenCase(name: "deload-week6", position: position(absoluteWave: 1, weekInWave: 3, isDeload: true)),
            GoldenCase(name: "test-week12", position: position(absoluteWave: 3, weekInWave: 3, isTestWeek: true, isDeload: true)),
            GoldenCase(
                name: "wave2-offsets",
                position: position(absoluteWave: 2),
                rotationOffsets: ["mon-a1": 1, "wed-a4": 2, "tue-m4": 1]
            ),
        ]

    func testEveryDayMatchesItsGoldenFixtures() throws {
        let days: [DayPlan] = [
            ProgramBlueprints.monday, ProgramBlueprints.tuesday, ProgramBlueprints.wednesday,
            ProgramBlueprints.thursday, ProgramBlueprints.friday, ProgramBlueprints.saturday,
            ProgramBlueprints.sunday,
        ]
        let decoder = JSONDecoder()
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let shouldUpdateFixtures = ProcessInfo.processInfo.environment["UPDATE_PLAN_GOLDENS"] == "1"
        var checked = 0

        for day in days {
            for goldenCase in Self.goldenCases {
                let url = Self.fixturesDirectory.appendingPathComponent("\(day.id)-\(goldenCase.name).json")
                let computed = day.plan(at: goldenCase.position, rotationOffsets: goldenCase.rotationOffsets)
                if shouldUpdateFixtures {
                    try encoder.encode(computed).write(to: url, options: .atomic)
                    checked += 1
                    continue
                }
                let golden = try decoder.decode(SessionPlan.self, from: try Data(contentsOf: url))
                XCTAssertEqual(
                    computed, golden,
                    "\(day.id) @ \(goldenCase.name): plan(at:) diverged from the checked-in fixture"
                )
                checked += 1
            }
        }
        XCTAssertEqual(checked, 77, "fixture matrix must stay complete")
    }

    /// A fixture written before a field existed must still decode — the
    /// tolerance old session snapshots rely on is the same tolerance the
    /// fixtures rely on.
    func testFixtureWithoutOrderingDecodesAsRoundMajor() throws {
        let url = Self.fixturesDirectory.appendingPathComponent("monday-wave0.json")
        let plan = try JSONDecoder().decode(SessionPlan.self, from: try Data(contentsOf: url))
        XCTAssertEqual(plan.ordering, .roundMajor)
    }
}
