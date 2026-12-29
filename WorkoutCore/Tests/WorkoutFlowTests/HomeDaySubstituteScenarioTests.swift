import XCTest
@testable import WorkoutFlow
@testable import WorkoutCore

/// A day run without the gym's equipment: each of Friday's five slots
/// carries a home substitute, swapped in through the same per-slot control
/// `MidSessionSwapScenarioTests` covers. The home options must resolve into
/// the slot pools, and a swap must persist through to logged history.
final class HomeDaySubstituteScenarioTests: XCTestCase {
    private var utcCalendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        calendar.firstWeekday = 2
        return calendar
    }

    private func date(year: Int, month: Int, day: Int) -> Date {
        utcCalendar.date(from: DateComponents(year: year, month: month, day: day))!
    }

    private let homeIDsInSlotOrder = [
        "kb-romanian-deadlift",
        "ring-knee-raise",
        "kb-shoulder-press-single-arm",
        "practice-kettlebell-calf-raise",
        "ring-pullup-feet-assisted",
    ]

    /// Every one of Friday's five slots must offer its home substitute as
    /// a selectable swap-pool member — this is what "resolves for a
    /// Friday" means under the fallback (no separate home `DayBlueprint`,
    /// no chooser): the home exercise is just another swappable pool
    /// member.
    @MainActor
    func testFridaysFiveSlotsEachOfferTheirHomeSubstitute() throws {
        let friday = date(year: 2026, month: 1, day: 9)
        let driver = ScenarioDriver(anchorDate: friday, calendar: utcCalendar)

        XCTAssertTrue(driver.startTodaysWorkout())
        let items = driver.currentSession().stationItems
        XCTAssertEqual(items.count, 5, "Friday is a 5-slot giant set")

        for (index, expectedHomeID) in homeIDsInSlotOrder.enumerated() {
            let item = try XCTUnwrap(items[safe: index], "Friday slot \(index) missing")
            XCTAssertTrue(
                item.swapPool.contains(expectedHomeID),
                "Friday slot \(index) (\(item.exerciseID ?? "")) should offer \(expectedHomeID) as a swap option"
            )
        }
    }

    /// Swapping every Friday slot to its home substitute and finishing
    /// the day normally must persist the home exercises, not the gym
    /// ones the day started with — each home exercise gets its own
    /// logbook entry (a distinct `exerciseID`), never folded into the
    /// gym exercise's history.
    @MainActor
    func testSwappingAllFridaySlotsToHomeSubstitutesPersistsThroughToHistory() throws {
        let friday = date(year: 2026, month: 1, day: 9)
        let driver = ScenarioDriver(anchorDate: friday, calendar: utcCalendar)

        XCTAssertTrue(driver.startTodaysWorkout())
        let originalExerciseIDs = driver.currentSession().stationItems.compactMap(\.exerciseID)

        for (index, homeID) in homeIDsInSlotOrder.enumerated() {
            driver.swapExercise(slot: index, to: homeID)
        }

        let afterSwap = driver.currentSession().stationItems.compactMap(\.exerciseID)
        XCTAssertEqual(afterSwap, homeIDsInSlotOrder, "every slot should now be running its home substitute")

        driveCurrentWorkoutToCompletion(driver)
        XCTAssertTrue(driver.endSession())

        let loggedSets = driver.fetchLoggedSets()
        for homeID in homeIDsInSlotOrder {
            XCTAssertTrue(loggedSets.contains { $0.exerciseID == homeID }, "\(homeID) should have its own logged history")
        }
        for originalID in originalExerciseIDs {
            XCTAssertFalse(loggedSets.contains { $0.exerciseID == originalID }, "the pre-swap gym exercise \(originalID) should never have been logged this session")
        }
    }

    // MARK: - Planning the day at Home

    private let home = Gym(id: Gym.homeID, name: "Home", equipment: [.kettlebell, .plate, .rings])

    private func plan(_ blueprint: DayPlan, day: Int) -> SessionPlan {
        let date = date(year: 2026, month: 1, day: day)
        return blueprint.plan(at: ProgramClock(anchorDate: date).position(on: date, calendar: utcCalendar))
    }

    /// Choosing Home moves every slot the gym cannot do to its home
    /// substitute, the same end state as swapping all five by hand.
    @MainActor
    func testAFinishedSessionRecordsTheGymItRanAt() throws {
        let driver = ScenarioDriver(anchorDate: date(year: 2026, month: 1, day: 9), calendar: utcCalendar)
        driver.gyms.save(home)
        let atHome = plan(ProgramBlueprints.friday, day: 9).adapted(to: home)

        XCTAssertTrue(driver.engine.start(plan: atHome))
        XCTAssertEqual(driver.engine.activeSession?.gymID, Gym.homeID)
    }

    func testChoosingHomeSwapsEveryFridaySlotToItsHomeSubstitute() throws {
        let plan = plan(ProgramBlueprints.friday, day: 9)
        XCTAssertEqual(plan.slotsNotPossible(at: home).count, 5)

        let atHome = plan.adapted(to: home)
        XCTAssertEqual(atHome.stationLineup.map(\.exerciseID), homeIDsInSlotOrder)
        XCTAssertEqual(atHome.gymID, Gym.homeID)
        XCTAssertTrue(atHome.slotsNotPossible(at: home).isEmpty)
        XCTAssertNotEqual(plan.stationLineup.map(\.exerciseID), homeIDsInSlotOrder, "the program's own plan is untouched")
    }

    /// A slot with nothing that can be done there keeps its pick, and says
    /// so.
    func testASlotWithNoPossibleOptionKeepsItsPick() {
        let nothing = Gym(id: "bare", name: "Bare room")
        let plan = plan(ProgramBlueprints.monday, day: 5)
        let adapted = plan.adapted(to: nothing)
        let stuck = adapted.slotsNotPossible(at: nothing)
        XCTAssertFalse(stuck.isEmpty)
        for item in stuck {
            XCTAssertEqual(item.exerciseID, plan.stationLineup.first { $0.slotID == item.slotID }?.exerciseID)
        }
    }

    func testAFullGymChangesNothing() {
        let plan = plan(ProgramBlueprints.friday, day: 9)
        XCTAssertEqual(plan.adapted(to: .standard).items, plan.items)
    }

    /// `hasConfigurableChoices` gates the "Configure" button everywhere
    /// it appears. Every giant-set (strength) day reports configurable —
    /// it always has either multi-option slots or between-round content
    /// tempo exercises to view/adjust — while a slot-less mobility day
    /// has nothing to configure.
    func testHasConfigurableChoicesReflectsWhetherTheDayHasAnythingToConfigure() throws {
        let friday = date(year: 2026, month: 1, day: 9)
        let fridayPosition = ProgramClock(anchorDate: friday).position(on: friday, calendar: utcCalendar)
        let fridayPlan = ProgramBlueprints.friday.plan(at: fridayPosition)
        XCTAssertTrue(fridayPlan.hasConfigurableChoices, "a giant-set day with per-slot options has something to configure")

        let tuesday = date(year: 2026, month: 1, day: 6)
        let tuesdayPosition = ProgramClock(anchorDate: tuesday).position(on: tuesday, calendar: utcCalendar)
        let tuesdayPlan = ProgramBlueprints.tuesday.plan(at: tuesdayPosition)
        XCTAssertTrue(tuesdayPlan.stationLineup.isEmpty || tuesdayPlan.roundStyle == .circuit, "a mobility day has no giant-set stations")
        XCTAssertFalse(tuesdayPlan.hasConfigurableChoices, "single-variant drills leave nothing to configure")
    }
}
