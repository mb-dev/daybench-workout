import XCTest
@testable import WorkoutCore

/// The file-format contract: hand-written JSON decodes into runtime
/// models, models encode back into the same DTOs, and every range/enum
/// spelling round-trips. These samples are the schema's specification by
/// example.
final class ContentSchemaTests: XCTestCase {
    private let sampleProgram = """
    {
      "schema_version": 1,
      "kind": "program",
      "id": "sample",
      "name": "Sample Program",
      "subtitle": "Two days and rest.",
      "schedule": {
        "days": {
          "sunday": "rest", "monday": "day-a", "tuesday": "rest",
          "wednesday": "day-a", "thursday": "rest", "friday": "day-b", "saturday": "rest"
        }
      },
      "narrative": {
        "progression": { "name": "Double Progression", "summary": "Reps then load.", "rules": ["Top of range → add load"] },
        "pillars": [ { "category": "strength", "name": "Lift", "weeklyTarget": "2 sessions", "focus": "Full body", "dayIds": ["day-a", "day-b"] } ]
      },
      "trackedRotations": [ { "label": "Mon · Press", "dayId": "day-a", "slotId": "a1" } ],
      "days": [
        {
          "id": "day-a", "name": "Day A", "category": "strength", "roundStyle": "stations",
          "items": [
            {
              "type": "rounds",
              "count": 4,
              "items": [
                {
                  "type": "slot",
                  "id": "a1", "role": "Press", "variants": ["press-1"],
                  "pool": ["press-1", "press-2"],
                  "scheme": { "rounds": 4, "reps": "4-6" },
                  "schemeByWave": { "3": { "rounds": 3, "reps": "8-10", "note": "volume wave" } },
                  "schemeByVariant": { "press-2": { "rounds": 4, "reps": "10-12", "note": "row range" } },
                  "deloadVariants": { "press-1": "press-2" }
                }
              ],
              "betweenRoundsCadence": "cycle",
              "betweenRounds": [
                { "type": "rest", "seconds": 90 },
                { "type": "exercise", "exerciseId": "stretch-1", "note": "30 s each side" }
              ]
            }
          ]
        },
        {
          "id": "day-b", "name": "Day B", "category": "strength", "roundStyle": "stations",
          "ordering": "slotMajor",
          "restSeconds": 120,
          "items": [
            { "type": "slot", "id": "b1", "role": "Row", "variants": ["press-2"], "scheme": { "rounds": 3, "reps": "8-12" } }
          ]
        },
        {
          "id": "rest", "name": "Rest & Recovery", "category": "cardio", "roundStyle": "circuit",
          "items": [
            { "type": "exercise", "exerciseId": "walk" },
            { "type": "exercise", "id": "hard-1", "exerciseId": "hard" },
            { "type": "exercise", "id": "easy-1", "exerciseId": "easy" },
            { "type": "exercise", "id": "hard-2", "exerciseId": "hard" },
            { "type": "exercise", "id": "easy-2", "exerciseId": "easy" }
          ]
        }
      ]
    }
    """

