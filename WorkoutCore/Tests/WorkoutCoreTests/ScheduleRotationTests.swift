import XCTest
@testable import WorkoutCore

/// Week-cycled weekday assignments and per-exposure variant rotation —
/// the two axes that make a 2-week A/B/A · B/A/B split with
/// every-exposure exercise rotation expressible as pure schedule data.
final class ScheduleRotationTests: XCTestCase {
    private func makeProgram() throws -> ProgramDefinition {
        let json = """
        {
          "schema_version": 1, "kind": "program", "id": "ab", "name": "AB",
          "schedule": { "mode": "weekday", "days": {
            "sunday": "off", "monday": ["day-a", "day-b"], "tuesday": "off",
            "wednesday": ["day-b", "day-a"], "thursday": "off",
            "friday": ["day-a", "day-b"], "saturday": "off" } },
          "days": [
            { "id": "day-a", "name": "A", "category": "strength", "roundStyle": "stations", "ordering": "slotMajor",
              "items": [ { "type": "slot", "id": "a1", "role": "Press", "rotates": "exposure",
                           "variants": ["ex-1", "ex-2", "ex-3"],
                           "scheme": { "rounds": 1, "reps": "8-12" } } ] },
            { "id": "day-b", "name": "B", "category": "strength", "roundStyle": "stations", "ordering": "slotMajor",
              "items": [ { "type": "slot", "id": "b1", "role": "Curl", "rotates": "exposure",
                           "variants": ["ex-1", "ex-2", "ex-3"],
                           "scheme": { "rounds": 1, "reps": "8-12" } } ] },
            { "id": "off", "name": "Rest", "category": "cardio", "roundStyle": "circuit" }
          ]
        }
        """
        let pack = """
        { "schema_version": 2, "kind": "exercise-pack", "id": "p", "name": "P", "exercises": [
          { "id": "ex-1", "name": "One", "pattern": "Press", "category": "strength",
            "evidence": { "usefulness": 3, "functionalArea": "Press", "programRole": "Test", "station": "test", "sources": ["Test Source"], "trackingRule": "Track exact exercise history." } },
          { "id": "ex-2", "name": "Two", "pattern": "Press", "category": "strength",
            "evidence": { "usefulness": 3, "functionalArea": "Press", "programRole": "Test", "station": "test", "sources": ["Test Source"], "trackingRule": "Track exact exercise history." } },
          { "id": "ex-3", "name": "Three", "pattern": "Press", "category": "strength",
            "evidence": { "usefulness": 3, "functionalArea": "Press", "programRole": "Test", "station": "test", "sources": ["Test Source"], "trackingRule": "Track exact exercise history." } } ] }
        """
        let set = try ContentImporter.load(files: [
            (name: "ab.json", data: Data(json.utf8)),
            (name: "p.json", data: Data(pack.utf8)),
        ])
        return try XCTUnwrap(set.programs.first)
    }

    func testWeekdayAssignmentsCycleByWeek() throws {
        let program = try makeProgram()
        // Weekday 2 = Monday.
        XCTAssertEqual(program.day(forWeekday: 2, weekIndex: 0)?.id, "day-a")
        XCTAssertEqual(program.day(forWeekday: 2, weekIndex: 1)?.id, "day-b")
        XCTAssertEqual(program.day(forWeekday: 2, weekIndex: 2)?.id, "day-a")
        XCTAssertEqual(program.day(forWeekday: 4, weekIndex: 0)?.id, "day-b")
        XCTAssertEqual(program.day(forWeekday: 4, weekIndex: 1)?.id, "day-a")
        XCTAssertEqual(program.day(forWeekday: 1, weekIndex: 5)?.id, "off", "single assignments are week-invariant")
    }

    /// The 2-week pattern gives day-a these occurrences: W0 Mon, W0 Fri,
    /// W1 Wed, W2 Mon… — the exposure counter drives variants through
    /// 1→2→3 across them, exactly "each exercise returns every 2 weeks".
    func testExposureIndexCountsScheduledOccurrences() throws {
        let program = try makeProgram()
        XCTAssertEqual(program.scheduledOccurrenceIndex(ofDay: "day-a", beforeWeek: 0, weekday: 2), 0, "W0 Mon is the first exposure")
        XCTAssertEqual(program.scheduledOccurrenceIndex(ofDay: "day-a", beforeWeek: 0, weekday: 6), 1, "W0 Fri follows W0 Mon")
        XCTAssertEqual(program.scheduledOccurrenceIndex(ofDay: "day-a", beforeWeek: 1, weekday: 4), 2, "W1 Wed is the third")
        XCTAssertEqual(program.scheduledOccurrenceIndex(ofDay: "day-a", beforeWeek: 2, weekday: 2), 3, "W2 Mon wraps the rotation")

        let slot = try XCTUnwrap(program.day(id: "day-a")?.slots.first)
        XCTAssertEqual(slot.rotation.variantID(absoluteWave: 0, scheduledOccurrenceIndex: 0), "ex-1")
        XCTAssertEqual(slot.rotation.variantID(absoluteWave: 0, scheduledOccurrenceIndex: 1), "ex-2")
        XCTAssertEqual(slot.rotation.variantID(absoluteWave: 0, scheduledOccurrenceIndex: 2), "ex-3")
        XCTAssertEqual(slot.rotation.variantID(absoluteWave: 5, scheduledOccurrenceIndex: 3), "ex-1", "exposure mode ignores waves and wraps")
    }

    func testExposureRotationFlowsThroughPlanResolution() throws {
        let program = try makeProgram()
        let day = try XCTUnwrap(program.day(id: "day-a"))
        let position = ProgramClock.Position(
            macrocycle: 1, wave: 1, weekInWave: 1, weekInCycle: 1,
            absoluteWave: 0, isTestWeek: false, isMobilityDeloadWeek: false
        )
        let lookup: (String) -> Exercise? = { id in
            Exercise(id: id, name: id, pattern: "Press", category: .strength, load: [.total()])
        }
        XCTAssertEqual(day.plan(at: position, scheduledOccurrenceIndex: 0, lookup: lookup).stationLineup.first?.exerciseID, "ex-1")
        XCTAssertEqual(day.plan(at: position, scheduledOccurrenceIndex: 1, lookup: lookup).stationLineup.first?.exerciseID, "ex-2")
    }
}
