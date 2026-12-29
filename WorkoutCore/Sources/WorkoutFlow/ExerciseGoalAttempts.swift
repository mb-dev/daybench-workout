import Foundation
import WorkoutCore

public extension ExerciseGoal {
    /// The logged sets a goal is judged against. Mobility entries never
    /// count. A hold timed one side at a time is one attempt at its weaker
    /// side, so one good side cannot reach a goal alone.
    func attempts(from sets: [LoggedSet]) -> [GoalAttempt] {
        var attempts: [GoalAttempt] = []
        var indexBySidedSet: [String: Int] = [:]
        for set in sets where set.exerciseID == exerciseID && !set.isTempoEntry && set.reps > 0 {
            let load: Double
            switch kind {
            case .load: load = set.totalLoad(in: unit)
            case .bodyweight: load = set.totalLoad(in: unit) - set.assistanceLoad(in: unit)
            case .effort: load = 0
            }
            let attempt = GoalAttempt(load: load, effort: set.reps, date: set.date)
            guard set.side != nil, let roundID = set.round?.id else {
                attempts.append(attempt)
                continue
            }
            let key = "\(roundID)|\(set.plannedItemID ?? set.exerciseID)"
            if let index = indexBySidedSet[key] {
                if attempt.effort < attempts[index].effort { attempts[index] = attempt }
            } else {
                indexBySidedSet[key] = attempts.count
                attempts.append(attempt)
            }
        }
        return attempts
    }
}
