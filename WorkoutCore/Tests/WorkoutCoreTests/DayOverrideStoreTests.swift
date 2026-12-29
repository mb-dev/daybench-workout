import XCTest
@testable import WorkoutCore

final class WorkoutOccurrenceOverrideStoreTests: XCTestCase {
    private let calendar = Calendar.mondayFirst
    private var clock: ManualClock!
    private var store: WorkoutOccurrenceOverrideStore!

    override func setUpWithError() throws {
        clock = ManualClock(now: Date(timeIntervalSince1970: 1_700_000_000))
        store = WorkoutOccurrenceOverrideStore(
            backing: InMemoryWorkoutOccurrenceOverrideBacking(),
            clock: clock,
            calendar: calendar
        )
    }

    private func day(_ offset: Int) -> Date {
        calendar.date(byAdding: .day, value: offset, to: clock.now())!
    }

    func testSaveAndLoadRoundTripsByCalendarDay() {
        let friday = day(3)
        store.save(WorkoutOccurrenceOverride(slotSelections: ["fri-a1": "kb-romanian-deadlift"]), for: friday)

        // Any time-of-day on the same calendar day resolves the same override.
        let sameDayLater = calendar.date(byAdding: .hour, value: 5, to: friday)!
        XCTAssertEqual(store.occurrence(for: sameDayLater)?.slotSelections["fri-a1"], "kb-romanian-deadlift")
        XCTAssertNil(store.occurrence(for: day(4)))
    }

    func testEmptyOverrideSaveClears() {
        let d = day(2)
        store.save(WorkoutOccurrenceOverride(slotSelections: ["x": "y"]), for: d)
        store.save(WorkoutOccurrenceOverride(), for: d)
        XCTAssertNil(store.occurrence(for: d))
    }

    func testPastDatesExpireSilentlyOncePassed() {
        let today = clock.now()
        let tomorrow = day(1)
        store.save(WorkoutOccurrenceOverride(slotSelections: ["a": "b"]), for: tomorrow)
        store.save(WorkoutOccurrenceOverride(slotSelections: ["c": "d"]), for: today)
        XCTAssertNotNil(store.occurrence(for: today))
        XCTAssertNotNil(store.occurrence(for: tomorrow))

        // Today's own override survives until its day ends; once a day
        // has passed, its unconsumed plan reads as nothing at all.
        clock.advance(by: 86_400)
        XCTAssertNil(store.occurrence(for: today))
        XCTAssertNotNil(store.occurrence(for: tomorrow))

        clock.advance(by: 86_400)
        XCTAssertNil(store.occurrence(for: tomorrow))
    }

    func testClearRemovesOnlyThatDay() {
        store.save(WorkoutOccurrenceOverride(slotSelections: ["a": "b"]), for: day(1))
        store.save(WorkoutOccurrenceOverride(slotSelections: ["a": "b"]), for: day(2))
        store.clear(for: day(1))
        XCTAssertNil(store.occurrence(for: day(1)))
        XCTAssertNotNil(store.occurrence(for: day(2)))
    }

    func testLegacyPatternKeysMigrateOnceToStableSlotIDs() throws {
        let suite = "occurrence-migration-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.removePersistentDomain(forName: suite)
        let legacy: [String: Any] = [
            "strength-conditioning-v1|2026-08-01": [
                "slotSelections": ["horizontal-push": "cable-chest-press"]
            ]
        ]
        defaults.set(try JSONSerialization.data(withJSONObject: legacy), forKey: "dayOverrides.v1")

        let backing = UserDefaultsOccurrenceOverrideBacking(defaults: defaults)

        let migrated = try XCTUnwrap(backing.load()["strength-conditioning-v1|2026-08-01"])
        XCTAssertEqual(migrated.slotSelections["mon-a2"], "cable-chest-press")
        XCTAssertNil(migrated.slotSelections["horizontal-push"])
        XCTAssertNil(defaults.data(forKey: "dayOverrides.v1"))
        XCTAssertNotNil(defaults.data(forKey: "workoutOccurrenceOverrides.v2"))
    }
}
