import XCTest
@testable import WorkoutCore

final class PerformedWeekAndVisitOrderTests: XCTestCase {
    typealias F = LedgerFixtures

    // Week of Mon 2026-11-09. Prior week starts Mon 2026-11-02.
    private let order = VisitOrder(priorityDayID: "priority", bonusDayIDs: ["bonus-c", "bonus-ab"])
    private let asOf = F.date(2026, 11, 12)

    private func visit(_ id: String, _ dayID: String, _ date: Date, category: WorkoutCategory = .strength) -> LedgerSession {
        let plan = F.plan(dayID: dayID, category: category, slots: [("\(dayID)-s", "ex-\(dayID)", 1)])
        return F.session(id, on: date, dayID: dayID, plan: plan,
                         sets: F.sets(slot: "\(dayID)-s", exercise: "ex-\(dayID)", count: 1, at: date))
    }

    private func next(_ sessions: [LedgerSession]) -> String {
        order.nextDayID(ledger: F.ledger(sessions), asOf: asOf, isStrength: { $0.category == .strength })
    }

    // MARK: Weeks

    func testWeekBoundaryIsMondayMidnightLocal() {
        let sundayNight = F.date(2026, 11, 8, 23, 59)
        let mondayMidnight = F.date(2026, 11, 9, 0, 0)
        let ledger = F.ledger([visit("sun", "priority", sundayNight), visit("mon", "bonus-c", mondayMidnight)])
        let thisWeek = ledger.performedSessions(inWeekOf: F.date(2026, 11, 11))
        XCTAssertEqual(thisWeek.map(\.id), ["mon"])
        let lastWeek = ledger.performedSessions(inWeekOf: F.date(2026, 11, 3))
        XCTAssertEqual(lastWeek.map(\.id), ["sun"])
        XCTAssertEqual(ledger.weekStart(containing: sundayNight), F.date(2026, 11, 2, 0, 0))
    }

    func testWeekQueryFiltersByPlanPredicateAndProgram() {
        let ledger = F.ledger([
            visit("s", "priority", F.date(2026, 11, 9)),
            visit("m", "mobility-day", F.date(2026, 11, 10), category: .mobility),
            F.session("other", on: F.date(2026, 11, 11), dayID: "bonus-c", programID: "p2",
                      plan: F.plan(dayID: "bonus-c", slots: [("x", "e", 1)]),
                      sets: F.sets(slot: "x", exercise: "e", count: 1, at: F.date(2026, 11, 11))),
        ])
        let strength = ledger.performedSessions(inWeekOf: asOf, where: { $0.category == .strength })
        XCTAssertEqual(strength.map(\.id), ["s", "other"])
        XCTAssertEqual(ledger.performedSessions(inWeekOf: asOf, programID: "p1", where: { $0.category == .strength }).map(\.id), ["s"])
        XCTAssertEqual(ledger.performedSessions(programID: "p2").map(\.id), ["other"])
    }

    func testDaysSinceEachDayWasLastPerformed() {
        let ledger = F.ledger([
            visit("a", "priority", F.date(2026, 11, 2)),
            visit("b", "priority", F.date(2026, 11, 9)),
            visit("c", "bonus-c", F.date(2026, 11, 4)),
        ])
        let result = ledger.daysSinceLastPerformed(dayIDs: ["priority", "bonus-c", "bonus-ab"], asOf: asOf)
        XCTAssertEqual(result, ["priority": 3, "bonus-c": 8])
        XCTAssertNil(ledger.daysSinceLastPerformed(dayID: "bonus-ab", asOf: asOf))
    }

    // MARK: Visit order, every branch

    func testFirstVisitOfWeekIsPriority() {
        XCTAssertEqual(next([]), "priority")
        // Last week's sessions do not count toward this week.
        XCTAssertEqual(next([visit("p", "priority", F.date(2026, 11, 2)), visit("c", "bonus-c", F.date(2026, 11, 3))]), "priority")
    }

    func testSecondVisitIsTheLongestUnperformedBonus() {
        let history = [
            visit("c-old", "bonus-c", F.date(2026, 10, 20)),
            visit("ab-old", "bonus-ab", F.date(2026, 10, 27)),
        ]
        XCTAssertEqual(next(history + [visit("p", "priority", F.date(2026, 11, 9))]), "bonus-c")
        let flipped = [
            visit("c-old", "bonus-c", F.date(2026, 10, 27)),
            visit("ab-old", "bonus-ab", F.date(2026, 10, 20)),
        ]
        XCTAssertEqual(next(flipped + [visit("p", "priority", F.date(2026, 11, 9))]), "bonus-ab")
    }

    func testNeverPerformedBonusBeatsAnyDate() {
        let history = [visit("c-old", "bonus-c", F.date(2025, 1, 6))]
        XCTAssertEqual(next(history + [visit("p", "priority", F.date(2026, 11, 9))]), "bonus-ab")
    }

