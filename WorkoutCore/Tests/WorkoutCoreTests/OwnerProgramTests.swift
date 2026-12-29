import XCTest
@testable import WorkoutCore

/// Checks of the owner's own programs, which are not in this repository.
/// They run only when `WORKOUT_CONTENT_DIR` names the folder that holds
/// them, and are skipped otherwise:
///
///     WORKOUT_CONTENT_DIR=<data folder> \
///     WORKOUT_DEFAULT_PROGRAM=strength-conditioning \
///     swift test --filter 'OwnerProgramTests|PlanBaselineTests'
///
/// Both variables are needed: with another default program the checks of
/// what a day holds fail falsely.
final class OwnerProgramTests: XCTestCase {
    private static let ids = ["strength-conditioning", "strength-conditioning-v2", "strength-conditioning-v3"]

    private func ownerPrograms() throws -> [ProgramDefinition] {
        let snapshot = BundledContent.snapshot()
        let programs = Self.ids.compactMap { snapshot.program(id: $0) }
        try XCTSkipIf(programs.isEmpty, "the owner's programs are not here")
        XCTAssertEqual(programs.map(\.id), Self.ids)
        return programs
    }

    func testTheDefaultProgramIsTheOwners() throws {
        _ = try ownerPrograms()
        XCTAssertEqual(ProgramLibrary.planID, "strength-conditioning", "set WORKOUT_DEFAULT_PROGRAM")
    }

    func testEveryExerciseExistsAndTimedDrillsSayHow() throws {
        let exercises = BundledContent.snapshot().exercisesByID
        for program in try ownerPrograms() {
            for id in program.referencedExerciseIDs {
                let exercise = try XCTUnwrap(exercises[id], "\(program.id): \(id)")
                if exercise.category == .mobility, exercise.tempo != nil {
                    XCTAssertFalse(exercise.howTo?.isEmpty ?? true, id)
                }
            }
        }
    }

    func testTheirDrillsCueWhatTheTimerDoesNot() throws {
        let exercises = BundledContent.snapshot().exercisesByID
        for id in Set(try ownerPrograms().flatMap(\.referencedExerciseIDs)) {
            guard let exercise = exercises[id], let tempo = exercise.tempo else { continue }
            if exercise.sides.isPerSide {
                XCTAssertTrue(exercise.cue?.lowercased().contains("per side") == true, id)
            }
            if tempo.steps.contains(where: { $0.label.caseInsensitiveCompare("Contract") == .orderedSame }) {
                XCTAssertTrue(exercise.cue?.hasPrefix("Contract: ") == true, id)
            }
        }
    }

    func testEveryScheduledDayOfAYearHasWork() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        calendar.firstWeekday = 2
        let monday = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 1, day: 5)))
        for program in try ownerPrograms() {
            let store = ProgramProgressStore(backing: InMemoryProgramProgressBacking())
            store.activePlanID = program.id
            store.setStartDate(monday, for: program.id)
            for offset in 0..<364 {
                let date = try XCTUnwrap(calendar.date(byAdding: .day, value: offset, to: monday))
                let plan = ProgramLibrary.plan(on: date, calendar: calendar, store: store)
                XCTAssertFalse(plan.items.isEmpty, "\(program.id) \(plan.dayID) day \(offset)")
            }
        }
    }
}
