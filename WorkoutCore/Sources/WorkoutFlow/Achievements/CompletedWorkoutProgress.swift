import Foundation
import SwiftData
import WorkoutCore

public enum WorkoutProgressOutcome: String, Sendable {
    case improved
    case matched
    case declined
    case firstExposure
}

public struct CompletedExerciseProgress: Identifiable, Sendable {
    public var id: String { exerciseID }
    public var exerciseID: String
    public var exerciseName: String
    public var actualText: String
    public var targetText: String?
    public var targetResultText: String?
    public var previousText: String?
    public var progressText: String
    public var outcome: WorkoutProgressOutcome
}

@MainActor
public enum CompletedWorkoutProgressEngine {
    public static func comparisons(
        session: WorkoutSession,
        targetSnapshots: [SessionTargetSnapshot],
        context: ModelContext,
        unit: WeightUnit = .current
    ) -> [CompletedExerciseProgress] {
        let sessionSets = session.loggedSets.filter { !$0.isTempoEntry && $0.reps > 0 }
        let grouped = Dictionary(grouping: sessionSets, by: \.exerciseID)
        let history = HistoryService(modelContext: context)

        return grouped.values.compactMap { currentSets in
            guard let current = topSet(in: currentSets) else { return nil }
            let previousCandidates = priorSessionSets(
                exerciseID: current.exerciseID,
                before: session.date,
                excluding: session.id,
                context: context
            )
            let previous = topSet(in: previousCandidates)
            let snapshot = current.plannedItemID.flatMap { plannedItemID in
                targetSnapshots.first { $0.plannedItemID == plannedItemID }
            } ?? targetSnapshots.first { $0.exerciseID == current.exerciseID }
            let comparison = progress(current: current, previous: previous, history: history, unit: unit)
            return CompletedExerciseProgress(
                exerciseID: current.exerciseID,
                exerciseName: current.exerciseName,
                actualText: current.displayResultText(unit: unit, decimals: 0),
                targetText: snapshot.map(targetText),
                targetResultText: snapshot.map { targetResult(snapshot: $0, actual: current) },
                previousText: previous?.displayResultText(unit: unit, decimals: 0),
                progressText: comparison.text,
                outcome: comparison.outcome
            )
        }.sorted { $0.exerciseName < $1.exerciseName }
    }

    private static func priorSessionSets(
        exerciseID: String,
        before date: Date,
        excluding sessionID: String,
        context: ModelContext
    ) -> [LoggedSet] {
        var descriptor = FetchDescriptor<LoggedSet>(
            predicate: #Predicate { $0.exerciseID == exerciseID && $0.date < date },
            sortBy: [SortDescriptor(\.date, order: .reverse)]
        )
        descriptor.fetchLimit = 80
        let eligible = ((try? context.fetch(descriptor)) ?? []).filter {
            $0.round?.session?.id != sessionID && $0.contributesToHardSetVolume
        }
        guard let priorSessionID = eligible.first?.round?.session?.id else { return eligible.prefix(1).map { $0 } }
        return eligible.filter { $0.round?.session?.id == priorSessionID }
    }

    /// Uses the same top-set contract that drives the next workout's target.
    /// e1RM is useful for trend charts, but it must not let a lighter,
    /// higher-rep opening set replace the session's heaviest completed set
    /// in the post-workout summary.
    private static func topSet(in sets: [LoggedSet]) -> LoggedSet? {
        guard let sample = sets.first else { return nil }
        let declaredType = Catalog.exercise(id: sample.exerciseID)?.progressionType
        let progressionType: ExerciseProgressionType
        if let declaredType, declaredType != .none {
            progressionType = declaredType
        } else if sample.isAssistedBodyweightMovement {
            progressionType = .assistance
        } else if sample.totalLoad(in: .kg) > 0 {
            progressionType = .load
        } else {
            progressionType = .effort
        }
        let candidates = sets.map {
            ProgressionSetCandidate(
                load: $0.totalLoad(in: .current),
                assistance: $0.assistanceLoad(in: .current),
                effort: Double($0.reps)
            )
        }
        guard let index = ExerciseProgression.topSetIndex(
            in: candidates,
            type: progressionType
        ) else {
            return nil
        }
        return sets[index]
    }

    private static func score(_ set: LoggedSet, history: HistoryService) -> Double {
        if let estimate = set.estimatedProgress1RM(bodyWeight: history.bodyWeight(for: set.date)) { return estimate }
        if set.contributesToLoadedDurationProgress { return set.loadDurationScoreKgSeconds }
        return Double(set.reps)
    }

