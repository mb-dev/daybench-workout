import XCTest
@testable import WorkoutCore

/// Verifies the blueprint-driven scheduling layer (task #4):
/// `ProgramLibrary.plan(on:)`/`upcomingScheduledWorkouts` map each
/// weekday to the correct `DayBlueprint`, resolve every occurrence
/// through `ProgramClock` *at that occurrence's own date* (so a list
/// spanning a wave boundary shows different variants per day) — Sunday
/// included, since task #12 made it a normal `DayBlueprint` too.
///
/// Every test that needs a `ProgramProgressStore` builds its own isolated,
/// in-memory-backed instance rather than touching `.shared` (real
/// `UserDefaults`) — no global state to clear between tests.
final class ProgramLibraryTests: XCTestCase {
    func testWednesdayHingeSchedulesSingleDumbbellRDLAndKeepsAlternatives() throws {
        let plan = try XCTUnwrap(ProgramBlueprints.wednesday.plan(at: ProgramClock.Position(
            macrocycle: 1,
            wave: 1,
            weekInWave: 1,
            weekInCycle: 1,
            absoluteWave: 0,
            isTestWeek: false,
            isMobilityDeloadWeek: false
        )))
        let hinge = try XCTUnwrap(plan.items.first { $0.slotID == "wed-a3" })
        XCTAssertEqual(hinge.exerciseID, "synergy-360-pull-through")
        XCTAssertEqual(
            hinge.swapPool,
            [
                "synergy-360-pull-through",
                "keiser-rack-rdl",
                "keiser-hip-extension-one-leg-rdl",
                "kb-romanian-deadlift",
            ]
        )
    }

    func testWednesdayRelativeStrengthSlotsRequireAllSetsWhileHingeKeepsTopSetGate() throws {
        let plan = try XCTUnwrap(ProgramBlueprints.wednesday.plan(at: ProgramClock.Position(
            macrocycle: 1,
            wave: 1,
            weekInWave: 1,
            weekInCycle: 1,
            absoluteWave: 0,
            isTestWeek: false,
            isMobilityDeloadWeek: false
        )))

        let chinUp = try XCTUnwrap(plan.items.first { $0.slotID == "wed-a1" })
        let hinge = try XCTUnwrap(plan.items.first { $0.slotID == "wed-a3" })
        let dip = try XCTUnwrap(plan.items.first { $0.slotID == "wed-a5" })

        XCTAssertEqual(chinUp.progressionGate, .allSets)
        XCTAssertEqual(chinUp.progressionSetCount, 4)
        XCTAssertEqual(dip.progressionGate, .allSets)
        XCTAssertEqual(dip.progressionSetCount, 4)
        XCTAssertEqual(hinge.progressionGate, .topSet, "deadlift/RDL-style ramped work keeps the existing top-set gate")
    }

