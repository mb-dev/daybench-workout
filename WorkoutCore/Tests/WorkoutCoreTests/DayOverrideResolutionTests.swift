import XCTest
@testable import WorkoutCore

/// `ProgramLibrary.plan(on:)` composes the rotation engine's resolution
/// with any `WorkoutOccurrenceOverride` saved for that calendar day.
/// to exactly one dated occurrence, and a selection the rotation has since
/// outrun expires silently instead of corrupting the day.
final class WorkoutOccurrenceOverrideResolutionTests: XCTestCase {
    private var utcCalendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }

    private func date(year: Int, month: Int, day: Int) -> Date {
        utcCalendar.date(from: DateComponents(year: year, month: month, day: day))!
    }

    /// Monday, wave 1 week 1 — the same anchor `RouteResolutionTests`
    /// pins, so wave math here matches the positions proven there.
    private var anchor: Date { date(year: 2026, month: 1, day: 5) }

    private func isolatedProgramStore() -> ProgramProgressStore {
        let store = ProgramProgressStore(backing: InMemoryProgramProgressBacking())
        store.setStartDate(anchor, for: ProgramLibrary.planID)
        return store
    }

    /// Pinned to the anchor so fixture dates are always "upcoming" —
    /// a wall-clock store would prune every 2026-01 save as past.
    private func isolatedOverrideStore() -> WorkoutOccurrenceOverrideStore {
        WorkoutOccurrenceOverrideStore(
            backing: InMemoryWorkoutOccurrenceOverrideBacking(),
            clock: ManualClock(now: anchor),
            calendar: utcCalendar
        )
    }

    private func resolve(
        on day: Date,
        program: ProgramProgressStore,
        overrides: WorkoutOccurrenceOverrideStore
    ) -> SessionPlan {
        ProgramLibrary.plan(on: day, calendar: utcCalendar, store: program, overrides: overrides)
    }

    private func exerciseID(forPattern patternID: String, in plan: SessionPlan) -> String? {
        plan.stationLineup.first { item in
            item.exerciseID.flatMap { Catalog.exercise(id: $0)?.patternID } == patternID
        }?.exerciseID
    }

    private func exerciseID(slot: String, in plan: SessionPlan) -> String? {
        plan.stationLineup.first { $0.slotID == slot }?.exerciseID
    }

    func testOverrideAppliesToItsOwnDateOnly() {
        let program = isolatedProgramStore()
        let overrides = isolatedOverrideStore()
        let nextMonday = date(year: 2026, month: 1, day: 12)

        overrides.save(WorkoutOccurrenceOverride(slotSelections: ["mon-a2": "cable-chest-press"]), for: nextMonday)

        XCTAssertEqual(
            exerciseID(slot: "mon-a2", in: resolve(on: nextMonday, program: program, overrides: overrides)),
            "cable-chest-press"
        )
        XCTAssertEqual(
            exerciseID(slot: "mon-a2", in: resolve(on: anchor, program: program, overrides: overrides)),
            "bb-incline-barbell-press",
            "an override for one Monday must not leak into another Monday's resolution"
        )
    }

    func testSelectionTheRotationOutranExpiresSilently() {
        let program = isolatedProgramStore()
        let overrides = isolatedOverrideStore()
        let friday = date(year: 2026, month: 1, day: 9)

        overrides.save(WorkoutOccurrenceOverride(slotSelections: ["fri-a1": "exercise-no-longer-offered"]), for: friday)

        let plain = ProgramLibrary.plan(on: friday, calendar: utcCalendar, store: program, overrides: isolatedOverrideStore())
        let resolved = resolve(on: friday, program: program, overrides: overrides)
        XCTAssertEqual(
            resolved.stationLineup.map(\.exerciseID),
            plain.stationLineup.map(\.exerciseID),
            "a selection naming an exercise outside the slot's pool must leave the day exactly as the rotation resolved it"
        )
    }

    /// Monday's carry/core pool spans several pattern ids. A selection
    /// saved while the slot's pick was a brace must still land after
    /// early-rotate accepts move the pick across that boundary — the
    /// pattern key names the slot's pool, not whichever exercise currently
    /// fronts it.
    func testSelectionSurvivesEarlyRotateAcrossThePoolsPatternBoundary() {
        let program = isolatedProgramStore()
        let overrides = isolatedOverrideStore()
        let nextMonday = date(year: 2026, month: 1, day: 12)

        let atSaveTime = resolve(on: nextMonday, program: program, overrides: overrides)
        XCTAssertEqual(exerciseID(slot: "mon-a5", in: atSaveTime), "bb-plank")
        overrides.save(WorkoutOccurrenceOverride(slotSelections: ["mon-a5": "suitcase-hold-carry"]), for: nextMonday)

        program.incrementRotationOffset(for: "mon-a5")
        program.incrementRotationOffset(for: "mon-a5")
        let plain = ProgramLibrary.plan(on: nextMonday, calendar: utcCalendar, store: program, overrides: isolatedOverrideStore())
        XCTAssertEqual(
            exerciseID(slot: "mon-a5", in: plain),
            "bb-cable-crunch",
            "fixture: two accepted early-rotates must front the crunch, whose pattern differs from the brace's"
        )

        let configured = resolve(on: nextMonday, program: program, overrides: overrides)
        let carry = configured.stationLineup.first { $0.slotID == "mon-a5" }
        XCTAssertEqual(carry?.exerciseID, "suitcase-hold-carry")
        guard case .effort(let reps, let note) = carry?.prescription else {
            return XCTFail("the configured carry should have an effort prescription")
        }
        XCTAssertEqual(reps, 20...35)
        XCTAssertEqual(note, "seconds")
    }

    // MARK: - Capture (the configure screen's save path)

    /// What `WorkoutOccurrenceOverride(capturing:against:)` stores and what
    /// `plan(on:)` later serves must be the same day: planning
    /// the date at another gym (persisted as plain selections and the gym) plus a manual pick on one slot, saved, resolves back
    /// to exactly the assembled picker state.
    func testCapturedPickerStateRoundTripsThroughResolution() throws {
        let program = isolatedProgramStore()
        let overrides = isolatedOverrideStore()
        let friday = date(year: 2026, month: 1, day: 9)
        let baseline = ProgramLibrary.rotationPlan(on: friday, calendar: utcCalendar, store: program)

        let home = Gym(id: Gym.homeID, name: "Home", equipment: [.kettlebell, .plate, .rings])
        var configured = baseline.adapted(to: home)
        let pushSlot = try XCTUnwrap(configured.stationLineup.first { item in
            item.exerciseID.flatMap { Catalog.exercise(id: $0)?.patternID } == "vertical-push"
        }?.slotID)
        configured = configured.selecting(exerciseID: "single-arm-dumbbell-press", forSlot: pushSlot)

        overrides.save(WorkoutOccurrenceOverride(capturing: configured, against: baseline), for: friday)

        XCTAssertEqual(
            resolve(on: friday, program: program, overrides: overrides).stationLineup.map(\.exerciseID),
            configured.stationLineup.map(\.exerciseID)
        )
        XCTAssertEqual(resolve(on: friday, program: program, overrides: overrides).gymID, Gym.homeID)
    }

    func testAnUntouchedPickerCapturesAsEmpty() {
        let program = isolatedProgramStore()
        let friday = date(year: 2026, month: 1, day: 9)
        let baseline = ProgramLibrary.rotationPlan(on: friday, calendar: utcCalendar, store: program)

        XCTAssertTrue(WorkoutOccurrenceOverride(capturing: baseline, against: baseline).isEmpty)
    }

    func testUpcomingOccurrencesResolveThroughTheSameOverride() throws {
        let program = isolatedProgramStore()
        let overrides = isolatedOverrideStore()
        let friday = date(year: 2026, month: 1, day: 9)

        overrides.save(WorkoutOccurrenceOverride(slotSelections: ["fri-a2": "single-arm-dumbbell-press"]), for: friday)
        let occurrences = ProgramLibrary.upcomingScheduledWorkouts(
            referenceDate: anchor,
            count: 7,
            calendar: utcCalendar,
            store: program,
            overrides: overrides
        )

        let fridayOccurrence = try XCTUnwrap(occurrences.first { utcCalendar.isDate($0.date, inSameDayAs: friday) })
        XCTAssertEqual(
            exerciseID(forPattern: "vertical-push", in: fridayOccurrence.plan),
            "single-arm-dumbbell-press"
        )
        let mondayOccurrence = try XCTUnwrap(occurrences.first { utcCalendar.isDate($0.date, inSameDayAs: anchor) })
        XCTAssertEqual(
            exerciseID(slot: "mon-a2", in: mondayOccurrence.plan),
            "bb-incline-barbell-press",
            "occurrences without an override must resolve untouched"
        )
    }
}
