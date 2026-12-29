import SwiftData
import XCTest
@testable import WorkoutCore
@testable import WorkoutFlow

/// "What happened" is read from logged sessions only, through one type;
/// which strength day to offer follows what was performed this week; and
/// what a past week had planned comes from the program running then.
@MainActor
final class TrainingLogTests: XCTestCase {
    private let calendar = Calendar.mondayFirst
    private let v1 = "practice-week"
    private let v2 = "practice-blocks"

    private func date(_ year: Int, _ month: Int, _ day: Int, hour: Int = 12) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour))!
    }

    private func store(active: String, starts: [String: Date]) -> ProgramProgressStore {
        let store = ProgramProgressStore(backing: InMemoryProgramProgressBacking())
        for (id, start) in starts { store.setStartDate(start, for: id) }
        store.activePlanID = active
        return store
    }

    /// A closed session of `dayID` with every work item logged once.
    private func logged(
        _ dayID: String,
        on date: Date,
        store: ProgramProgressStore,
        closed: Bool = true,
        in context: ModelContext
    ) throws -> WorkoutSession {
        let plan = try XCTUnwrap(ProgramLibrary.plan(dayID: dayID, on: date, store: store, weekPlans: nil))
        let session = WorkoutSession(date: date, plan: plan)
        session.isComplete = closed
        let round = WorkoutRound(roundNumber: 1, startedAt: date)
        round.session = session
        context.insert(session)
        context.insert(round)
        for item in plan.items where item.role == .work {
            guard let exerciseID = item.exerciseID else { continue }
            let set = LoggedSet(
                date: date,
                exerciseID: exerciseID,
                exerciseName: item.exerciseName ?? exerciseID,
                plannedItemID: item.id,
                patternID: "pattern",
                pattern: "Pattern",
                fields: [.number(id: LoggedSetField.repsID, label: "reps", value: 8)]
            )
            set.round = round
            context.insert(set)
        }
        try context.save()
        return session
    }

    // MARK: - One definition of a workout

    func testOnlyClosedPrimarySessionsAreWorkouts() throws {
        let context = ModelContext(makeInMemoryModelContainer())
        let store = store(active: v2, starts: [v2: date(2026, 9, 28)])
        let monday = date(2026, 11, 9)
        let strength = try logged("monday", on: monday, store: store, in: context)
        _ = try logged("break-calf", on: monday, store: store, in: context)
        _ = try logged("tuesday", on: date(2026, 11, 10), store: store, closed: false, in: context)
        let sunday = try logged("sunday", on: date(2026, 11, 15), store: store, in: context)

        let log = TrainingLog(sessions: try context.fetch(FetchDescriptor<WorkoutSession>()))
        XCTAssertEqual(log.workouts.map(\.id), [sunday.id, strength.id])
        XCTAssertEqual(log.workouts(on: monday).map(\.id), [strength.id], "the movement break is not a workout")
        XCTAssertTrue(log.trained(on: monday))
        XCTAssertTrue(log.trained(on: monday, category: .strength))
        XCTAssertFalse(log.trained(on: monday, category: .cardio))
        XCTAssertFalse(log.trained(on: date(2026, 11, 10)), "an open session has not happened yet")
        XCTAssertEqual(log.trainedDayCount(inWeekOf: date(2026, 11, 15)), 2)
        XCTAssertEqual(log.trainedDayCount(inWeekOf: date(2026, 11, 12)), 1, "counts only up to the asked day")
        XCTAssertEqual(log.trainedDayCount(inWeekOf: date(2026, 11, 15), category: .cardio), 1)
        XCTAssertEqual(log.trainedDayCount(inWeekOf: date(2026, 11, 16)), 0, "next week starts empty")
    }

    func testSessionsAreStampedWithTheirProgram() throws {
        let context = ModelContext(makeInMemoryModelContainer())
        let store = store(active: v2, starts: [v2: date(2026, 9, 28)])
        let session = try logged("monday", on: date(2026, 11, 9), store: store, in: context)
        XCTAssertEqual(session.programID, v2)
        XCTAssertEqual(session.programContentVersion?.count, 64, "the program file's own hash")
        XCTAssertEqual(session.planID, "monday", "the day id alone does not say which program")
        let ledgerSession = try XCTUnwrap(TrainingLog(sessions: [session]).ledgerSessions.first)
        XCTAssertEqual(ledgerSession.programID, v2)
        XCTAssertEqual(ledgerSession.dayID, "monday")
        XCTAssertEqual(ledgerSession.sets.count, session.loggedSets.count)
    }

    // MARK: - Visit order

    func testOfferedStrengthDayFollowsWhatWasPerformedThisWeek() throws {
        let context = ModelContext(makeInMemoryModelContainer())
        let store = store(active: v2, starts: [v2: date(2026, 9, 28)])
        var program = try XCTUnwrap(ContentRegistry.shared.snapshot.program(id: v2))
        program.visitOrder = VisitOrder(priorityDayID: "monday", bonusDayIDs: ["wednesday", "friday"])
        let monday = try XCTUnwrap(program.day(id: "monday"))
        let friday = try XCTUnwrap(program.day(id: "friday"))
        let tuesday = try XCTUnwrap(program.day(id: "tuesday"))

        func offered(scheduled: DayPlan, asOf: Date) throws -> String {
            let log = TrainingLog(sessions: try context.fetch(FetchDescriptor<WorkoutSession>()))
            return program.offeredDay(scheduled: scheduled, ledger: log.ledger, asOf: asOf).id
        }

        // Last week: only Friday's session was done.
        _ = try logged("friday", on: date(2026, 11, 6), store: store, in: context)

        // First visit of the week, on a Friday: the schedule says Friday,
        // the offer is the priority day.
        XCTAssertEqual(try offered(scheduled: friday, asOf: date(2026, 11, 13)), "monday")
        // A mobility day is never replaced and has no pick list.
        XCTAssertEqual(try offered(scheduled: tuesday, asOf: date(2026, 11, 13)), "tuesday")
        XCTAssertNil(program.visitOffer(scheduled: tuesday, ledger: TrainingLog(sessions: try context.fetch(FetchDescriptor<WorkoutSession>())).ledger, asOf: date(2026, 11, 13)))

        _ = try logged("monday", on: date(2026, 11, 13), store: store, in: context)
        // Second visit: Wednesday has never been performed, Friday was a week ago.
        XCTAssertEqual(try offered(scheduled: monday, asOf: date(2026, 11, 14)), "wednesday")

        _ = try logged("wednesday", on: date(2026, 11, 14), store: store, in: context)
        XCTAssertEqual(try offered(scheduled: monday, asOf: date(2026, 11, 15)), "friday")

        _ = try logged("friday", on: date(2026, 11, 15, hour: 9), store: store, in: context)
        // Fourth visit: everything done, priority again.
        XCTAssertEqual(try offered(scheduled: monday, asOf: date(2026, 11, 15, hour: 18)), "monday")
        // New week: back to priority.
        XCTAssertEqual(try offered(scheduled: friday, asOf: date(2026, 11, 16)), "monday")
    }

    func testAVisitUnderAnotherProgramIsAVisitButNotThatProgramsDay() throws {
        let context = ModelContext(makeInMemoryModelContainer())
        let v1Store = store(active: v1, starts: [v1: date(2026, 1, 5)])
        var program = try XCTUnwrap(ContentRegistry.shared.snapshot.program(id: v2))
        program.visitOrder = VisitOrder(priorityDayID: "monday", bonusDayIDs: ["wednesday", "friday"])
        // Same day id as a bonus day, logged this week, under the earlier program.
        _ = try logged("wednesday", on: date(2026, 11, 9), store: v1Store, in: context)
        let log = TrainingLog(sessions: try context.fetch(FetchDescriptor<WorkoutSession>()))
        let friday = try XCTUnwrap(program.day(id: "friday"))
        let offer = try XCTUnwrap(program.visitOffer(scheduled: friday, ledger: log.ledger, asOf: date(2026, 11, 11)))
        XCTAssertNotEqual(offer.offeredDayID, "monday", "the week's first strength visit already happened")
        XCTAssertEqual(offer.choices.first { $0.dayID == "wednesday" }?.isDoneThisWeek, false, "v1's Wednesday is not this program's Wednesday")
    }

    func testProgramWithoutVisitOrderOffersTheScheduledDay() throws {
        let program = try XCTUnwrap(ContentRegistry.shared.snapshot.program(id: v2))
        XCTAssertNil(program.visitOrder)
        let friday = try XCTUnwrap(program.day(id: "friday"))
        let ledger = ExposureLedger(sessions: [])
        XCTAssertEqual(program.offeredDay(scheduled: friday, ledger: ledger, asOf: date(2026, 11, 13)).id, "friday")
        XCTAssertNil(program.visitOffer(scheduled: friday, ledger: ledger, asOf: date(2026, 11, 13)))
    }

    // MARK: - Past weeks keep their own plan

    func testProgramRunningOnADateFollowsRecordedStarts() throws {
        let store = store(active: v2, starts: [v1: date(2026, 1, 5), v2: date(2026, 9, 28)])
        XCTAssertNil(ProgramLibrary.program(runningOn: date(2026, 1, 4), store: store))
        XCTAssertEqual(ProgramLibrary.program(runningOn: date(2026, 1, 5), store: store)?.program.id, v1)
        XCTAssertEqual(ProgramLibrary.program(runningOn: date(2026, 9, 27), store: store)?.program.id, v1)
        XCTAssertEqual(ProgramLibrary.program(runningOn: date(2026, 9, 28), store: store)?.program.id, v2)
        XCTAssertEqual(ProgramLibrary.program(runningOn: date(2026, 11, 10), store: store)?.program.id, v2)
    }

    func testScheduledDayCountIsZeroBeforeAnyProgramAndPartialInTheStartWeek() throws {
        // Starts on a Wednesday: only Wed and Fri strength days are planned that week.
        let store = store(active: v2, starts: [v2: date(2026, 9, 30)])
        XCTAssertEqual(ProgramLibrary.scheduledDayCount(of: .strength, inWeekStarting: date(2026, 9, 21, hour: 0), store: store), 0)
        XCTAssertEqual(ProgramLibrary.scheduledDayCount(of: .strength, inWeekStarting: date(2026, 9, 28, hour: 0), store: store), 2)
        XCTAssertEqual(ProgramLibrary.scheduledDayCount(of: .strength, inWeekStarting: date(2026, 10, 5, hour: 0), store: store), 3)
        XCTAssertEqual(ProgramLibrary.scheduledDayCount(of: .cardio, inWeekStarting: date(2026, 10, 5, hour: 0), store: store), 1)
    }

    func testSwitchingProgramsDoesNotRewriteEarlierWeeksRhythm() throws {
        let context = ModelContext(makeInMemoryModelContainer())
        let before = store(active: v1, starts: [v1: date(2026, 8, 31)])
        for day in [date(2026, 9, 7), date(2026, 9, 9), date(2026, 9, 11), date(2026, 9, 14), date(2026, 9, 16), date(2026, 9, 18)] {
            let weekday = calendar.component(.weekday, from: day)
            _ = try logged(["", "", "monday", "", "wednesday", "", "friday"][weekday], on: day, store: before, in: context)
        }
        let sessions = try context.fetch(FetchDescriptor<WorkoutSession>())
        let asOf = date(2026, 9, 20)
        let onV1 = TrainingRhythmEngine.summary(category: .strength, asOf: asOf, sessions: sessions, programStore: before)

        // Later the athlete moves to another program, starting in the future.
        let after = store(active: v2, starts: [v1: date(2026, 8, 31), v2: date(2026, 9, 28)])
        let afterSwitch = TrainingRhythmEngine.summary(category: .strength, asOf: asOf, sessions: sessions, programStore: after)
        XCTAssertEqual(afterSwitch, onV1)
        XCTAssertEqual(onV1.completedThisWeek, 3)
        XCTAssertEqual(onV1.plannedThisWeek, 3)
    }
}

