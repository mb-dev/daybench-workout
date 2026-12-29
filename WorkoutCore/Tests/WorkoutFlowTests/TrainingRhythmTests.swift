import XCTest
@testable import WorkoutFlow
@testable import WorkoutCore

final class TrainingRhythmTests: XCTestCase {
    private let monday = Date(timeIntervalSince1970: 1_767_571_200)

    func testCurrentWeekCompletesAndExtendsRhythm() {
        let weeks = [
            TrainingRhythmWeek(weekStart: monday, completed: 3, planned: 3, isCurrentWeek: true),
            TrainingRhythmWeek(weekStart: monday.addingTimeInterval(-7 * 86_400), completed: 3, planned: 3, isCurrentWeek: false),
            TrainingRhythmWeek(weekStart: monday.addingTimeInterval(-14 * 86_400), completed: 3, planned: 3, isCurrentWeek: false),
        ]
        let result = TrainingRhythmEngine.summarize(category: .strength, weeks: weeks)
        XCTAssertEqual(result.successfulWeekStreak, 3)
        XCTAssertTrue(result.completedPlannedWeek)
        XCTAssertEqual(result.rollingFourWeekCompletionRate, 1)
    }

    func testUnfinishedCurrentWeekDoesNotBreakPriorRhythm() {
        let weeks = [
            TrainingRhythmWeek(weekStart: monday, completed: 1, planned: 3, isCurrentWeek: true),
            TrainingRhythmWeek(weekStart: monday.addingTimeInterval(-7 * 86_400), completed: 3, planned: 3, isCurrentWeek: false),
            TrainingRhythmWeek(weekStart: monday.addingTimeInterval(-14 * 86_400), completed: 3, planned: 3, isCurrentWeek: false),
        ]
        let result = TrainingRhythmEngine.summarize(category: .strength, weeks: weeks)
        XCTAssertEqual(result.successfulWeekStreak, 2)
        XCTAssertFalse(result.completedPlannedWeek)
    }

    func testRecoveryWeekWithNoPlannedSessionsNeverCountsAsFailureOrStreakWeek() {
        let weeks = [
            TrainingRhythmWeek(weekStart: monday, completed: 0, planned: 0, isCurrentWeek: true),
            TrainingRhythmWeek(weekStart: monday.addingTimeInterval(-7 * 86_400), completed: 3, planned: 3, isCurrentWeek: false),
        ]
        let result = TrainingRhythmEngine.summarize(category: .strength, weeks: weeks)
        XCTAssertEqual(result.successfulWeekStreak, 1)
        XCTAssertFalse(result.completedPlannedWeek)
    }
}