    private let samplePack = """
    {
      "schema_version": 2,
      "kind": "exercise-pack",
      "id": "sample-pack",
      "name": "Sample Pack",
      "exercises": [
        {
          "id": "press-1", "name": "Barbell Bench Press", "pattern": "Horizontal Press",
          "category": "strength", "equipment": ["barbell", "bench"],
          "evidence": { "usefulness": 5, "functionalArea": "Horizontal Push", "programRole": "Anchor", "station": "rack-db", "sources": ["Sample strength source"], "trackingRule": "Compare exact exercise history." },
          "howTo": "Row the bar down, press up.",
          "progressionType": "load",
          "load": [ { "field": "total" } ]
        },
        {
          "id": "press-2", "name": "Chest-Supported Row", "pattern": "Row",
          "category": "strength", "equipment": ["dumbbell", "bench"],
          "evidence": { "usefulness": 4, "functionalArea": "Row", "programRole": "Accessory", "station": "rack-db", "sources": ["Sample strength source"], "trackingRule": "Compare exact exercise history." },
          "load": [ { "field": "iron", "step": 2.5 } ]
        },
        {
          "id": "stretch-1", "name": "Wall Pec Stretch", "pattern": "Pec",
          "category": "mobility", "sides": "alternating",
          "evidence": { "usefulness": 4, "functionalArea": "Shoulder Mobility", "programRole": "Mobility Skill", "station": "open-floor", "sources": ["made up"], "trackingRule": "Track mobility outcome." },
          "tempo": { "steps": [ { "label": "Hold", "adjustable": "20-40" }, { "label": "Switch", "spoken": true } ], "repetitions": 1, "repRange": "1-2" },
          "measurement": { "label": "Reach", "unit": "in", "prompt": "Distance past frame", "min": -6, "max": 12, "higherIsBetter": true }
        },
        {
          "id": "walk", "name": "Easy Walk", "pattern": "Walk",
          "category": "cardio",
          "evidence": { "usefulness": 3, "functionalArea": "Cardio", "programRole": "Conditioning", "station": "cardio", "sources": ["Sample cardio source"], "trackingRule": "Track duration and heart rate." },
          "durationSeconds": 1200, "targetHeartRate": "100-125", "cue": "Optional."
        },
        {
          "id": "hard", "name": "Hard", "pattern": "Bike",
          "category": "cardio",
          "evidence": { "usefulness": 3, "functionalArea": "Cardio", "programRole": "Conditioning", "station": "bike", "sources": ["Sample cardio source"], "trackingRule": "Track watts and duration." },
          "durationSeconds": 60, "targetWatts": "180-220"
        },
        {
          "id": "easy", "name": "Easy", "pattern": "Bike",
          "category": "cardio",
          "evidence": { "usefulness": 3, "functionalArea": "Cardio", "programRole": "Conditioning", "station": "bike", "sources": ["Sample cardio source"], "trackingRule": "Track heart rate and duration." },
          "durationSeconds": 120, "targetHeartRate": "110-125"
        }
      ]
    }
    """

    private func loadSample() throws -> ContentSet {
        try ContentImporter.load(files: [
            (name: "sample.json", data: Data(sampleProgram.utf8)),
            (name: "sample-pack.json", data: Data(samplePack.utf8)),
        ])
    }

    func testSampleContentDecodesIntoRuntimeModels() throws {
        let set = try loadSample()
        XCTAssertEqual(set.programs.count, 1)
        let program = try XCTUnwrap(set.programs.first)
        XCTAssertEqual(program.weekdayDayIDs[2], ["day-a"])
        XCTAssertEqual(program.weekdayDayIDs[1], ["rest"])
        XCTAssertEqual(program.pillars.first?.dayIds, ["day-a", "day-b"])
        XCTAssertEqual(program.trackedRotations.first?.slotId, "a1")

        let dayA = try XCTUnwrap(program.day(id: "day-a"))
        XCTAssertEqual(dayA.ordering, .roundMajor)
        guard case .rounds(let group) = dayA.items.first else {
            return XCTFail("expected day-a to decode as a rounds item")
        }
        XCTAssertEqual(group.count, 4)
        XCTAssertEqual(group.betweenRoundsCadence, .cycle)
        guard case .rest(let rest) = group.betweenRounds.first else {
            return XCTFail("expected rest between rounds")
        }
        XCTAssertEqual(rest.seconds, 90)
        guard case .exercise(let betweenExercise) = group.betweenRounds.last else {
            return XCTFail("expected stretch exercise between rounds")
        }
        XCTAssertEqual(betweenExercise.exerciseID, "stretch-1")
        XCTAssertEqual(betweenExercise.note, "30 s each side")
        let slot = try XCTUnwrap(dayA.slots.first)
        XCTAssertEqual(slot.rotation.scheme.reps, 4...6)
        XCTAssertEqual(slot.rotation.schemeByWave[3]?.reps, 8...10)
        XCTAssertEqual(slot.rotation.schemeByVariant["press-2"]?.reps, 10...12)
        XCTAssertEqual(slot.pool, ["press-1", "press-2"])
        XCTAssertEqual(slot.deloadVariantByExerciseID["press-1"], "press-2")

        let dayB = try XCTUnwrap(program.day(id: "day-b"))
        XCTAssertEqual(dayB.ordering, .slotMajor)

        let bench = try XCTUnwrap(set.exercisesByID["press-1"])
        XCTAssertEqual(bench.equipment, [.barbell, .bench])
        XCTAssertEqual(bench.load.first?.id, LoggedSetField.totalLoadID)
        XCTAssertEqual(bench.progressionType, .load)
        XCTAssertEqual(bench.evidence.sourceRefs, ["Sample strength source"])
        XCTAssertEqual(bench.evidence.stationID, "rack-db")

        let stretch = try XCTUnwrap(set.exercisesByID["stretch-1"])
        XCTAssertEqual(stretch.sides, .alternating)
        XCTAssertEqual(stretch.tempo?.repRange, 1...2)
        XCTAssertEqual(stretch.measurement?.range, -6...12)
        XCTAssertEqual(stretch.evidence.sourceText, "made up")
    }