    func testTieOrNeverBothFallBackToConfigOrder() {
        let tied = [visit("c", "bonus-c", F.date(2026, 11, 2, 9)), visit("ab", "bonus-ab", F.date(2026, 11, 2, 18))]
        XCTAssertEqual(next(tied + [visit("p", "priority", F.date(2026, 11, 9))]), "bonus-c")
        XCTAssertEqual(next([visit("p", "priority", F.date(2026, 11, 9))]), "bonus-c")
    }

    func testThirdVisitIsTheOtherBonus() {
        let week = [visit("p", "priority", F.date(2026, 11, 9)), visit("c", "bonus-c", F.date(2026, 11, 10))]
        XCTAssertEqual(next(week), "bonus-ab")
    }

    func testAfterAllThreeDonePriorityAgain() {
        let week = [
            visit("p", "priority", F.date(2026, 11, 9)),
            visit("c", "bonus-c", F.date(2026, 11, 10)),
            visit("ab", "bonus-ab", F.date(2026, 11, 11)),
        ]
        XCTAssertEqual(next(week), "priority")
    }

    func testManualBonusFirstSuggestsPriorityThenTheRemainingBonus() {
        let manual = visit("c", "bonus-c", F.date(2026, 11, 9))
        XCTAssertEqual(next([manual]), "priority")
        XCTAssertEqual(next([manual, visit("p", "priority", F.date(2026, 11, 10))]), "bonus-ab")
    }

    func testDaysOutsideTheConfigAndNonStrengthSessionsAreIgnored() {
        let week = [
            visit("mob", "mobility-day", F.date(2026, 11, 9), category: .mobility),
            visit("odd", "something-else", F.date(2026, 11, 10)),
        ]
        XCTAssertEqual(next(week), "priority")
    }

    func testAbandonedPrioritySessionDoesNotAdvanceTheOrder() {
        let abandoned = F.session("x", on: F.date(2026, 11, 9), dayID: "priority", plan: F.plan(slots: [("s", "e", 2)]), sets: [])
        XCTAssertEqual(next([abandoned]), "priority")
    }

    func testExplicitPerformedSessionsOverloadMatchesDerivedOne() {
        let ledger = F.ledger([visit("p", "priority", F.date(2026, 11, 9))])
        let week = ledger.performedSessions(inWeekOf: asOf)
        XCTAssertEqual(order.nextDayID(performedThisWeek: week, ledger: ledger, asOf: asOf), "bonus-c")
    }

    // MARK: Offer reason and pick list

    private func offer(_ sessions: [LedgerSession]) -> VisitOffer {
        order.offer(ledger: F.ledger(sessions), asOf: asOf, isStrength: { $0.category == .strength })
    }

    func testOfferReasonAcrossTheFourVisits() {
        let p = visit("p", "priority", F.date(2026, 11, 9))
        let c = visit("c", "bonus-c", F.date(2026, 11, 10))
        let ab = visit("ab", "bonus-ab", F.date(2026, 11, 11))

        let first = offer([])
        XCTAssertEqual(first.reason, .firstVisit)
        XCTAssertEqual(first.offeredDayID, "priority")

        // Both bonuses open: the offer is the longest-unperformed one.
        let second = offer([p])
        XCTAssertEqual(second.reason, .longestSinceLastDone)
        XCTAssertEqual(second.offeredDayID, "bonus-c")

        let third = offer([p, c])
        XCTAssertEqual(third.reason, .otherBonus)
        XCTAssertEqual(third.offeredDayID, "bonus-ab")

        let fourth = offer([p, c, ab])
        XCTAssertEqual(fourth.reason, .cycleComplete)
        XCTAssertEqual(fourth.offeredDayID, "priority")
    }

    func testPickListIsPriorityThenBonusesWithExactlyOneOfferedAndDoneFlagsFromThisWeekOnly() {
        // Last week's priority does not mark this week's priority done.
        let offer = offer([visit("old", "priority", F.date(2026, 11, 3)), visit("c", "bonus-c", F.date(2026, 11, 10))])
        XCTAssertEqual(offer.choices.map(\.dayID), ["priority", "bonus-c", "bonus-ab"])
        XCTAssertEqual(offer.choices.map(\.isPriority), [true, false, false])
        XCTAssertEqual(offer.choices.map(\.isDoneThisWeek), [false, true, false])
        XCTAssertEqual(offer.choices.filter(\.isOffered).map(\.dayID), ["priority"])
    }

    func testBonusDoneByHandFirstKeepsPriorityOfferedWithItsOwnReason() {
        let offer = offer([visit("c", "bonus-c", F.date(2026, 11, 9))])
        XCTAssertEqual(offer.offeredDayID, "priority")
        XCTAssertEqual(offer.reason, .priorityStillOpen)
        XCTAssertEqual(offer.choices.map(\.isDoneThisWeek), [false, true, false])
    }

    func testOfferAgreesWithNextDayIDForEveryHistory() {
        let histories: [[LedgerSession]] = [
            [],
            [visit("c", "bonus-c", F.date(2026, 11, 9))],
            [visit("p", "priority", F.date(2026, 11, 9)), visit("ab", "bonus-ab", F.date(2026, 11, 10))],
        ]
        for history in histories {
            XCTAssertEqual(offer(history).offeredDayID, next(history))
        }
    }
}