    private var utcCalendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }

    private func date(year: Int, month: Int, day: Int) -> Date {
        utcCalendar.date(from: DateComponents(year: year, month: month, day: day))!
    }

    private func isolatedStore() -> ProgramProgressStore {
        ProgramProgressStore(backing: InMemoryProgramProgressBacking())
    }

    // MARK: - Weekday -> blueprint mapping

    func testEachWeekdayResolvesItsOwnBlueprint() {
        // 2026-01-05 is a Monday (UTC).
        let monday = date(year: 2026, month: 1, day: 5)
        let clock = ProgramClock(anchorDate: monday)
        let position = clock.position(on: monday, calendar: utcCalendar)

        let expected: [(dayOffset: Int, blueprintID: String, category: WorkoutCategory)] = [
            (0, "monday", .strength),
            (1, "tuesday", .mobility),
            (2, "wednesday", .strength),
            (3, "thursday", .mobility),
            (4, "friday", .strength),
            (5, "saturday", .mobility),
        ]

        for (offset, blueprintID, category) in expected {
            let date = utcCalendar.date(byAdding: .day, value: offset, to: monday)!
            let plan = ProgramLibrary.plan(on: date, calendar: utcCalendar)
            let expectedBlueprint = ProgramBlueprints.all.first { $0.id == blueprintID }!
            XCTAssertEqual(plan.dayID, expectedBlueprint.id, "day offset \(offset)")
            XCTAssertEqual(plan.category, category, "day offset \(offset)")
            XCTAssertEqual(plan.stationLineup.count, expectedBlueprint.plan(at: position).stationLineup.count, "day offset \(offset)")
        }
    }

    /// Sunday is a normal `DayPlan` like every other day, resolved
    /// through the exact same `ProgramLibrary.plan(on:)` path — no
    /// special-cased "route to the ride instead of a day".
    func testSundayResolvesToItsOwnTimedSessionBlueprint() {
        let monday = date(year: 2026, month: 1, day: 5)
        let sunday = utcCalendar.date(byAdding: .day, value: 6, to: monday)!

        let plan = ProgramLibrary.plan(on: sunday, calendar: utcCalendar)

        XCTAssertEqual(plan.dayID, ProgramBlueprints.sunday.id)
        XCTAssertEqual(plan.category, .cardio)
        XCTAssertEqual(plan.timedExerciseIDs.count, 3, "warm-up, main set, cool-down")
        XCTAssertEqual(
            plan.timedExerciseIDs,
            ["base-ride-easy-start", "base-ride-main-set", "base-ride-cooldown"]
        )
    }

    // MARK: - Wave-boundary occurrences resolve independently

    /// The anchor is set so day 20 (a Monday, 3 weeks out) is still wave 1
    /// but day 21 (the next Monday) has crossed into wave 2 — a 2-week
    /// `upcomingScheduledWorkouts` window spanning that boundary should
    /// show two different Monday variants, not the same one twice.
    func testUpcomingWorkoutsAcrossAWaveBoundaryShowDifferentVariants() {
        let store = isolatedStore()
        let anchor = date(year: 2026, month: 1, day: 5) // Monday, wave 1 week 1
        store.setStartDate(anchor, for: ProgramLibrary.planID)

        let lastMondayOfWaveOne = utcCalendar.date(byAdding: .day, value: 14, to: anchor)! // day 14: still wave 1
        let firstMondayOfWaveTwo = utcCalendar.date(byAdding: .day, value: 21, to: anchor)! // day 21: wave 2

        let waveOneMonday = ProgramLibrary.plan(on: lastMondayOfWaveOne, calendar: utcCalendar, store: store)
        let waveTwoMonday = ProgramLibrary.plan(on: firstMondayOfWaveTwo, calendar: utcCalendar, store: store)

        XCTAssertEqual(waveOneMonday.stationLineup.first?.exerciseID, "bb-landmine-squat")
        XCTAssertEqual(waveTwoMonday.stationLineup.first?.exerciseID, "bb-goblet-squat")
        XCTAssertNotEqual(waveOneMonday.stationLineup.first?.exerciseID, waveTwoMonday.stationLineup.first?.exerciseID)
    }

    func testUpcomingScheduledWorkoutsCountAndOrderMatchTheWeeklyPlan() {
        let store = isolatedStore()
        let anchor = date(year: 1, month: 1, day: 1)
        store.setStartDate(anchor, for: ProgramLibrary.planID)

        let monday = date(year: 2026, month: 1, day: 5)
        let upcoming = ProgramLibrary.upcomingScheduledWorkouts(referenceDate: monday, count: 7, calendar: utcCalendar, store: store)

        XCTAssertEqual(upcoming.count, 7)
        XCTAssertEqual(
            upcoming.map { $0.plan.category },
            [.strength, .mobility, .strength, .mobility, .strength, .mobility, .cardio]
        )
        XCTAssertEqual(upcoming.map { $0.date }, (0..<7).map { utcCalendar.date(byAdding: .day, value: $0, to: monday)! })
    }

    func testTodayPlansGroupsWeekdayAvailableOptionalPurposeDays() {
        let store = isolatedStore()
        let monday = date(year: 2026, month: 1, day: 5)
        store.setStartDate(monday, for: ProgramLibrary.planID)
        let tuesday = date(year: 2026, month: 1, day: 6)

        let todayPlans = ProgramLibrary.todayPlans(on: tuesday, calendar: utcCalendar, store: store)
        let movementBreaks = todayPlans.optionalByPurpose["movement_break"] ?? []

        XCTAssertEqual(todayPlans.primary.dayID, "tuesday")
        XCTAssertEqual(todayPlans.primary.purpose, SessionPlan.primaryPurpose)
        XCTAssertEqual(movementBreaks.map(\.dayID), ["break-calf", "break-outer-hip"])
        XCTAssertTrue(movementBreaks.allSatisfy { $0.purpose == "movement_break" })
        XCTAssertTrue(movementBreaks.allSatisfy { $0.items.filter { $0.role == .work }.count == 1 })
    }

    func testMovementBreakWeekdayCadenceMatchesTheDistributedSupportPlan() {
        let store = isolatedStore()
        let monday = date(year: 2026, month: 1, day: 5)
        store.setStartDate(monday, for: ProgramLibrary.planID)

        let tuesday = date(year: 2026, month: 1, day: 6)
        let thursday = date(year: 2026, month: 1, day: 8)
        let saturday = date(year: 2026, month: 1, day: 10)
        let sunday = date(year: 2026, month: 1, day: 11)

        func breakIDs(on date: Date) -> [String] {
            ProgramLibrary.todayPlans(on: date, calendar: utcCalendar, store: store)
                .optionalByPurpose["movement_break"]?
                .map(\.dayID) ?? []
        }

        XCTAssertEqual(breakIDs(on: monday), [])
        XCTAssertEqual(breakIDs(on: tuesday), ["break-calf", "break-outer-hip"])
        XCTAssertEqual(breakIDs(on: thursday), ["break-calf", "break-hip-front"])
        XCTAssertEqual(breakIDs(on: saturday), ["break-calf", "break-outer-hip"])
        XCTAssertEqual(breakIDs(on: sunday), ["break-hip-front"])
    }

    func testOptionalExposureRotationAdvancesCalfAngleAcrossScheduledBreaks() throws {
        let store = isolatedStore()
        let monday = date(year: 2026, month: 1, day: 5)
        store.setStartDate(monday, for: ProgramLibrary.planID)

        let dates = [6, 8, 10, 13].map { date(year: 2026, month: 1, day: $0) }
        let expected = [
            "practice-break-calf-out",
            "practice-break-calf-straight",
            "practice-break-calf-in",
            "practice-break-calf-out",
        ]

        for (date, expectedID) in zip(dates, expected) {
            let calf = try XCTUnwrap(
                ProgramLibrary.todayPlans(on: date, calendar: utcCalendar, store: store)
                    .optionalByPurpose["movement_break"]?
                    .first { $0.dayID == "break-calf" }
            )
            XCTAssertEqual(calf.items.first(where: { $0.role == .work })?.exerciseID, expectedID)
        }
    }

    func testOptionalPurposeDaysDoNotEnterUpcomingScheduledWorkouts() {
        let store = isolatedStore()
        let anchor = date(year: 2026, month: 1, day: 5)
        store.setStartDate(anchor, for: ProgramLibrary.planID)

        let upcoming = ProgramLibrary.upcomingScheduledWorkouts(referenceDate: anchor, count: 14, calendar: utcCalendar, store: store)

        XCTAssertFalse(upcoming.contains { $0.plan.purpose != SessionPlan.primaryPurpose })
        XCTAssertFalse(upcoming.contains { $0.plan.dayID.hasPrefix("break-") })
    }

    // MARK: - Resolved plan carries the wave's variant as slot default

    func testResolvedPlanSlotDefaultsToTheDueWaveVariant() {
        let store = isolatedStore()
        let anchor = date(year: 2026, month: 1, day: 5) // Monday, wave 1
        store.setStartDate(anchor, for: ProgramLibrary.planID)

        let waveTwoMonday = utcCalendar.date(byAdding: .day, value: 21, to: anchor)!
        let plan = ProgramLibrary.plan(on: waveTwoMonday, calendar: utcCalendar, store: store)
        let slot = try! XCTUnwrap(plan.stationLineup.first)

        XCTAssertEqual(slot.exerciseID, "bb-goblet-squat")
        XCTAssertTrue(slot.swapPool.contains("bb-landmine-squat"), "other wave variants stay selectable")
        XCTAssertEqual(plan.guidanceText(for: slot), "4×3–5 · wave 2/4")
    }

    // MARK: - Manual rotation offset flow (early-rotate accept)

    /// An accepted early-rotate suggestion (`store.rotationOffsets`) must
    /// actually change what `ProgramLibrary.plan(on:)` serves —
    /// otherwise accepting the suggestion would be a no-op.
    func testWorkoutOnDateHonorsStoredRotationOffset() {
        let store = isolatedStore()
        let anchor = date(year: 2026, month: 1, day: 5) // Monday, wave 1
        store.setStartDate(anchor, for: ProgramLibrary.planID)

        let withoutOffset = ProgramLibrary.plan(on: anchor, calendar: utcCalendar, store: store)
        XCTAssertEqual(withoutOffset.stationLineup.first?.exerciseID, "bb-landmine-squat")

        store.incrementRotationOffset(for: "mon-a1")
        let withOffset = ProgramLibrary.plan(on: anchor, calendar: utcCalendar, store: store)

        XCTAssertEqual(withOffset.stationLineup.first?.exerciseID, "bb-goblet-squat")
        XCTAssertNotEqual(withoutOffset.stationLineup.first?.exerciseID, withOffset.stationLineup.first?.exerciseID)
    }

    // MARK: - Start-date anchor persistence

    func testProgramStartDateStorePersistsEditedStartDate() throws {
        let store = isolatedStore()
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(secondsFromGMT: 0))
        let editedDate = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 6, day: 15, hour: 14)))

        store.setStartDate(editedDate, for: ProgramLibrary.planID)

        let stored = store.startDate(
            for: ProgramLibrary.planID,
            referenceDate: try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 7, day: 1)))
        )
        XCTAssertEqual(stored, editedDate)
    }
}