extension TrainingLogTests {
    /// The week v3 replaced v2: Monday's session was logged under v2. It is
    /// this week's first strength visit, so a bonus day is offered. (Read as
    /// of Thursday the 12th: the 11th has a planned home substitute.)
    func testAStrengthSessionFromThePreviousProgramCountsAsThisWeeksPriorityVisit() throws {
        let context = ModelContext(makeInMemoryModelContainer())
        let v3 = "practice-visits"
        let old = store(active: v2, starts: [v2: date(2026, 9, 28)])
        _ = try logged("monday", on: date(2026, 11, 9), store: old, in: context)

        let program = try XCTUnwrap(ContentRegistry.shared.snapshot.program(id: v3))
        let wednesday = try XCTUnwrap(program.day(id: "wednesday"))
        let ledger = TrainingLog(sessions: try context.fetch(FetchDescriptor<WorkoutSession>())).ledger
        let offer = try XCTUnwrap(program.visitOffer(scheduled: wednesday, ledger: ledger, asOf: date(2026, 11, 12)))
        XCTAssertNotEqual(offer.offeredDayID, "monday")
        XCTAssertTrue(["wednesday", "friday"].contains(offer.offeredDayID))
        XCTAssertEqual(offer.choices.first { $0.isPriority }?.isDoneThisWeek, true)

        // The following week starts clean: Priority first.
        let next = try XCTUnwrap(program.visitOffer(scheduled: wednesday, ledger: ledger, asOf: date(2026, 11, 18)))
        XCTAssertEqual(next.offeredDayID, "monday")
    }
}
