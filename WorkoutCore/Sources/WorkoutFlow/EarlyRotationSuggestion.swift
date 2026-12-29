import Foundation
import WorkoutCore

/// The SwiftData-flavored half of the early-rotate trigger (proposal
/// §6): turns a rotation's logged history into the `[SlotExposure]`
/// `StallDetection.isStalled` (package, pure) actually evaluates.
/// Tempo/mobility drills share the `LoggedSet` ledger, so this filters
/// to strength-progress sets before
/// evaluating a stall.
/// `RotationTableCard` and `ScenarioDriver.program()` both call through
/// this, so the UI and the driver can never disagree about which row is
/// flagged.
private extension LoggedSet {
    var wasPrescribed: Bool {
        guard let plannedItemID, let plan = round?.session?.plan, plan.workoutID != nil else { return false }
        return plan.items.first { $0.id == plannedItemID }?.prescribedLoad != nil
    }
}

public enum EarlyRotationSuggestion {
    public static func isStalled(exerciseID: String, in loggedSets: [LoggedSet]) -> Bool {
        let exposures = loggedSets
            .filter { $0.exerciseID == exerciseID && $0.contributesToStrengthProgress }
            // Work at a coach's fixed weight says nothing either way: a
            // planned light day is not a stall.
            .filter { !$0.wasPrescribed }
            .map { SlotExposure(date: $0.date, progressScore: $0.estimated1RM) }
        return StallDetection.isStalled(exposures)
    }
}
