import XCTest
@testable import WorkoutCore

/// `ProgramEventsTimeline` — the Program tab's "Changes ahead" merged
/// event list. The critical invariant carried over from
/// `RotationTimelineTests`: a rotation event's diff can never disagree
/// with what `DayBlueprint.resolve` actually serves once that wave
/// arrives.
final class ProgramEventsTimelineTests: XCTestCase {
    private var utcCalendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        calendar.firstWeekday = 2
        return calendar
    }

    private func date(year: Int, month: Int, day: Int) -> Date {
        utcCalendar.date(from: DateComponents(year: year, month: month, day: day, hour: 12))!
    }

    func testEventListFindsExactlyOneTestWeekAndTwoDeloadsInOneMacrocycle() {
        let anchor = date(year: 2026, month: 1, day: 5) // Monday, week 1 of macrocycle 1
        let events = ProgramEventsTimeline.upcomingEvents(from: anchor, anchorDate: anchor, horizonWeeks: 12, calendar: utcCalendar)

        let testWeeks = events.filter { if case .testWeek = $0.kind { return true }; return false }
        let deloads = events.filter { if case .deload = $0.kind { return true }; return false }

        XCTAssertEqual(testWeeks.count, 1, "week 12 is the only test week in a 12-week macrocycle")
        // Week 6 is a deload; week 12 is deload-and-test simultaneously,
        // and the test-week classification takes priority (no redundant
        // same-day deload event).
        XCTAssertEqual(deloads.count, 1, "week 6 deloads; week 12 renders as test, not test+deload")
    }

    func testAProgramWithItsOwnCycleGetsNoOneElsesTestWeek() {
        let anchor = date(year: 2026, month: 1, day: 5)
        func events(_ structure: PeriodizationStructure) -> [ProgramTimelineEvent] {
            ProgramEventsTimeline.upcomingEvents(
                from: anchor, anchorDate: anchor, structure: structure, horizonWeeks: 16, calendar: utcCalendar
            ).filter { if case .rotation = $0.kind { return false }; return true }
        }
        XCTAssertTrue(events(PeriodizationStructure(weeksPerWave: 4, wavesPerCycle: 1)).isEmpty)
        XCTAssertEqual(
            events(PeriodizationStructure(weeksPerWave: 4, wavesPerCycle: 1, deloadWeeks: [4])).map(\.date).count, 4
        )
    }

    func testRotationEventDiffMatchesWhatResolveActuallyServesForBothWaves() throws {
        let anchor = date(year: 2026, month: 1, day: 5) // Monday, wave 1 week 1
        let events = ProgramEventsTimeline.upcomingEvents(from: anchor, anchorDate: anchor, horizonWeeks: 12, calendar: utcCalendar)

        guard let rotationEvent = events.first(where: { if case .rotation = $0.kind { return true }; return false }) else {
            return XCTFail("expected at least one rotation event in a 12-week horizon (wave 2 starts at week 4)")
        }
        guard case .rotation(let diffs) = rotationEvent.kind else { return XCTFail("expected rotation kind") }

        let squatDiff = try XCTUnwrap(diffs.first { $0.rotationID == "mon-a1" })

        let clock = ProgramClock(anchorDate: anchor)
        let atEventDate = clock.position(on: rotationEvent.date, calendar: utcCalendar)
        let oneWeekBefore = utcCalendar.date(byAdding: .day, value: -7, to: rotationEvent.date)!
        let beforeEventDate = clock.position(on: oneWeekBefore, calendar: utcCalendar)

        let resolvedAtEvent = ProgramBlueprints.monday.plan(at: atEventDate).stationLineup.first?.exerciseName
        let resolvedBeforeEvent = ProgramBlueprints.monday.plan(at: beforeEventDate).stationLineup.first?.exerciseName

        XCTAssertEqual(squatDiff.toName, resolvedAtEvent, "the diff's 'to' must match what Monday actually resolves to once the rotation lands")
        XCTAssertEqual(squatDiff.fromName, resolvedBeforeEvent, "the diff's 'from' must match what Monday resolved to the week before")
    }

    func testRotationDiffsCoverAllSevenTrackedRotations() {
        let position = ProgramClock.Position(
            macrocycle: 1, wave: 2, weekInWave: 1, weekInCycle: 4, absoluteWave: 1,
            isTestWeek: false, isMobilityDeloadWeek: false
        )
        let diffs = ProgramEventsTimeline.rotationDiffs(at: position)
        XCTAssertEqual(diffs.map(\.rotationID).sorted(), [
            "fri-a1", "mon-a1", "sat-m4", "thu-m4", "tue-m4", "wed-a1", "wed-a4",
        ])
    }

    func testEventsAreSortedChronologically() {
        let anchor = date(year: 2026, month: 1, day: 5)
        let events = ProgramEventsTimeline.upcomingEvents(from: anchor, anchorDate: anchor, horizonWeeks: 12, calendar: utcCalendar)
        XCTAssertEqual(events.map(\.date), events.map(\.date).sorted())
    }

    // MARK: - Non-Monday anchor

    /// Program weeks are calendar weeks. For a non-Monday anchor,
    /// upcoming events must land on Monday-start week boundaries, not
    /// every 7 days from the literal anchor date.
    func testEventDatesLandOnCalendarWeekBoundariesForANonMondayAnchor() {
        let anchor = date(year: 2026, month: 7, day: 3) // Friday
        let clock = ProgramClock(anchorDate: anchor)
        let events = ProgramEventsTimeline.upcomingEvents(from: anchor, anchorDate: anchor, horizonWeeks: 16, calendar: utcCalendar)

        XCTAssertFalse(events.isEmpty, "sanity check — a 16-week horizon must find at least the wave-2 rotation")

        for event in events {
            // Every event date must itself be a "week start" in
            // `ProgramClock`'s own grid: weekInWave/weekInCycle at that
            // exact date, and one week earlier, must differ (i.e. this
            // date really is a boundary, not some date the old
            // calendar-Monday walk drifted onto mid-week).
            let atDate = clock.position(on: event.date, calendar: utcCalendar)
            let oneWeekBefore = utcCalendar.date(byAdding: .day, value: -7, to: event.date)!
            let beforeDate = clock.position(on: oneWeekBefore, calendar: utcCalendar)
            XCTAssertNotEqual(atDate.weekInCycle, beforeDate.weekInCycle, "\(event.id) at \(event.date) must be a real week boundary in ProgramClock's own grid")

            let anchorWeekStart = anchor.mondayWeekStart(using: utcCalendar)
            let daysSinceAnchorWeek = utcCalendar.dateComponents([.day], from: anchorWeekStart, to: event.date).day ?? -1
            XCTAssertEqual(daysSinceAnchorWeek % 7, 0, "\(event.id) at \(event.date) must land on a Monday-start week boundary")
        }
    }

    /// The first rotation event a non-Monday-anchored plan produces lands
    /// exactly 3 calendar weeks (one wave) after the anchor's Monday-start
    /// week, and its
    /// resolved wave number (from `ProgramClock.position(on: event.date)`)
    /// must be the INCOMING wave (2), never the outgoing one (1) — the
    /// exact defect the owner found from the Program tab screenshot
    /// ("New exercises — Wave 1" mislabeling what was actually wave 2's
    /// rotation, dated two weeks early).
    func testFirstRotationEventIsDatedOneWaveOutAndLabeledWithTheIncomingWave() throws {
        let anchor = date(year: 2026, month: 7, day: 3) // Friday
        let clock = ProgramClock(anchorDate: anchor)
        let events = ProgramEventsTimeline.upcomingEvents(from: anchor, anchorDate: anchor, horizonWeeks: 16, calendar: utcCalendar)

        let firstRotation = try XCTUnwrap(events.first { if case .rotation = $0.kind { return true }; return false })

        let expectedDate = utcCalendar.date(
            byAdding: .day,
            value: PeriodizationStructure.classic.weeksPerWave * 7,
            to: anchor.mondayWeekStart(using: utcCalendar)
        )!
        XCTAssertEqual(
            utcCalendar.dateComponents([.year, .month, .day], from: firstRotation.date),
            utcCalendar.dateComponents([.year, .month, .day], from: expectedDate),
            "the first rotation must land exactly one wave (3 calendar weeks) after the anchor week"
        )

        let labeledWave = clock.position(on: firstRotation.date, calendar: utcCalendar).wave
        XCTAssertEqual(labeledWave, 2, "the first rotation brings wave 2's exercises — it must be labeled wave 2, never wave 1 (the outgoing wave)")
    }

    /// Every rotation event in a longer horizon must be labeled with the
    /// wave that's actually ARRIVING at that date, not the one ending —
    /// checked generically (not just the first event) against
    /// `ProgramClock.position` for several different non-Monday anchors,
    /// so this can't coincidentally pass only for one weekday.
    func testEveryRotationEventIsLabeledWithItsOwnIncomingWaveAcrossSeveralNonMondayAnchors() {
        let anchorWeekdays: [(month: Int, day: Int)] = [
            (7, 1),  // Wednesday
            (7, 3),  // Friday
            (7, 4),  // Saturday
            (7, 5),  // Sunday
        ]
        for weekday in anchorWeekdays {
            let anchor = date(year: 2026, month: weekday.month, day: weekday.day)
            let clock = ProgramClock(anchorDate: anchor)
            let events = ProgramEventsTimeline.upcomingEvents(from: anchor, anchorDate: anchor, horizonWeeks: 16, calendar: utcCalendar)
            let rotations = events.filter { if case .rotation = $0.kind { return true }; return false }

            XCTAssertFalse(rotations.isEmpty, "anchor \(weekday) should still find rotations in a 16-week horizon")
            for rotation in rotations {
                let atEventDate = clock.position(on: rotation.date, calendar: utcCalendar)
                let oneWeekBefore = utcCalendar.date(byAdding: .day, value: -7, to: rotation.date)!
                let beforeEventDate = clock.position(on: oneWeekBefore, calendar: utcCalendar)
                XCTAssertEqual(atEventDate.weekInWave, 1, "anchor \(weekday): \(rotation.id) must land on the incoming wave's first week")
                XCTAssertNotEqual(atEventDate.wave, beforeEventDate.wave, "anchor \(weekday): \(rotation.id) must actually be a wave boundary")
            }
        }
    }
}
