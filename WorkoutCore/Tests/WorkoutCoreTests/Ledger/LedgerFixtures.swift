import Foundation
@testable import WorkoutCore

/// Shared builders for the ledger tests. Everything pins an explicit
/// America/Los_Angeles Monday-first calendar so results do not depend on
/// the machine's time zone.
enum LedgerFixtures {
    static let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/Los_Angeles")!
        calendar.firstWeekday = 2
        return calendar
    }()

    static func date(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 12, _ minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute))!
    }

    /// A strength plan with one entry per slot: (slotID, plannedExerciseID, work item count).
    static func plan(
        dayID: String = "priority",
        category: WorkoutCategory = .strength,
        slots: [(slot: String, exercise: String, sets: Int)],
        optionalSlots: Set<String> = []
    ) -> SessionPlan {
        var items: [PlannedItem] = []
        for slot in slots {
            for index in 1...slot.sets {
                items.append(PlannedItem(
                    id: itemID(slot.slot, index),
                    round: index,
                    role: .work,
                    slotID: slot.slot,
                    exerciseID: slot.exercise,
                    prescription: .effort(reps: 8...10, note: nil),
                    optional: optionalSlots.contains(slot.slot) && index > 1
                ))
            }
        }
        items.append(PlannedItem(id: "rest-1", round: 1, role: .rest, prescription: .rest(seconds: 60)))
        return SessionPlan(
            dayID: dayID,
            dayName: dayID,
            category: category,
            wave: 1,
            isTestWeek: false,
            roundStyle: .stations,
            items: items
        )
    }

    static func itemID(_ slot: String, _ index: Int) -> String { "\(slot)-\(index)" }

    /// `count` sets joined to the slot's items, in order.
    static func sets(
        slot: String,
        exercise: String,
        count: Int,
        at date: Date,
        beat: Bool? = nil
    ) -> [LedgerSet] {
        (1...max(count, 1)).prefix(count).map {
            LedgerSet(plannedItemID: itemID(slot, $0), exerciseID: exercise, date: date, beatLogbook: beat)
        }
    }

    static func session(
        _ id: String,
        on date: Date,
        dayID: String = "priority",
        programID: String? = "p1",
        closed: Bool = true,
        plan: SessionPlan?,
        sets: [LedgerSet]
    ) -> LedgerSession {
        LedgerSession(id: id, date: date, programID: programID, dayID: dayID, isClosed: closed, plan: plan, sets: sets)
    }

    static func ledger(_ sessions: [LedgerSession]) -> ExposureLedger {
        ExposureLedger(sessions: sessions, calendar: calendar)
    }

    /// One-slot session logging `count` sets of `exercise`, the plan naming `planned`.
    static func slotSession(
        _ id: String,
        on date: Date,
        dayID: String = "priority",
        slot: String = "s1",
        planned: String = "squat",
        prescribed: Int = 3,
        logged exercise: String? = nil,
        count: Int? = nil,
        beat: Bool? = nil
    ) -> LedgerSession {
        session(
            id, on: date, dayID: dayID,
            plan: plan(dayID: dayID, slots: [(slot, planned, prescribed)]),
            sets: sets(slot: slot, exercise: exercise ?? planned, count: count ?? prescribed, at: date, beat: beat)
        )
    }
}
