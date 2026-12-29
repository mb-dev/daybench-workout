import XCTest
@testable import WorkoutCore

/// The bundled Bodybuilding Starter: parity with the repo copies,
/// catalog-lint-grade content checks, and the PPL days actually emitting
/// straight sets through the live registry.
final class BodybuildingContentTests: XCTestCase {
    private static let repoContent = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .appendingPathComponent("content")

    private static let bundledContent = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .appendingPathComponent("Sources/WorkoutCore/Content/Bundled")

    /// The bundle ships a byte-identical copy of `content/`, so what can be
    /// customized is exactly what runs. Walks both trees, so a file added,
    /// removed or edited on one side only fails with no list to maintain. No
    /// file is exempt (every bundled file ships). Fix drift with
    /// `scripts/sync-content.py`.
    func testBundledTreeMatchesRepoContentTree() throws {
        let repo = try Self.relativeFiles(under: Self.repoContent)
        let bundled = try Self.relativeFiles(under: Self.bundledContent)
        XCTAssertFalse(repo.isEmpty, "content/ tree not found")
        XCTAssertEqual(Set(repo.keys).subtracting(bundled.keys).sorted(), [],
                       "in content/ but not bundled — run scripts/sync-content.py")
        XCTAssertEqual(Set(bundled.keys).subtracting(repo.keys).sorted(), [],
                       "bundled but not in content/ — run scripts/sync-content.py")
        for (path, data) in repo {
            if let other = bundled[path] {
                XCTAssertEqual(data, other, "\(path) differs — run scripts/sync-content.py")
            }
        }
    }

    private static func relativeFiles(under root: URL) throws -> [String: Data] {
        let enumerator = FileManager.default.enumerator(
            at: root, includingPropertiesForKeys: [.isRegularFileKey]
        )
        var result: [String: Data] = [:]
        while let url = enumerator?.nextObject() as? URL {
            guard try url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else { continue }
            let relative = String(url.standardizedFileURL.path.dropFirst(root.standardizedFileURL.path.count + 1))
            result[relative] = try Data(contentsOf: url)
        }
        return result
    }

    func testMergedSnapshotServesBothPrograms() {
        let snapshot = BundledContent.snapshot()
        XCTAssertNotNil(snapshot.program(id: "practice-week"))
        XCTAssertNotNil(snapshot.program(id: "bodybuilding-starter"))
        XCTAssertNotNil(snapshot.program(id: "practice-waves"))
        XCTAssertNotNil(snapshot.exercisesByID["bb-barbell-bench-press"], "bodybuilding pack merges into the one catalog")
        XCTAssertNotNil(snapshot.exercisesByID["practice-rest-chest"], "owner catalog survives the merge")
    }

    func testTheStarterOffersATempoDrillOutsideTheWeek() throws {
        let program = try XCTUnwrap(BundledContent.snapshot().program(id: "bodybuilding-starter"))
        let drill = try XCTUnwrap(program.days.first { $0.id == "bb-tempo" })
        XCTAssertNotEqual(drill.purpose, DayPlan.primaryPurpose, "optional, so no scheduled day changes")
        let exercise = try XCTUnwrap(BundledContent.snapshot().exercisesByID["tempo-slow-squat"])
        let tempo = try XCTUnwrap(exercise.tempo)
        XCTAssertEqual(tempo.repetitions, 8)
        XCTAssertEqual(tempo.steps.map(\.timing), [.fixed(seconds: 3), .fixed(seconds: 2), .fixed(seconds: 2)])
    }

