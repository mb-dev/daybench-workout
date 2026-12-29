import XCTest
@testable import WorkoutCore

/// Everything a phone would be offered from one data folder, checked together.
final class TrainingFolderCheckTests: XCTestCase {
    private var folder = URL(fileURLWithPath: "/")

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try write("gyms/spare-room", #"""
        {"schema_version": 1, "kind": "gym", "id": "spare-room", "name": "Spare room", "equipment": ["bench"],
         "racks": [{"id": "db", "name": "Dumbbells", "kind": "dumbbell", "sizes": [10, 15, 20]}]}
        """#)
        try write("definitions/programs/two-lifts", program(press: "dumbbell-bench-press"))
        try write("athlete", athlete())
    }

    override func tearDownWithError() throws {
        try FileManager.default.removeItem(at: folder)
    }

    private func write(_ name: String, _ text: String) throws {
        let url = folder.appendingPathComponent("\(name).json")
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
    }

    private func athlete(program: String = "two-lifts", start: String = "2026-03-02", gym: String = "spare-room") -> String {
        #"{"schema_version": 1, "kind": "athlete", "usualGym": "\#(gym)", "programs": [{"program": "\#(program)", "startDate": "\#(start)"}]}"#
    }

    private func program(press: String) -> String {
        let week = ["sunday", "monday", "tuesday", "wednesday", "thursday", "friday", "saturday"]
            .map { #""\#($0)": "lift""# }.joined(separator: ", ")
        return #"""
        {"schema_version": 1, "kind": "program", "id": "two-lifts", "name": "Two lifts", "schedule": {"days": {\#(week)}},
         "days": [{"id": "lift", "name": "Lift", "category": "strength", "roundStyle": "stations", "items": [
           {"type": "slot", "id": "press", "role": "Press", "variants": ["\#(press)"], "scheme": {"rounds": 3, "reps": "8-12"}},
           {"type": "slot", "id": "squat", "role": "Squat", "variants": ["bb-goblet-squat"], "scheme": {"rounds": 3, "reps": "8-12"}}]}]}
        """#
    }

    private func weekPlan(load: Int) -> String {
        #"""
        {"kind": "week-plan", "schemaVersion": 1, "programID": "two-lifts", "weekStart": "2026-03-02",
         "days": {"lift": {"slots": {"press": {"load": {"field": "total", "value": \#(load), "unit": "lbs"}}}}}}
        """#
    }

    private func assertRefused(_ expected: String, line: UInt = #line) {
        let problems = TrainingFolderCheck(folder: folder).problems
        XCTAssertTrue(problems.contains { $0.contains(expected) }, "\(problems)", line: line)
    }

    func testAWholeFolderIsAccepted() throws {
        try write("week-plans/2026-03-02", weekPlan(load: 15))
        try write("workouts/2026-03-04-hotel", #"""
        {"schemaVersion": 1, "kind": "workout", "id": "2026-03-04-hotel", "date": "2026-03-04", "adjusts": "lift",
         "gym": "spare-room", "changes": {"squat": {"rounds": 2}}}
        """#)
        let check = TrainingFolderCheck(folder: folder)
        XCTAssertEqual(check.problems, [])
        XCTAssertEqual(check.programs.map(\.definition.id), ["two-lifts"])
        XCTAssertEqual(check.programs.map(\.start), ["2026-03-02"])
    }

    func testALiftTheGymCannotDoIsRefused() throws {
        try write("definitions/programs/two-lifts", program(press: "lat-pulldown"))
        assertRefused("(press) cannot be done at Spare room; it needs cable.")
    }

    func testAnAthleteFileThatPointsNowhereIsRefused() throws {
        try write("athlete", athlete(program: "other"))
        assertRefused("starts program \"other\"")
        try write("athlete", athlete(gym: "attic"))
        assertRefused("usual gym \"attic\"")
        try write("athlete", athlete(start: "2026-02-30"))
        assertRefused("\"2026-02-30\"")
        try FileManager.default.removeItem(at: folder.appendingPathComponent("athlete.json"))
        assertRefused("athlete.json cannot be read")
    }

    func testEquipmentTheAppWouldLeaveOutIsRefused() throws {
        try write("gyms/hotel", #"{"schema_version": 1, "kind": "gym", "id": "hotel", "name": "Hotel", "equipment": ["bands"]}"#)
        assertRefused("does not know the equipment \"bands\"")
        try write("gyms/hotel", #"{"schema_version": 1, "kind": "gym", "id": "inn", "name": "Inn"}"#)
        assertRefused("named after its id")
    }

    func testAWeekPlanLoadTheRackLacksIsRefused() throws {
        try write("week-plans/2026-03-02", weekPlan(load: 17))
        assertRefused("Spare room cannot load 17 lbs for press.")
    }

    func testABadWorkoutIsRefused() throws {
        try write("workouts/2026-03-04-a", #"""
        {"schemaVersion": 1, "kind": "workout", "id": "2026-03-04-a", "date": "2026-03-04", "adjusts": "lift",
         "changes": {"row": {"rounds": 2}}}
        """#)
        assertRefused("workouts/2026-03-04-a.json")
    }
}
