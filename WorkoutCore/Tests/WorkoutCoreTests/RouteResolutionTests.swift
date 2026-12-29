import XCTest
@testable import WorkoutCore

/// A pushed route's `workoutID` is only ever a blueprint id (`.monday`,
/// `.tuesday`, ...), never a bare identifier that resolves to nothing.
/// `ProgramLibrary.resolvedPlan` must find every blueprint at any program
/// position a route can be pushed from, so a pushed card can never land
/// on a screen with nothing to show.
final class RouteResolutionTests: XCTestCase {
    private var utcCalendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }

    private func date(year: Int, month: Int, day: Int) -> Date {
        utcCalendar.date(from: DateComponents(year: year, month: month, day: day))!
    }

    private func isolatedStore(anchor: Date) -> ProgramProgressStore {
        let store = ProgramProgressStore(backing: InMemoryProgramProgressBacking())
        store.setStartDate(anchor, for: ProgramLibrary.planID)
        return store
    }

    /// Every blueprint id resolves at week 1 (the anchor date itself), a
    /// later wave (day 21 — the same boundary `ProgramLibraryTests` uses to
    /// prove a wave actually changes the served variant), and after an
    /// accepted early-rotate offset — the three program positions a Today
    /// card, a week-list row, and a post-accept push can each land on.
    func testEveryBlueprintResolvesAtWeekOneALaterWaveAndAfterARotationOffset() {
        let anchor = date(year: 2026, month: 1, day: 5) // Monday, wave 1 week 1
        let laterWave = utcCalendar.date(byAdding: .day, value: 21, to: anchor)!

        let weekOneStore = isolatedStore(anchor: anchor)
        let laterWaveStore = isolatedStore(anchor: anchor)
        let postRotationStore = isolatedStore(anchor: anchor)
        postRotationStore.incrementRotationOffset(for: "mon-a1")

        for blueprint in ProgramBlueprints.all {
            XCTAssertNotNil(
                ProgramLibrary.resolvedPlan(id: blueprint.id, referenceDate: anchor, store: weekOneStore),
                "\(blueprint.id) must resolve at week 1"
            )
            XCTAssertNotNil(
                ProgramLibrary.resolvedPlan(id: blueprint.id, referenceDate: laterWave, store: laterWaveStore),
                "\(blueprint.id) must resolve after crossing a wave boundary"
            )
            XCTAssertNotNil(
                ProgramLibrary.resolvedPlan(id: blueprint.id, referenceDate: anchor, store: postRotationStore),
                "\(blueprint.id) must resolve after an accepted early-rotate offset"
            )
        }
    }

    /// An id that isn't a blueprint (typo, stale route from a deleted
    /// session) must resolve to nil, not a crash or a silently wrong
    /// workout.
    func testAnUnknownIDResolvesToNilRatherThanFallingBackToTheWrongWorkout() {
        let store = isolatedStore(anchor: date(year: 2026, month: 1, day: 5))
        XCTAssertNil(ProgramLibrary.resolvedPlan(id: "not-a-real-id", referenceDate: date(year: 2026, month: 1, day: 5), store: store))
    }

    /// `nextOccurrence(of:onOrAfter:)` is how an id-reached detail
    /// screen dates its "configure this day" push: a same-day id
    /// resolves to the reference day itself, another day's id to the
    /// first future occurrence, and a non-plan id to nil (no dated
    /// occurrence exists to configure).
    func testNextOccurrenceDatesAWeekdayIDFromAReferenceDay() {
        let monday = date(year: 2026, month: 1, day: 5)
        XCTAssertEqual(ProgramLibrary.nextOccurrence(of: "monday", onOrAfter: monday, calendar: utcCalendar), monday)
        XCTAssertEqual(
            ProgramLibrary.nextOccurrence(of: "friday", onOrAfter: monday, calendar: utcCalendar),
            date(year: 2026, month: 1, day: 9)
        )
        XCTAssertNil(ProgramLibrary.nextOccurrence(of: "not-a-day", onOrAfter: monday, calendar: utcCalendar))
    }
}