    func testARestDayWalkIsNotCalledARide() throws {
        let store = ProgramProgressStore(backing: InMemoryProgramProgressBacking())
        store.activePlanID = "bodybuilding-starter"
        let calendar = Calendar.mondayFirst
        let tuesday = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 7, day: 7)))
        XCTAssertEqual(ProgramLibrary.plan(on: tuesday, calendar: calendar, store: store).cardioNoun, "walk")
    }

    func testAFiveDayProgramPutsTheStairsBeforeStrength() throws {
        let store = ProgramProgressStore(backing: InMemoryProgramProgressBacking())
        store.activePlanID = "practice-waves"
        let calendar = Calendar.mondayFirst
        let monday = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 7, day: 6)))
        store.setStartDate(monday, for: "practice-waves")

        let mondayRun = ProgramLibrary.plan(on: monday, calendar: calendar, store: store)
        XCTAssertEqual(mondayRun.dayID, "pw-run-recovery")
        XCTAssertEqual(mondayRun.timedExerciseIDs, ["practice-road-run"])
        XCTAssertEqual(mondayRun.cardioActivityKind, .running)

        let tuesday = try XCTUnwrap(calendar.date(byAdding: .day, value: 1, to: monday))
        let upperA = ProgramLibrary.plan(on: tuesday, calendar: calendar, store: store)
        XCTAssertEqual(upperA.dayID, "pw-strength-a")
        XCTAssertEqual(upperA.stationLineup.compactMap(\.exerciseID), [
            "bb-hammer-curl",
            "bb-machine-chest-press",
            "bb-single-arm-kneeling-pulldown",
        ])
        XCTAssertEqual(upperA.items.filter { $0.role == .work && $0.round > 0 }.count, 12)
        XCTAssertEqual(upperA.timedExerciseIDs, ["practice-stair-block"])
        XCTAssertEqual(upperA.cardioActivityKind, .stairClimbing)
        let firstTimed = try XCTUnwrap(upperA.items.firstIndex { $0.prescription == .timed })
        let firstStrength = try XCTUnwrap(upperA.items.firstIndex { $0.prescription.isLoggedEffortShaped })
        XCTAssertLessThan(firstTimed, firstStrength)

        let wednesday = try XCTUnwrap(calendar.date(byAdding: .day, value: 2, to: monday))
        XCTAssertTrue(ProgramLibrary.plan(on: wednesday, calendar: calendar, store: store).items.isEmpty)

        let sunday = try XCTUnwrap(calendar.date(byAdding: .day, value: 6, to: monday))
        XCTAssertEqual(ProgramLibrary.plan(on: sunday, calendar: calendar, store: store).dayID, "pw-run-easy")
    }

    func testSixLoadingWavesCarryRotationAcrossCycles() throws {
        let store = ProgramProgressStore(backing: InMemoryProgramProgressBacking())
        store.activePlanID = "practice-waves"
        let calendar = Calendar.mondayFirst
        let monday = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 7, day: 6)))
        store.setStartDate(monday, for: "practice-waves")

        func tuesday(weekOffset: Int) throws -> SessionPlan {
            let date = try XCTUnwrap(calendar.date(byAdding: .day, value: 1 + weekOffset * 7, to: monday))
            return ProgramLibrary.plan(on: date, calendar: calendar, store: store)
        }

        let waveOne = try tuesday(weekOffset: 0)
        XCTAssertEqual(waveOne.wave, 1)
        XCTAssertEqual(waveOne.wavesPerCycle, 6)
        XCTAssertEqual(waveOne.stationLineup.compactMap(\.exerciseID), [
            "bb-hammer-curl", "bb-machine-chest-press", "bb-single-arm-kneeling-pulldown",
        ])
        XCTAssertEqual(waveOne.stationLineup.first.map { waveOne.guidanceText(for: $0) }, "4×14–18 · wave 1/6")

        let waveTwo = try tuesday(weekOffset: 1)
        XCTAssertEqual(waveTwo.wave, 2)
        XCTAssertEqual(waveTwo.stationLineup.compactMap(\.exerciseID), waveOne.stationLineup.compactMap(\.exerciseID))
        XCTAssertEqual(waveTwo.stationLineup.first.map { waveTwo.guidanceText(for: $0) }, "4×11–16 · wave 2/6")

        let waveThree = try tuesday(weekOffset: 2)
        XCTAssertEqual(waveThree.wave, 3)
        XCTAssertEqual(waveThree.stationLineup.compactMap(\.exerciseID), [
            "bb-ez-bar-curl", "cable-chest-press", "straight-arm-pulldown",
        ], "the rotation moves every second wave")
        XCTAssertEqual(waveThree.stationLineup.first.map { waveThree.guidanceText(for: $0) }, "4×9–13 · wave 3/6")

        let waveFour = try tuesday(weekOffset: 3)
        XCTAssertEqual(waveFour.wave, 4)
        XCTAssertEqual(waveFour.stationLineup.compactMap(\.exerciseID), [
            "bb-ez-bar-curl", "cable-chest-press", "straight-arm-pulldown",
        ])
        XCTAssertEqual(waveFour.stationLineup.first.map { waveFour.guidanceText(for: $0) }, "4×14–18 · wave 4/6")

        let deload = try tuesday(weekOffset: 5)
        XCTAssertEqual(deload.wave, 6)
        XCTAssertEqual(deload.items.filter { $0.role == .work && $0.round > 0 }.count, 6)
        XCTAssertEqual(
            deload.stationLineup.first.map { deload.guidanceText(for: $0) },
            "2×11–16 · wave 6/6 · Easy week: stop well short of failure."
        )

        let nextCycle = try tuesday(weekOffset: 6)
        XCTAssertEqual(nextCycle.wave, 1)
        XCTAssertEqual(nextCycle.stationLineup.compactMap(\.exerciseID), [
            "bb-hammer-curl", "bb-machine-chest-press", "straight-arm-pulldown",
        ], "absolute-wave rotation must continue rather than reset with the loading cycle")

        let program = try XCTUnwrap(BundledContent.snapshot().program(id: "practice-waves"))
        XCTAssertEqual(program.trackedRotations.count, 8)
    }

    func testStarterContentQualityBar() throws {
        let snapshot = BundledContent.snapshot()
        let program = try XCTUnwrap(snapshot.program(id: "bodybuilding-starter"))

        for day in program.days where day.category == .strength {
            XCTAssertEqual(day.ordering, .slotMajor, "\(day.id) must run straight sets")
            XCTAssertEqual(day.restBetweenRoundsSeconds, 120)
            for slot in day.slots {
                XCTAssertEqual(slot.rotation.scheme.progressionGate, .allSets, "\(slot.rotation.id) must earn the rep ceiling across every straight set")
                XCTAssertFalse(slot.rotation.role.hasPrefix("A1"), "\(slot.rotation.id): the A1 prefix triggers owner test-week heuristics")
                XCTAssertGreaterThan(slot.pool.count, 1, "\(slot.rotation.id) needs swap breadth for a commercial gym")
            }
        }

        let bbExercises = snapshot.exercises.filter { $0.id.hasPrefix("bb-") }
        XCTAssertGreaterThanOrEqual(bbExercises.count, 50)
        for exercise in bbExercises {
            XCTAssertFalse(exercise.howTo?.isEmpty ?? true, "\(exercise.id) needs real execution text")
        }
    }

    /// Monday resolves to the push day when the starter is active —
    /// through the same ProgramLibrary path the whole app uses.
    func testActiveStarterResolvesWeekdays() {
        let store = ProgramProgressStore(backing: InMemoryProgramProgressBacking())
        store.activePlanID = "bodybuilding-starter"

        var monday = DateComponents()
        monday.year = 2026
        monday.month = 7
        monday.day = 6
        let calendar = Calendar.mondayFirst
        let mondayDate = calendar.date(from: monday)!
        store.setStartDate(mondayDate, for: "bodybuilding-starter")

        let push = ProgramLibrary.plan(on: mondayDate, calendar: calendar, store: store)
        XCTAssertEqual(push.dayID, "bb-push")
        XCTAssertEqual(push.ordering, .slotMajor)
        XCTAssertEqual(push.stationLineup.first?.exerciseID, "bb-barbell-bench-press")

        let tuesday = calendar.date(byAdding: .day, value: 1, to: mondayDate)!
        let rest = ProgramLibrary.plan(on: tuesday, calendar: calendar, store: store)
        XCTAssertEqual(rest.dayID, "bb-rest")
        XCTAssertEqual(rest.timedExerciseIDs.first, "bb-easy-walk")
    }

    /// A split program in full: the two-week A/B/A - B/A/B
    /// cycle from week-cycled weekday assignments, exercises returning
    /// every two weeks via per-exposure rotation, rest-pause as the
    /// prescription with the straight-set exceptions preserved, the quad
    /// top-set + backoff shape, and 4-week waves in 13-week quarters.
    func testASplitProgramRunsItsTwoWeekCycle() throws {
        let store = ProgramProgressStore(backing: InMemoryProgramProgressBacking())
        store.activePlanID = "practice-split"

        var monday = DateComponents()
        monday.year = 2026
        monday.month = 7
        monday.day = 6
        let calendar = Calendar.mondayFirst
        let mondayDate = calendar.date(from: monday)!
        store.setStartDate(mondayDate, for: "practice-split")

        func plan(dayOffset: Int) -> SessionPlan {
            ProgramLibrary.plan(on: calendar.date(byAdding: .day, value: dayOffset, to: mondayDate)!, calendar: calendar, store: store)
        }

        // Week 1: A B A · Week 2: B A B — the exact fortnight.
        XCTAssertEqual([0, 2, 4, 7, 9, 11].map { plan(dayOffset: $0).dayID },
                       ["ps-torso", "ps-legs-arms", "ps-torso", "ps-legs-arms", "ps-torso", "ps-legs-arms"])

        func chest(dayOffset: Int) -> String? {
            plan(dayOffset: dayOffset).stationLineup.first { $0.slotID == "pst-1" }?.exerciseID
        }

        // Chest advances A1→A2→A3 across torso EXPOSURES: W1 Mon machine,
        // W1 Fri incline, W2 Wed pec deck, W3 Mon wraps to machine.
        XCTAssertEqual(chest(dayOffset: 0), "bb-machine-chest-press")
        XCTAssertEqual(chest(dayOffset: 4), "bb-incline-barbell-press")
        XCTAssertEqual(chest(dayOffset: 9), "bb-pec-deck-fly")
        XCTAssertEqual(chest(dayOffset: 14), "bb-machine-chest-press")

        // Rest-pause is the prescription; back thickness stays straight.
        let torso = plan(dayOffset: 0)
        let chestSlot = try XCTUnwrap(torso.stationLineup.first { $0.slotID == "pst-1" })
        let thickness = try XCTUnwrap(torso.stationLineup.first { $0.slotID == "pst-4" })
        XCTAssertTrue(chestSlot.prescription.isRestPause)
        guard case .effort = thickness.prescription else {
            return XCTFail("back thickness must stay a straight set")
        }
        XCTAssertTrue(try XCTUnwrap(torso.guidanceText(for: thickness)).contains("never rest-pause"))

        // Quads: top set + backoff at ~80%.
        let legs = plan(dayOffset: 2)
        let quadSets = legs.items.filter { $0.role == .work && $0.slotID == "psl-3" }
        XCTAssertEqual(quadSets.count, 2)
        XCTAssertNil(quadSets[0].loadFactor)
        XCTAssertEqual(quadSets[1].loadFactor, 0.8)

        // 4-week waves: W4 Monday is still wave 1; W5 begins wave 2.
        // Week 13 is the quarter's pivot: deload, last wave, not a test.
        let clock = ProgramLibrary.clock(store: store)
        XCTAssertEqual(clock.position(on: calendar.date(byAdding: .day, value: 21, to: mondayDate)!).wave, 1)
        XCTAssertEqual(clock.position(on: calendar.date(byAdding: .day, value: 28, to: mondayDate)!).wave, 2)
        let pivot = clock.position(on: calendar.date(byAdding: .day, value: 84, to: mondayDate)!)
        XCTAssertEqual(pivot.weekInCycle, 13)
        XCTAssertTrue(pivot.isMobilityDeloadWeek)
        XCTAssertFalse(pivot.isTestWeek)
        XCTAssertEqual(pivot.wave, 3, "the pivot rides the last wave so rotation holds")
    }
}
