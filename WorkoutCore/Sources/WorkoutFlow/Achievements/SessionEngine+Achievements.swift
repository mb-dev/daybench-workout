import Foundation
import WorkoutCore

public extension SessionEngine {
    func dismissLiveWin() {
        liveWin = nil
    }

    internal func registerSetCompletion() {
        setCompletionSequence &+= 1
    }

    /// At most one live win is emitted for a persistence event and at most
    /// one per exercise per workout. The full record list remains available
    /// on completion; the restraint here keeps live feedback meaningful.
    internal func publishLiveWin(for items: [PlannedItem]) {
        guard let activeSession else { return }
        for item in items where item.role == .work {
            guard let exerciseID = item.exerciseID,
                  !celebratedExerciseIDs.contains(exerciseID) else { continue }
            let candidates = activeSession.loggedSets
                .filter { $0.plannedItemID == item.id }
                .sorted { $0.date > $1.date }
            let prior = history.priorSets(exerciseID: exerciseID)
            for current in candidates {
                let previous = current.isTempoEntry
                    ? prior.first { $0.isTempoEntry && $0.side == current.side }
                    : history.lastExposure(exerciseID: exerciseID)
                guard let win = LiveTrainingAchievementEngine.win(
                    current: current,
                    previous: previous,
                    history: prior
                ) else { continue }
                celebratedExerciseIDs.insert(exerciseID)
                liveWin = win
                liveWinItemID = item.id
                liveWinSequence &+= 1
                return
            }
        }
    }
}
