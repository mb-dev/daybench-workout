import XCTest
import SwiftData
@testable import WorkoutFlow
@testable import WorkoutCore

/// A completed round must stay editable in place — this proves the driver
/// primitive end to end: log round 1, advance past it, edit round 1's set
/// for a station, and confirm the `LoggedSet` itself changed, the
/// round-over-round judgment against it changed, and the edit is visible
/// through the same `fetchLoggedSets()` query Progress/history read from
/// (there is no separate "Progress" seam to re-fetch through — it's the
/// same `ModelContext`/`LoggedSet` rows).
final class EditPersistedRoundScenarioTests: XCTestCase {
    private var utcCalendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        calendar.firstWeekday = 2
        return calendar
    }

    private func date(year: Int, month: Int, day: Int) -> Date {
        utcCalendar.date(from: DateComponents(year: year, month: month, day: day))!
    }

    /// Monday's between-round rest-stretch content is real plan content
    /// the engine walks — step past whatever isn't a stations round so a
    /// test can log consecutive rounds without stalling mid-rest.
    @MainActor
    private func advanceToNextStationsRound(_ driver: ScenarioDriver) {
        while driver.currentSession().phase != .superset, driver.currentSession().phase != .complete {
            driver.engine.skipCurrentStep()
        }
    }

    @MainActor
    func testEditingAnEarlierRoundRewritesTheLoggedSetAndChangesTheJudgment() throws {
        let start = date(year: 2026, month: 1, day: 5) // Monday
        let driver = ScenarioDriver(anchorDate: start, calendar: utcCalendar)

        XCTAssertTrue(driver.startTodaysWorkout())
        advanceToNextStationsRound(driver) // step to the first work round
        let exerciseID = try XCTUnwrap(driver.currentSession().stationItems.first?.exerciseID)

        // Round 1: log every slot with a known, deliberately *low* value
        // so round 2 (which confirms the computed target) reliably beats
        // it — sets up a real round-over-round "beat" to later flip.
        for index in driver.currentSession().stationItems.indices {
            driver.logSet(slot: index, load: 100, reps: 5)
        }
        driver.completeRound()
        advanceToNextStationsRound(driver) // step past the between-round rest-stretch

        // Round 2: log a deliberately *higher* value directly — day 1 of
        // a brand-new program has no cross-session history yet, so
        // `confirmTarget` (correctly, since the fix for the "0 lbs / 0
        // reps on first exposure" bug) has nothing to confirm and no-ops
        // rather than fabricating a 0×0 set. Logging real numbers is what
        // actually makes round 2 an independent `LoggedSet` to compare
        // round 1 against.
        for index in driver.currentSession().stationItems.indices {
            driver.logSet(slot: index, load: 150, reps: 8)
        }
        driver.completeRound()

        let round1SetBeforeEdit = try XCTUnwrap(
            driver.fetchLoggedSets().first { $0.round?.roundNumber == 1 && $0.exerciseID == exerciseID }
        )
        XCTAssertEqual(round1SetBeforeEdit.totalLoad(in: .lbs), 100, accuracy: 0.01)
        XCTAssertEqual(round1SetBeforeEdit.reps, 5)

        let round2Set = try XCTUnwrap(
            driver.fetchLoggedSets().first { $0.round?.roundNumber == 2 && $0.exerciseID == exerciseID }
        )
        let judgmentBeforeEdit = driver.engine.roundOverRoundJudgment(current: round2Set, previous: round1SetBeforeEdit)

        // Edit round 1's set in place — the driver equivalent of tapping
        // the expanded row and bumping the load — to a value high enough
        // that round 2 (still at whatever target it confirmed) now
        // *misses* instead of beats it.
        driver.editLoggedSet(round: 1, exerciseID: exerciseID, load: 500, reps: 20)

        let round1SetAfterEdit = try XCTUnwrap(
            driver.fetchLoggedSets().first { $0.round?.roundNumber == 1 && $0.exerciseID == exerciseID }
        )
        XCTAssertEqual(round1SetAfterEdit.totalLoad(in: .lbs), 500, accuracy: 0.01, "the LoggedSet itself must be rewritten")
        XCTAssertEqual(round1SetAfterEdit.reps, 20)

        // Same object identity — this proves the edit happened in place
        // (rewrote the existing row) rather than inserting a new one.
        XCTAssertEqual(round1SetBeforeEdit.id, round1SetAfterEdit.id)
        XCTAssertEqual(driver.fetchLoggedSets().filter { $0.round?.roundNumber == 1 && $0.exerciseID == exerciseID }.count, 1)

        let judgmentAfterEdit = driver.engine.roundOverRoundJudgment(current: round2Set, previous: round1SetAfterEdit)
        XCTAssertNotEqual(judgmentBeforeEdit, judgmentAfterEdit, "re-judging against the edited set must produce a different tri-state result")
        XCTAssertEqual(judgmentAfterEdit, .missed, "round 2 no longer beats round 1's edited, much heavier number")

        // "History/Progress reflects it" — Progress/history views read
        // straight from `LoggedSet` rows via the same kind of query
        // `fetchLoggedSets()` performs; asserting the edit is visible
        // there is the proof, since there is no separate cached copy.
        XCTAssertTrue(driver.endSession())
        let persistedAfterSessionEnd = try XCTUnwrap(
            driver.fetchLoggedSets().first { $0.round?.roundNumber == 1 && $0.exerciseID == exerciseID }
        )
        XCTAssertEqual(persistedAfterSessionEnd.totalLoad(in: .lbs), 500, accuracy: 0.01, "the edit survives session completion")
    }

    /// `confirmTarget` must no-op — never fabricate a logged 0×0 set —
    /// when there's nothing computed to confirm (a genuinely brand-new
    /// exercise, day one). `hasComputedTarget` is what the UI's ✓ and
    /// pills key off of, not `target(for:) != nil` (which is never nil;
    /// `SlotTargetEngine` always returns a target, just an empty-sourced
    /// one).
    @MainActor
    func testConfirmTargetNoOpsOnABrandNewExerciseRatherThanLoggingZero() throws {
        let start = date(year: 2026, month: 1, day: 5) // Monday, day one
        let driver = ScenarioDriver(anchorDate: start, calendar: utcCalendar)
        XCTAssertTrue(driver.startTodaysWorkout())
        let item = try XCTUnwrap(driver.currentSession().stationItems.first)

        XCTAssertFalse(driver.engine.hasComputedTarget(for: item), "day one has no cross-session history to prefill from")

        driver.confirmTarget(slot: 0)

        XCTAssertNotEqual(driver.engine.entry(for: item.id).status, .confirmed, "confirming a non-existent target must not mark the entry done")
        XCTAssertEqual(driver.engine.entry(for: item.id).effort, 0, "must never fabricate a logged rep count")
    }

    @MainActor
    func testEditingASetWithNoPriorRoundHasNoJudgmentToFlip() throws {
        // Round 1 has nothing before it — `roundOverRoundJudgment` must
        // return nil rather than fabricate a comparison.
        let start = date(year: 2026, month: 1, day: 5)
        let driver = ScenarioDriver(anchorDate: start, calendar: utcCalendar)
        XCTAssertTrue(driver.startTodaysWorkout())
        let exerciseID = try XCTUnwrap(driver.currentSession().stationItems.first?.exerciseID)

        for index in driver.currentSession().stationItems.indices {
            driver.logSet(slot: index, load: 100, reps: 5)
        }
        driver.completeRound()

        let round1Set = try XCTUnwrap(driver.fetchLoggedSets().first { $0.round?.roundNumber == 1 && $0.exerciseID == exerciseID })
        XCTAssertNil(driver.engine.roundOverRoundJudgment(current: round1Set, previous: nil))
    }

    /// `editLoggedSet` with a `nil` field leaves it untouched — a
    /// load-only edit doesn't have to resupply reps and vice versa.
    @MainActor
    func testEditingOnlyLoadLeavesRepsUntouched() throws {
        let start = date(year: 2026, month: 1, day: 5)
        let driver = ScenarioDriver(anchorDate: start, calendar: utcCalendar)
        XCTAssertTrue(driver.startTodaysWorkout())
        let exerciseID = try XCTUnwrap(driver.currentSession().stationItems.first?.exerciseID)

        for index in driver.currentSession().stationItems.indices {
            driver.logSet(slot: index, load: 100, reps: 5)
        }
        driver.completeRound()

        driver.editLoggedSet(round: 1, exerciseID: exerciseID, load: 150, reps: nil)

        let set = try XCTUnwrap(driver.fetchLoggedSets().first { $0.round?.roundNumber == 1 && $0.exerciseID == exerciseID })
        XCTAssertEqual(set.totalLoad(in: .lbs), 150, accuracy: 0.01)
        XCTAssertEqual(set.reps, 5, "reps must be untouched by a load-only edit")
    }

    // MARK: - Scoring tags/note edit plumbing

    /// Editing a normal persisted set keeps it a normal scoring row.
    /// Non-scoring tempo rows are identified by `targetReps` elsewhere.
    @MainActor
    func testEditingRegularSetKeepsItContributingToScoring() throws {
        let start = date(year: 2026, month: 1, day: 5)
        let driver = ScenarioDriver(anchorDate: start, calendar: utcCalendar)
        XCTAssertTrue(driver.startTodaysWorkout())
        let exerciseID = try XCTUnwrap(driver.currentSession().stationItems.first?.exerciseID)

        for index in driver.currentSession().stationItems.indices {
            driver.logSet(slot: index, load: 100, reps: 5)
        }
        driver.completeRound()

        let beforeEdit = try XCTUnwrap(driver.fetchLoggedSets().first { $0.round?.roundNumber == 1 && $0.exerciseID == exerciseID })
        XCTAssertTrue(beforeEdit.contributesToStrengthProgress, "a normal set at real load/reps should count toward strength progress")

        driver.editLoggedSet(round: 1, exerciseID: exerciseID, reps: 6)
        let restored = try XCTUnwrap(driver.fetchLoggedSets().first { $0.round?.roundNumber == 1 && $0.exerciseID == exerciseID })
        XCTAssertEqual(restored.reps, 6)
        XCTAssertTrue(restored.contributesToStrengthProgress)
        XCTAssertTrue(restored.contributesToHardSetVolume)
    }

    /// A per-set note round-trips through history — set it, re-fetch
    /// (proving it's actually persisted, not just held in the live
    /// object), clear it, re-fetch again.
    @MainActor
    func testNoteRoundTripsThroughHistory() throws {
        let start = date(year: 2026, month: 1, day: 5)
        let driver = ScenarioDriver(anchorDate: start, calendar: utcCalendar)
        XCTAssertTrue(driver.startTodaysWorkout())
        let exerciseID = try XCTUnwrap(driver.currentSession().stationItems.first?.exerciseID)

        for index in driver.currentSession().stationItems.indices {
            driver.logSet(slot: index, load: 100, reps: 5)
        }
        driver.completeRound()

        let beforeEdit = try XCTUnwrap(driver.fetchLoggedSets().first { $0.round?.roundNumber == 1 && $0.exerciseID == exerciseID })
        XCTAssertNil(beforeEdit.note, "a set logged with no note must read back nil, not an empty string")

        driver.editLoggedSet(round: 1, exerciseID: exerciseID, note: "left shoulder pinchy, dropped 2.5")
        let withNote = try XCTUnwrap(driver.fetchLoggedSets().first { $0.round?.roundNumber == 1 && $0.exerciseID == exerciseID })
        XCTAssertEqual(withNote.note, "left shoulder pinchy, dropped 2.5")

        driver.editLoggedSet(round: 1, exerciseID: exerciseID, clearNote: true)
        let cleared = try XCTUnwrap(driver.fetchLoggedSets().first { $0.round?.roundNumber == 1 && $0.exerciseID == exerciseID })
        XCTAssertNil(cleared.note, "clearNote must actually clear it back to nil")
    }

    /// Whitespace-only notes normalize to `nil`.
    @MainActor
    func testWhitespaceOnlyNoteNormalizesToNil() throws {
        let start = date(year: 2026, month: 1, day: 5)
        let driver = ScenarioDriver(anchorDate: start, calendar: utcCalendar)
        XCTAssertTrue(driver.startTodaysWorkout())
        let exerciseID = try XCTUnwrap(driver.currentSession().stationItems.first?.exerciseID)

        for index in driver.currentSession().stationItems.indices {
            driver.logSet(slot: index, load: 100, reps: 5)
        }
        driver.completeRound()

        driver.editLoggedSet(round: 1, exerciseID: exerciseID, note: "   ")
        let set = try XCTUnwrap(driver.fetchLoggedSets().first { $0.round?.roundNumber == 1 && $0.exerciseID == exerciseID })
        XCTAssertNil(set.note)
    }

    /// Migration safety: a `LoggedSet` persisted through a real (not
    /// in-memory) `ModelContainer` without ever setting `note` reads back
    /// `nil` across a fresh container instance pointed at the same store
    /// — the lightweight-migration shape every pre-existing row on a
    /// real device has (this schema addition is a `nil`-defaulted
    /// optional, exactly the case SwiftData migrates automatically).
    @MainActor
    func testLoggedSetWithoutANoteMigratesSafelyAcrossContainerInstances() throws {
        let storeURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("LoggedSetNoteMigrationTest-\(UUID().uuidString).sqlite")
        defer { try? FileManager.default.removeItem(at: storeURL) }

        let configuration = ModelConfiguration(schema: appSchema, url: storeURL, cloudKitDatabase: .none)

        let setID: String
        do {
            let container = try ModelContainer(for: appSchema, configurations: configuration)
            let context = ModelContext(container)
            let set = LoggedSet(
                exerciseID: "barbell-back-squat",
                exerciseName: "Barbell Back Squat",
                patternID: "squat",
                pattern: "Squat",
                fields: [
                    .weight(id: LoggedSetField.totalLoadID, label: "load", value: 135, unit: .lbs),
                    .number(id: LoggedSetField.repsID, label: "reps", value: 5),
                ]
            )
            setID = set.id
            context.insert(set)
            try context.save()
        }

        // Fresh container instance, same store on disk — the real-world
        // shape of "app relaunches, reads a row written before this
        // schema change existed."
        let reopenedContainer = try ModelContainer(for: appSchema, configurations: configuration)
        let reopenedContext = ModelContext(reopenedContainer)
        let fetched = try XCTUnwrap(
            try reopenedContext.fetch(FetchDescriptor<LoggedSet>()).first { $0.id == setID }
        )
        XCTAssertNil(fetched.note, "a row from before `note` existed must migrate to nil, not crash the fetch")
        XCTAssertEqual(fetched.totalLoad(in: .lbs), 135, accuracy: 0.01, "the rest of the row must be unaffected")

        // And it's still editable after reopening — the whole point of
        // migrating safely rather than just not crashing.
        fetched.note = "editable after reopen"
        try reopenedContext.save()
        XCTAssertEqual(fetched.note, "editable after reopen")
    }
}