    func testCyclicBetweenRoundItemsSelectOneItemPerBreakInOrder() throws {
        let set = try loadSample()
        let day = try XCTUnwrap(set.programs.first?.day(id: "day-a"))
        let plan = day.plan(at: position(), lookup: { set.exercisesByID[$0] })
        let breakItems = plan.items.filter { $0.role != .work }

        XCTAssertEqual(breakItems.map(\.role), [.rest, .restStretch, .rest])
        XCTAssertEqual(breakItems.map(\.exerciseID), [nil, "stretch-1", nil])
    }

    func testTimedExercisesStayInDeclaredOrder() throws {
        let set = try loadSample()
        let rest = try XCTUnwrap(set.programs.first?.day(id: "rest"))
        let plan = rest.plan(at: position(), lookup: { set.exercisesByID[$0] })
        XCTAssertEqual(
            plan.items.compactMap(\.exerciseID),
            ["walk", "hard", "easy", "hard", "easy"]
        )
        XCTAssertEqual(set.exercisesByID["hard"]?.target?.wattsRange, 180...220)
    }

    func testExerciseRoundTripsThroughDTO() throws {
        let set = try loadSample()
        for exercise in set.exercises {
            let dto = ExerciseFileDTO(exercise: exercise)
            let decoded = try dto.exercise()
            XCTAssertEqual(decoded, exercise, "\(exercise.id) must round-trip")
        }
    }

    func testDayPlanRoundTripsThroughDTO() throws {
        let set = try loadSample()
        for day in try XCTUnwrap(set.programs.first).days {
            let dto = DayFileDTO(day: day)
            let decoded = try dto.dayPlan()
            XCTAssertEqual(decoded, day, "\(day.id) must round-trip")
        }
    }

    func testRangeTextEdges() throws {
        XCTAssertEqual(try RangeText.parse("5"), 5...5)
        XCTAssertEqual(try RangeText.parse("4-6"), 4...6)
        XCTAssertEqual(RangeText.text(4...6), "4-6")
        XCTAssertEqual(RangeText.text(5...5), "5")
        XCTAssertThrowsError(try RangeText.parse("6-4"))
        XCTAssertThrowsError(try RangeText.parse("abc"))
    }

    private func position() -> ProgramClock.Position {
        ProgramClock.Position(
            macrocycle: 1,
            wave: 1,
            weekInWave: 1,
            weekInCycle: 1,
            absoluteWave: 0,
            isTestWeek: false,
            isMobilityDeloadWeek: false
        )
    }
}
