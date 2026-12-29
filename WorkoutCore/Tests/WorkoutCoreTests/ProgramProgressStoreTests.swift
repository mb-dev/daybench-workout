import XCTest
@testable import WorkoutCore

/// Each test builds its own `ProgramProgressStore` over an isolated
/// `InMemoryProgramProgressBacking` — no real `UserDefaults` touched, no
/// teardown needed, and no risk of cross-test interference.
final class ProgramProgressStoreTests: XCTestCase {
    private func store() -> ProgramProgressStore {
        ProgramProgressStore(backing: InMemoryProgramProgressBacking())
    }

    private var utcCalendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }

    func testRotationOffsetDefaultsToZeroAndIncrementsPersist() {
        let store = store()
        XCTAssertEqual(store.rotationOffset(for: "mon-a1"), 0)

        store.incrementRotationOffset(for: "mon-a1")
        store.incrementRotationOffset(for: "mon-a1")
        store.incrementRotationOffset(for: "wed-a4")

        XCTAssertEqual(store.rotationOffset(for: "mon-a1"), 2)
        XCTAssertEqual(store.rotationOffset(for: "wed-a4"), 1)
        XCTAssertEqual(store.rotationOffset(for: "fri-a1"), 0)
    }

    func testLegacyReductionStateIsIgnoredWithoutLosingProgramSettings() throws {
        let suite = "ProgramProgressLegacyStateTests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let planID = "practice-week"
        let legacy = Data("""
        {"practice-week":{"rotationOffsets":{"mon-a1":2},
        "lastReEntryPromptDate":100,"reEntryLoadFactor":0.85,"reEntryAbsoluteWave":0}}
        """.utf8)
        defaults.set(legacy, forKey: "programStateByPlan.v1")
        let backing = UserDefaultsProgramProgressBacking(defaults: defaults)
        let anchor = Date(timeIntervalSince1970: 1_767_571_200)
        backing.saveStartDates([planID: anchor])
        backing.saveActivePlanID(planID)
        let store = ProgramProgressStore(backing: backing)

        XCTAssertEqual(store.rotationOffset(for: "mon-a1"), 2)
        XCTAssertEqual(store.startDate(for: planID), anchor)
        store.incrementRotationOffset(for: "mon-a1")

        let reopened = ProgramProgressStore(backing: UserDefaultsProgramProgressBacking(defaults: defaults))
        XCTAssertEqual(reopened.rotationOffset(for: "mon-a1"), 3)
        XCTAssertEqual(reopened.startDate(for: planID), anchor)
        let saved = try XCTUnwrap(defaults.data(forKey: "programStateByPlan.v1"))
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: saved) as? [String: [String: Any]])
        XCTAssertEqual(Set(try XCTUnwrap(json[planID]).keys), ["rotationOffsets"])
    }

    /// Two independent stores over independent in-memory backings never
    /// see each other's mutations — the isolation `ScenarioDriver` and
    /// `ProgramLibraryTests` both depend on to run without touching real
    /// `UserDefaults` or interfering with each other.
    func testIndependentStoresAreFullyIsolated() {
        let storeA = store()
        let storeB = store()

        storeA.incrementRotationOffset(for: "mon-a1")

        XCTAssertEqual(storeA.rotationOffset(for: "mon-a1"), 1)
        XCTAssertEqual(storeB.rotationOffset(for: "mon-a1"), 0)
    }

    func testFreshStoreLeavesActivePlanNil() {
        XCTAssertNil(store().activePlanID)
    }

    func testTwoProgramsKeepIsolatedStateAndOverrides() {
        let store = store()
        store.activePlanID = "practice-week"
        store.incrementRotationOffset(for: "mon-a1")
        store.activePlanID = "bodybuilding-starter"
        XCTAssertEqual(store.rotationOffsets, [:], "the second program must not inherit the first's offsets")
        store.incrementRotationOffset(for: "bb1")
        store.activePlanID = "practice-week"
        XCTAssertEqual(store.rotationOffsets, ["mon-a1": 1], "switching back finds the first program's state intact")

        let activePlan = ActivePlanBox("practice-week")
        let overrides = WorkoutOccurrenceOverrideStore(
            backing: InMemoryWorkoutOccurrenceOverrideBacking(),
            clock: SystemClock(),
            planIDProvider: { activePlan.value }
        )
        let today = Date()
        overrides.save(WorkoutOccurrenceOverride(slotSelections: ["mon-a1": "goblet-squat"]), for: today)
        activePlan.value = "bodybuilding-starter"
        XCTAssertNil(overrides.occurrence(for: today), "an override belongs to the plan that saved it")
        activePlan.value = "practice-week"
        XCTAssertEqual(overrides.occurrence(for: today)?.slotSelections["mon-a1"], "goblet-squat")
    }

    /// A `ManualClock` drives the store's "now" default when no explicit
    /// date is passed — the mechanism `ScenarioDriver.advance(days:)`
    /// relies on to move start-date bookkeeping forward without
    /// any wall-clock time passing.
    func testManualClockDrivesStartDateDefaultWhenNoReferenceDateGiven() {
        let clock = ManualClock(now: utcCalendar.date(from: DateComponents(year: 2026, month: 3, day: 1))!)
        let store = ProgramProgressStore(backing: InMemoryProgramProgressBacking(), clock: clock)

        let firstRead = store.startDate(for: "plan")
        XCTAssertEqual(firstRead, Calendar.current.startOfDay(for: clock.now()))

        clock.advance(by: 86_400 * 30)
        // Already recorded — advancing the clock afterward must not move
        // an already-persisted start date.
        XCTAssertEqual(store.startDate(for: "plan"), firstRead)
    }

    func testSetStartDatePreservesExplicitAnchorDate() {
        let store = store()
        let anchor = utcCalendar.date(from: DateComponents(year: 2026, month: 1, day: 5))!

        store.setStartDate(anchor, for: "plan")

        XCTAssertEqual(store.startDate(for: "plan"), anchor)
    }

    func testGitHubAccountNameIsRememberedAndForgotten() {
        let suite = "GitHubLogin-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        AthleteProfileStore(defaults: defaults).save(githubLogin: " octo-cat ")
        XCTAssertEqual(AthleteProfileStore(defaults: defaults).githubLogin, "octo-cat")
        AthleteProfileStore(defaults: defaults).save(githubLogin: nil)
        XCTAssertNil(AthleteProfileStore(defaults: defaults).githubLogin)
    }
}

/// Mutable active-plan holder a @Sendable provider can capture.
private final class ActivePlanBox: @unchecked Sendable {
    var value: String
    init(_ value: String) { self.value = value }
}
