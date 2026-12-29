import XCTest
@testable import WorkoutCore

final class ExerciseGoalTests: XCTestCase {
    private let day = Date(timeIntervalSince1970: 1_000_000)
    private func attempt(_ load: Double, _ effort: Int, dayOffset: Int = 0) -> GoalAttempt {
        GoalAttempt(load: load, effort: effort, date: day.addingTimeInterval(Double(dayOffset) * 86_400))
    }

    func testLoadGoalReportsTheBestSetAtTheGoalRepsAndWhatIsLeft() {
        let goal = ExerciseGoal(exerciseID: "barbell-back-squat", kind: .load, load: 225, unit: .lbs, effort: 5)
        XCTAssertEqual(goal.targetText(effortLabel: "reps"), "225 lbs × 5 reps")

        let status = goal.status(attempts: [attempt(135, 8), attempt(185, 5), attempt(205, 3)], effortLabel: "reps")
        XCTAssertFalse(status.isReached)
        XCTAssertEqual(status.detail, "Best for 5+ reps: 185 lbs · 40 lbs to go")
        XCTAssertEqual(status.fraction ?? 0, 185.0 / 225.0, accuracy: 0.001)
    }

    func testAHeavySetBelowTheGoalRepsDoesNotReachIt() {
        let goal = ExerciseGoal(exerciseID: "barbell-back-squat", kind: .load, load: 225, unit: .lbs, effort: 5)
        let status = goal.status(attempts: [attempt(225, 3)], effortLabel: "reps")
        XCTAssertFalse(status.isReached)
        XCTAssertEqual(status.detail, "No set of 5+ reps yet · best 225 lbs × 3")
    }

    func testGoalIsReachedOnTheFirstDayItWasMet() {
        let goal = ExerciseGoal(exerciseID: "barbell-back-squat", kind: .load, load: 225, unit: .lbs, effort: 5)
        let status = goal.status(
            attempts: [attempt(230, 6, dayOffset: 9), attempt(225, 5, dayOffset: 2), attempt(185, 5)],
            effortLabel: "reps"
        )
        XCTAssertEqual(status.reachedOn, day.addingTimeInterval(2 * 86_400))
        XCTAssertEqual(status.fraction, 1)
    }

    func testBodyweightGoalCountsAssistanceAsNegativeLoad() {
        let goal = ExerciseGoal(exerciseID: "pull-up", kind: .bodyweight, load: 0, unit: .lbs, effort: 5)
        XCTAssertEqual(goal.targetText(effortLabel: "reps"), "bodyweight × 5 reps")
        let assisted = goal.status(attempts: [attempt(-70, 6), attempt(-50, 5)], effortLabel: "reps")
        XCTAssertFalse(assisted.isReached)
        XCTAssertEqual(assisted.detail, "Best for 5+ reps: assist 50 lbs · 50 lbs to go")
        XCTAssertNil(assisted.fraction, "a ratio across zero would mislead")
        XCTAssertTrue(goal.status(attempts: [attempt(0, 5)], effortLabel: "reps").isReached)

        let weighted = ExerciseGoal(exerciseID: "dip", kind: .bodyweight, load: 25, unit: .lbs, effort: 5)
        XCTAssertEqual(weighted.targetText(effortLabel: "reps"), "+25 lbs × 5 reps")
        let easier = ExerciseGoal(exerciseID: "dip", kind: .bodyweight, load: -30, unit: .lbs, effort: 6)
        XCTAssertEqual(easier.targetText(effortLabel: "reps"), "assist 30 lbs × 6 reps")
    }

    func testEffortGoalForATimedHold() {
        let goal = ExerciseGoal(exerciseID: "dead-hang", kind: .effort, load: 99, effort: 60)
        XCTAssertEqual(goal.load, 0, "an effort goal carries no load")
        XCTAssertEqual(goal.targetText(effortLabel: "sec"), "60 sec")
        let status = goal.status(attempts: [attempt(0, 31), attempt(0, 45)], effortLabel: "sec")
        XCTAssertEqual(status.detail, "Best so far 45 sec · 15 sec to go")
        XCTAssertEqual(status.fraction ?? 0, 0.75, accuracy: 0.001)
        XCTAssertEqual(goal.status(attempts: [], effortLabel: "sec").detail, "Nothing logged yet")
    }

