import XCTest
@testable import WorkoutCore

/// A program's `dateOverrides` plan a different session for one calendar
/// date. These tests pin what is OFFERED (a plan), what a logged session
/// COUNTS as (the record), and that the two never blur.
final class PlannedDateOverrideTests: XCTestCase {
    typealias F = LedgerFixtures

    private func store() -> ProgramProgressStore {
        let store = ProgramProgressStore(backing: InMemoryProgramProgressBacking())
        store.activePlanID = "practice-visits"
        store.setStartDate(F.date(2026, 9, 14), for: "practice-visits")
        return store
    }

    private func program() throws -> ProgramDefinition {
        try XCTUnwrap(BundledContent.snapshot().program(id: "practice-visits"))
    }

    private var emptyLedger: ExposureLedger { F.ledger([]) }

    // MARK: - Import validation

    /// The bundled v3 file with `schedule.dateOverrides` replaced by `overrides`.
    private func importing(
        overrides: [String: [String: String]],
        also edit: (inout [String: Any]) -> Void = { _ in }
    ) throws -> ContentSet {
        var files = BundledContent.definitionFiles()
        let index = try XCTUnwrap(files.firstIndex { $0.name == "practice-visits.json" })
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: files[index].data) as? [String: Any])
        var schedule = try XCTUnwrap(json["schedule"] as? [String: Any])
        schedule["dateOverrides"] = overrides
        json["schedule"] = schedule
        edit(&json)
        files[index].data = try JSONSerialization.data(withJSONObject: json)
        return try ContentImporter.load(files: files)
    }

    private func override(date: String = "2026-09-16", day: String = "home-bonus-c", replaces: String = "wednesday") -> [String: [String: String]] {
        [date: ["day": day, "replaces": replaces]]
    }

    func testTheShippedOverrideImportsAsAPlan() throws {
        let program = try program()
        XCTAssertEqual(program.dateOverrides, ["2026-09-16": DateOverride(dayID: "home-bonus-c", replacesDayID: "wednesday")])
        XCTAssertNotNil(program.day(id: "home-bonus-c"), "the override day is an ordinary entry of days")
        XCTAssertFalse(program.weekdayDayIDs.values.joined().contains("home-bonus-c"), "and is not on the weekly schedule")
    }

    func testMalformedDatesFailTheImport() {
        for bad in ["2026-13-01", "2026-02-30", "2026-2-3", "26-09-16", "2026/09/16", "2026-09-16T00:00", "Sep 16", "2026-09-1a", ""] {
            XCTAssertThrowsError(try importing(overrides: override(date: bad)), bad) { error in
                guard case ContentValidationError.unknownValue(let field, _, _) = error else {
                    return XCTFail("\(bad): wrong error \(error)")
                }
                XCTAssertEqual(field, "schedule.dateOverrides", bad)
            }
        }
        XCTAssertNoThrow(try importing(overrides: override(date: "2028-02-29")), "a real leap day is a date")
    }

    func testUnknownDayIDsFailTheImport() {
        for (day, replaces) in [("ghost", "wednesday"), ("home-bonus-c", "ghost")] {
            XCTAssertThrowsError(try importing(overrides: override(day: day, replaces: replaces))) { error in
                guard case ContentValidationError.unknownDay(let id, _) = error else {
                    return XCTFail("wrong error \(error)")
                }
                XCTAssertEqual(id, "ghost")
            }
        }
    }

    func testAnOverrideDayMustBeOffScheduleAndNeverItsOwnReplacement() {
        let cases: [(day: String, replaces: String, why: String)] = [
            ("friday", "wednesday", "a scheduled visit-order day would count twice"),
            ("thursday", "wednesday", "a weekly-scheduled day"),
            ("break-hold", "wednesday", "a support day is not a workout"),
            ("home-bonus-c", "home-bonus-c", "it cannot stand in for itself"),
        ]
        for (day, replaces, why) in cases {
            XCTAssertThrowsError(try importing(overrides: override(day: day, replaces: replaces)), why) { error in
                guard case ContentValidationError.unknownValue(let field, _, _) = error else {
                    return XCTFail("\(why): wrong error \(error)")
                }
                XCTAssertEqual(field, "schedule.dateOverrides.day", why)
            }
        }
    }

    func testAMalformedProgramOrPackVersionFailsTheImport() throws {
        for bad in ["1.x", "", "latest"] {
            XCTAssertThrowsError(try importing(overrides: override()) { $0["version"] = bad }, bad)
        }
        var files = BundledContent.definitionFiles()
        let index = try XCTUnwrap(files.firstIndex { $0.name == "exercises-core.json" })
        let packText = try XCTUnwrap(String(bytes: files[index].data, encoding: .utf8))
        files[index].data = Data(packText.replacingOccurrences(of: "\"version\" : \"2.0\"", with: "\"version\" : \"one\"").utf8)
        XCTAssertThrowsError(try ContentImporter.load(files: files))
    }

    // MARK: - Resolution: offered on the date, only on the date

    func testTheSubstituteIsOfferedOnItsDateAndOnlyThen() throws {
        let store = store()
        let program = try XCTUnwrap(ProgramLibrary.activeProgram(store: store))
        for (date, expectOverride) in [
            (F.date(2026, 9, 15, 23, 59), false),
            (F.date(2026, 9, 16, 0, 0), true),
            (F.date(2026, 9, 16, 12, 0), true),
            (F.date(2026, 9, 16, 23, 59), true),
            (F.date(2026, 9, 17, 0, 0), false),
        ] {
            let offered = ProgramLibrary.offeredDay(on: date, ledger: emptyLedger, calendar: F.calendar, store: store)
            XCTAssertEqual(offered?.id == "home-bonus-c", expectOverride, "\(date)")
            XCTAssertEqual(program.dateOverride(on: date, calendar: F.calendar) != nil, expectOverride, "\(date)")
        }
    }

    func testTheDateIsTheAthletesLocalCalendarDayNotUTC() throws {
        let program = try program()
        // 20:00 on Sep 16 in Los Angeles is already Sep 17 in Tokyo (and in UTC).
        let instant = F.date(2026, 9, 16, 20, 0)
        XCTAssertNotNil(program.dateOverride(on: instant, calendar: F.calendar))
        var tokyo = Calendar(identifier: .gregorian)
        tokyo.timeZone = TimeZone(identifier: "Asia/Tokyo")!
        XCTAssertNil(program.dateOverride(on: instant, calendar: tokyo), "the same instant is Sep 17 on a Tokyo wall calendar")
        let tokyoSep16 = try XCTUnwrap(tokyo.date(from: DateComponents(year: 2026, month: 9, day: 16, hour: 8)))
        XCTAssertNotNil(program.dateOverride(on: tokyoSep16, calendar: tokyo))
    }

    func testOfferIsTheSubstituteLabelledWithWhatItReplacesAndTheOriginalsStayListed() throws {
        let store = store()
        let offer = try XCTUnwrap(ProgramLibrary.visitOffer(on: F.date(2026, 9, 16), ledger: emptyLedger, calendar: F.calendar, store: store))
        XCTAssertEqual(offer.offeredDayID, "home-bonus-c")
        XCTAssertEqual(offer.reason, .plannedSubstitute(replacing: "wednesday"))
        XCTAssertEqual(offer.choices.map(\.dayID), ["home-bonus-c"], "an override is the plan for the date, not a choice")
        XCTAssertEqual(offer.choices.filter(\.isOffered).map(\.dayID), ["home-bonus-c"], "only the substitute carries the offered mark")
        XCTAssertTrue(offer.choices.allSatisfy { !$0.isDoneThisWeek }, "nothing is done because something was planned")
    }

    func testTheSubstitutePlanSaysWhatItStandsInForAndTheOriginalDoesNot() throws {
        let store = store()
        let substitute = try XCTUnwrap(ProgramLibrary.plan(dayID: "home-bonus-c", on: F.date(2026, 9, 16), calendar: F.calendar, store: store, weekPlans: nil))
        XCTAssertEqual(substitute.dayID, "home-bonus-c")
        XCTAssertEqual(substitute.standsInForDayID, "wednesday")
        XCTAssertEqual(substitute.standsInForTitle, "Bonus C")
        XCTAssertEqual(substitute.programVersion, "1.1")

        let original = try XCTUnwrap(ProgramLibrary.plan(dayID: "wednesday", on: F.date(2026, 9, 16), calendar: F.calendar, store: store, weekPlans: nil))
        XCTAssertNil(original.standsInForDayID, "the original session, picked by hand on the same date, is just Wednesday")

        let otherDay = try XCTUnwrap(ProgramLibrary.plan(dayID: "home-bonus-c", on: F.date(2026, 9, 17), calendar: F.calendar, store: store, weekPlans: nil))
        XCTAssertNil(otherDay.standsInForDayID, "run on a date that does not plan it, it stands in for nothing")
    }

    func testTodayPlansPutTheSubstituteFirstOnItsDateOnly() throws {
        let store = store()
        XCTAssertEqual(
            ProgramLibrary.todayPlans(on: F.date(2026, 9, 16), ledger: emptyLedger, calendar: F.calendar, store: store, weekPlans: nil).primary.dayID,
            "home-bonus-c"
        )
        XCTAssertNotEqual(
            ProgramLibrary.todayPlans(on: F.date(2026, 9, 17), ledger: emptyLedger, calendar: F.calendar, store: store, weekPlans: nil).primary.dayID,
            "home-bonus-c"
        )
    }

    func testTodayPlansHonorTheOverrideWithoutALog() throws {
        let store = store()
        XCTAssertEqual(
            ProgramLibrary.todayPlans(on: F.date(2026, 9, 16), calendar: F.calendar, store: store, weekPlans: nil).primary.dayID,
            "home-bonus-c"
        )
        XCTAssertNotEqual(
            ProgramLibrary.todayPlans(on: F.date(2026, 9, 17), calendar: F.calendar, store: store, weekPlans: nil).primary.dayID,
            "home-bonus-c"
        )
    }

    func testASubstituteForANonVisitOrderDayIsTheOnlyOffer() throws {
        // Build a program whose override replaces Tuesday's mobility session.
        let set = try importing(overrides: override(date: "2026-09-15", replaces: "tuesday"))
        let program = try XCTUnwrap(set.programs.first { $0.id == "practice-visits" })
        let tuesday = try XCTUnwrap(program.day(forWeekday: 3))
        let offer = try XCTUnwrap(program.visitOffer(scheduled: tuesday, ledger: emptyLedger, asOf: F.date(2026, 9, 15), calendar: F.calendar))
        XCTAssertEqual(offer.choices.map(\.dayID), ["home-bonus-c"])
        XCTAssertEqual(offer.offeredDayID, "home-bonus-c")
    }

    // MARK: - Counting: only logged sessions

    private let order = VisitOrder(priorityDayID: "priority", bonusDayIDs: ["bonus-c", "bonus-ab"])

    private func logged(_ id: String, dayID: String, standsIn: String? = nil, on date: Date, closed: Bool = true, sets: Int = 1) -> LedgerSession {
        var plan = F.plan(dayID: dayID, slots: [("\(dayID)-s", "ex-\(dayID)", 1)])
        plan.standsInForDayID = standsIn
        return F.session(id, on: date, dayID: dayID, closed: closed, plan: plan,
                         sets: sets == 0 ? [] : F.sets(slot: "\(dayID)-s", exercise: "ex-\(dayID)", count: sets, at: date))
    }

    private func next(_ sessions: [LedgerSession], asOf: Date = F.date(2026, 9, 18)) -> String {
        order.nextDayID(ledger: F.ledger(sessions), asOf: asOf, isStrength: { $0.category == .strength })
    }

    func testALoggedSubstituteCountsAsTheDayItReplaced() {
        let priority = logged("mon", dayID: "priority", on: F.date(2026, 9, 14))
        XCTAssertEqual(next([priority]), "bonus-c", "without it, config order offers bonus C next")
        let substitute = logged("wed", dayID: "home-c", standsIn: "bonus-c", on: F.date(2026, 9, 16))
        XCTAssertEqual(next([priority, substitute]), "bonus-ab", "bonus C is done this week, whatever session stood in for it")
    }

    func testAnUnloggedOrUnfinishedSubstituteCountsForNothing() {
        let priority = logged("mon", dayID: "priority", on: F.date(2026, 9, 14))
        XCTAssertEqual(next([priority]), "bonus-c", "a planned override with no session is not evidence")
        XCTAssertEqual(
            next([priority, logged("wed", dayID: "home-c", standsIn: "bonus-c", on: F.date(2026, 9, 16), closed: false)]),
            "bonus-c", "an open session earns nothing until it closes"
        )
        XCTAssertEqual(
            next([priority, logged("wed", dayID: "home-c", standsIn: "bonus-c", on: F.date(2026, 9, 16), sets: 0)]),
            "bonus-c", "a session that logged no set of its plan earned no exposure"
        )
    }

    func testASubstituteCountsInItsOwnWeekOnly() {
        let ledger = F.ledger([
            logged("mon", dayID: "priority", on: F.date(2026, 9, 14)),
            logged("wed", dayID: "home-c", standsIn: "bonus-c", on: F.date(2026, 9, 9)),
        ])
        let offer = order.offer(ledger: ledger, asOf: F.date(2026, 9, 18), isStrength: { $0.category == .strength })
        XCTAssertEqual(offer.choices.filter(\.isDoneThisWeek).map(\.dayID), ["priority"], "last week's stand-in is not this week's visit")
    }

    func testTheOfferListMarksTheReplacedDayDoneAndTheSubstituteAsPerformed() {
        let ledger = F.ledger([
            logged("mon", dayID: "priority", on: F.date(2026, 9, 14)),
            logged("wed", dayID: "home-c", standsIn: "bonus-c", on: F.date(2026, 9, 16)),
        ])
        let offer = order.offer(ledger: ledger, asOf: F.date(2026, 9, 18), isStrength: { $0.category == .strength })
        XCTAssertEqual(offer.choices.filter(\.isDoneThisWeek).map(\.dayID), ["priority", "bonus-c"])
        XCTAssertEqual(ledger.daysSinceLastPerformed(dayID: "bonus-c", asOf: F.date(2026, 9, 18)), 2, "the substitute is when bonus C was last done")
        XCTAssertNil(ledger.daysSinceLastPerformed(dayID: "home-c", asOf: F.date(2026, 9, 18)), "it is not a day of the visit order itself")
    }

    func testASubstitutesSlotsKeepTheirOwnExposuresAndNeverTouchTheReplacedDaysSlots() {
        let ledger = F.ledger([
            logged("wed", dayID: "home-c", standsIn: "bonus-c", on: F.date(2026, 9, 16)),
        ])
        XCTAssertEqual(ledger.exposureCount(programID: "p1", dayID: "home-c", slotID: "home-c-s"), 1)
        XCTAssertEqual(ledger.exposureCount(programID: "p1", dayID: "bonus-c", slotID: "bonus-c-s"), 0)
        XCTAssertEqual(ledger.exposureCount(slotID: "bonus-c-s", exerciseID: "ex-bonus-c"), 0)
    }

    func testAnOldPlanSnapshotWithoutTheNewFieldsStillDecodes() throws {
        let plan = F.plan(slots: [("s", "e", 1)])
        let data = try JSONEncoder().encode(plan)
        let text = try XCTUnwrap(String(bytes: data, encoding: .utf8))
        XCTAssertFalse(text.contains("standsInForDayID"), "unset fields are not written, so old and new snapshots read alike")
        let decoded = try JSONDecoder().decode(SessionPlan.self, from: data)
        XCTAssertNil(decoded.standsInForDayID)
        XCTAssertNil(decoded.programVersion)

        var substitute = plan
        substitute.standsInForDayID = "wednesday"
        substitute.standsInForDayName = "Bonus C · Zone C"
        let roundTrip = try JSONDecoder().decode(SessionPlan.self, from: JSONEncoder().encode(substitute))
        XCTAssertEqual(roundTrip.standsInForTitle, "Bonus C")
    }
}
