import Foundation
import SwiftData
import WorkoutCore
@testable import WorkoutFlow

/// Fixed instants so encoded bytes never depend on the clock or time zone.
enum ExportFixtures {
    static let day = Date(timeIntervalSince1970: 1_794_000_000) // 2026-11-06T21:20:00Z

    static func at(_ seconds: TimeInterval) -> Date { day.addingTimeInterval(seconds) }

    static let squatItem = PlannedItem(
        id: "item-squat",
        round: 1,
        role: .work,
        slotID: "mon-a1",
        exerciseID: "barbell-back-squat",
        exerciseName: "Barbell Back Squat",
        prescription: .effort(reps: 5...8, note: nil)
    )
    static let rowItem = PlannedItem(
        id: "item-row",
        round: 1,
        role: .work,
        slotID: "mon-a2",
        exerciseID: "chest-supported-row",
        exerciseName: "Chest-Supported Row",
        prescription: .effort(reps: 8...12, note: nil)
    )

    static let plan = SessionPlan(
        dayID: "priority-a",
        dayName: "Priority A",
        category: .strength,
        wave: 1,
        isTestWeek: false,
        roundStyle: .stations,
        items: [squatItem, rowItem]
    )

    static func set(
        id: String,
        at seconds: TimeInterval,
        plannedItemID: String?,
        exerciseID: String = "barbell-back-squat",
        reps: Double = 5,
        kg: Double = 100
    ) -> LoggedSet {
        let set = LoggedSet(
            date: at(seconds),
            exerciseID: exerciseID,
            exerciseName: exerciseID,
            plannedItemID: plannedItemID,
            patternID: "squat",
            pattern: "Squat",
            fields: [
                .weight(id: LoggedSetField.totalLoadID, label: "load", value: kg, unit: .kg),
                .number(id: LoggedSetField.repsID, label: "reps", value: reps),
            ]
        )
        set.id = id
        return set
    }

    /// A closed (or in-flight) session with its sets in one round.
    @discardableResult
    static func insertSession(
        id: String,
        in context: ModelContext,
        plan: SessionPlan? = ExportFixtures.plan,
        startedAt seconds: TimeInterval = 0,
        isComplete: Bool = true,
        sets: [LoggedSet]
    ) -> WorkoutSession {
        let session: WorkoutSession
        if let plan {
            session = WorkoutSession(date: at(seconds), plan: plan)
        } else {
            session = WorkoutSession(
                date: at(seconds),
                planID: "legacy-day",
                workoutName: "Legacy Day",
                workoutCategory: .strength,
                planVersion: 1
            )
        }
        session.id = id
        session.isComplete = isComplete
        session.durationSeconds = 1_800
        let round = WorkoutRound(roundNumber: 1, startedAt: at(seconds))
        round.session = session
        session.rounds.append(round)
        for loggedSet in sets {
            loggedSet.round = round
            round.sets.append(loggedSet)
        }
        context.insert(session)
        return session
    }
}