    private static func progress(
        current: LoggedSet,
        previous: LoggedSet?,
        history: HistoryService,
        unit: WeightUnit
    ) -> (text: String, outcome: WorkoutProgressOutcome) {
        guard let previous else { return ("First time", .firstExposure) }
        let currentAssistance = current.assistanceLoad(in: unit)
        let priorAssistance = previous.assistanceLoad(in: unit)
        if currentAssistance > 0 || priorAssistance > 0 {
            let delta = priorAssistance - currentAssistance
            if delta > 0, current.reps >= previous.reps {
                return ("\(Format.compact(delta)) \(unit.label) less assistance", .improved)
            }
        }
        let currentLoad = current.totalLoad(in: unit)
        let priorLoad = previous.totalLoad(in: unit)
        if currentLoad > priorLoad, current.reps >= previous.reps {
            let held = current.isDurationBased ? "for the same time or longer" : "at the same or more reps"
            return ("+\(Format.compact(currentLoad - priorLoad)) \(unit.label) \(held)", .improved)
        }
        if currentLoad == priorLoad, current.reps > previous.reps {
            return ("+\(current.reps - previous.reps) \(current.effortLabel) at the same load", .improved)
        }
        let currentScore = score(current, history: history)
        let priorScore = score(previous, history: history)
        guard priorScore > 0 else { return ("First time", .firstExposure) }
        let percent = ((currentScore / priorScore) - 1) * 100
        if percent > 0.5 { return ("Estimated performance +\(Int(percent.rounded()))%", .improved) }
        if percent < -0.5 { return ("Estimated performance \(Int(percent.rounded()))%", .declined) }
        return ("Matched previous performance", .matched)
    }

    private static func targetText(_ snapshot: SessionTargetSnapshot) -> String {
        var parts: [String] = []
        let loadUnit = (WeightUnit(rawValue: snapshot.loadUnitRawValue) ?? .current)
            .label(for: Catalog.exercise(id: snapshot.exerciseID))
        if let load = snapshot.loadValue {
            if snapshot.loadFieldID == SessionTargetSnapshot.relativeExternalLoadFieldID {
                if load < 0 {
                    parts.append("assist \(Format.compact(abs(load))) \(loadUnit)")
                } else if load > 0 {
                    parts.append("added \(Format.compact(load)) \(loadUnit)")
                } else {
                    parts.append("bodyweight")
                }
            } else {
                parts.append("\(Format.compact(load)) \(loadUnit)")
            }
        }
        if let effort = snapshot.effortValue {
            parts.append("\(Format.compact(effort)) \(snapshot.effortUnitLabel)")
        }
        return parts.joined(separator: " × ")
    }

    private static func targetResult(snapshot: SessionTargetSnapshot, actual: LoggedSet) -> String {
        if let targetLoad = snapshot.loadValue {
            let targetUnit = WeightUnit(rawValue: snapshot.loadUnitRawValue) ?? .current
            if snapshot.loadFieldID == SessionTargetSnapshot.relativeExternalLoadFieldID {
                let actualExternal = actual.totalLoad(in: targetUnit) - actual.assistanceLoad(in: targetUnit)
                if actualExternal < targetLoad {
                    return "Used \(Format.compact(targetLoad - actualExternal)) less relative load than target"
                }
            } else {
                let actualLoad = snapshot.loadFieldID.flatMap { fieldID in
                    actual.fields.first { $0.id == fieldID }?.weightValue?.value(in: targetUnit)
                } ?? actual.totalLoad(in: targetUnit)
                if snapshot.loadFieldID == LoggedSetField.assistanceLoadID, actualLoad > targetLoad {
                    return "Used \(Format.compact(actualLoad - targetLoad)) more assistance than target"
                }
                if snapshot.loadFieldID != LoggedSetField.assistanceLoadID, actualLoad > 0, actualLoad < targetLoad {
                    return "Used \(Format.compact(targetLoad - actualLoad)) less load than target"
                }
            }
        }
        guard let effort = snapshot.effortValue else { return "Target recorded" }
        let delta = Double(actual.reps) - effort
        if delta > 0 {
            // A coach's weight is not the logbook, so nothing is "beaten".
            let lead = snapshot.sourceRawValue == "prescribed" ? "Above" : "Beat"
            return "\(lead) target by \(Format.compact(delta))"
        }
        if delta == 0 { return "Matched target" }
        return "Below target by \(Format.compact(abs(delta)))"
    }
}