    func testKindFollowsTheExercisesLoadFields() throws {
        XCTAssertEqual(ExerciseGoal.Kind(exercise: try XCTUnwrap(Catalog.exercise(id: "barbell-back-squat"))), .load)
        XCTAssertEqual(ExerciseGoal.Kind(exercise: try XCTUnwrap(Catalog.exercise(id: "pull-up"))), .bodyweight)
        XCTAssertEqual(ExerciseGoal.Kind(exercise: try XCTUnwrap(Catalog.exercise(id: "dip"))), .bodyweight)
        XCTAssertEqual(ExerciseGoal.Kind(exercise: try XCTUnwrap(Catalog.exercise(id: "suitcase-hold-carry"))), .load)
    }

    func testStoreKeepsOneGoalPerExerciseAndSurvivesAReload() {
        let backing = InMemoryExerciseGoalBacking()
        let store = ExerciseGoalStore(backing: backing)
        XCTAssertNil(store.goal(for: "barbell-back-squat"))
        store.save(ExerciseGoal(exerciseID: "barbell-back-squat", kind: .load, load: 185, unit: .lbs, effort: 5, setAt: day))
        store.save(ExerciseGoal(exerciseID: "barbell-back-squat", kind: .load, load: 225, unit: .lbs, effort: 5, level: "Intermediate", setAt: day))
        store.save(ExerciseGoal(exerciseID: "dip", kind: .bodyweight, load: 0, unit: .lbs, effort: 8, setAt: day))

        let reloaded = ExerciseGoalStore(backing: backing)
        XCTAssertEqual(reloaded.goal(for: "barbell-back-squat")?.load, 225)
        XCTAssertEqual(reloaded.goal(for: "barbell-back-squat")?.level, "Intermediate")
        reloaded.remove(exerciseID: "barbell-back-squat")
        XCTAssertNil(store.goal(for: "barbell-back-squat"))
        XCTAssertNotNil(store.goal(for: "dip"))
    }

    func testUserDefaultsBackingRoundTrips() throws {
        let suite = "ExerciseGoalTests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let goal = ExerciseGoal(exerciseID: "dip", kind: .bodyweight, load: -30, unit: .lbs, effort: 6, level: "Novice", setAt: day)
        UserDefaultsExerciseGoalBacking(defaults: defaults).save(["dip": goal])
        XCTAssertEqual(UserDefaultsExerciseGoalBacking(defaults: defaults).load(), ["dip": goal])
    }

    func testLinksPointAtAnExercisePageOrTheIndex() {
        XCTAssertEqual(
            StrengthStandardsLink.url(exerciseID: "dumbbell-bench-press", unit: .lbs).absoluteString,
            "https://strengthlevel.com/strength-standards/dumbbell-bench-press/lb"
        )
        XCTAssertEqual(
            StrengthStandardsLink.url(exerciseID: "barbell-deadlift", unit: .kg).absoluteString,
            "https://strengthlevel.com/strength-standards/deadlift/kg"
        )
        XCTAssertFalse(StrengthStandardsLink.hasExercisePage("some-unlisted-exercise"))
        XCTAssertEqual(
            StrengthStandardsLink.url(exerciseID: "some-unlisted-exercise").absoluteString,
            "https://strengthlevel.com/strength-standards"
        )
    }

    func testEveryLinkedExerciseExistsInTheCatalog() {
        let known = Set(Catalog.exercises.map(\.id))
        XCTAssertFalse(StrengthStandardsLink.pages.isEmpty)
        for (exerciseID, page) in StrengthStandardsLink.pages {
            XCTAssertTrue(known.contains(exerciseID), "\(exerciseID) is not an exercise in the packs")
            XCTAssertNotNil(page.range(of: "^[a-z0-9-]+$", options: .regularExpression), page)
        }
    }
}
