import Foundation
import SwiftData
import WorkoutCore

public enum TrainingAchievementKind: String, Sendable, CaseIterable {
    case heavierLoad
    case moreReps
    case lessAssistance
    case repRangeRecord
    case durationRecord
    case mobilityRecord
    case heaviestLoad
    case estimatedStrength
    case leastAssistance
    case sessionDensity
    case allTargets
    /// The first logged set of an exercise the athlete has no history for.
    case firstTime
}

/// A fact worth celebrating. The identity is deterministic so the same
/// achievement can be rendered live, at completion, and in history without
/// inventing a second UI-specific record vocabulary.
public struct TrainingAchievement: Identifiable, Equatable, Sendable {
    public var id: String
    public var kind: TrainingAchievementKind
    public var exerciseID: String?
    public var title: String
    public var detail: String

    public init(
        id: String? = nil,
        kind: TrainingAchievementKind,
        exerciseID: String? = nil,
        title: String,
        detail: String
    ) {
        self.id = id ?? "\(kind.rawValue)|\(exerciseID ?? "workout")"
        self.kind = kind
        self.exerciseID = exerciseID
        self.title = title
        self.detail = detail
    }
}

public struct WorkoutTargetAttainment: Equatable, Sendable {
    public var achieved: Int
    public var prescribed: Int

    public var completedEveryTarget: Bool { prescribed > 0 && achieved == prescribed }

    public init(achieved: Int, prescribed: Int) {
        self.achieved = achieved
        self.prescribed = prescribed
    }
}

public struct CompletedWorkoutWins: Sendable {
    /// The concrete movement comparisons behind the summary. Keeping the
    /// evidence here lets completion and history explain every improvement
    /// instead of presenting an untraceable count.
    public var improvedMovements: [CompletedExerciseProgress]
    public var improvedMovementCount: Int { improvedMovements.count }
    public var targets: WorkoutTargetAttainment
    public var highlights: [TrainingAchievement]
    public var rhythm: TrainingRhythmSummary?

    public var isEmpty: Bool {
        improvedMovementCount == 0
            && targets.prescribed == 0
            && highlights.isEmpty
            && (rhythm?.plannedThisWeek ?? 0) == 0
    }

    public init(
        improvedMovements: [CompletedExerciseProgress],
        targets: WorkoutTargetAttainment,
        highlights: [TrainingAchievement],
        rhythm: TrainingRhythmSummary?
    ) {
        self.improvedMovements = improvedMovements
        self.targets = targets
        self.highlights = highlights
        self.rhythm = rhythm
    }
}

public struct RepRangeLoadRecord: Identifiable, Equatable, Sendable {
    public var id: Int { reps }
    public var reps: Int
    public var load: Double
}

public struct RepsAtLoadRecord: Identifiable, Equatable, Sendable {
    public var id: String { "\(load)|\(reps)" }
    public var load: Double
    public var reps: Int
}

public struct ExercisePersonalRecordBook: Equatable, Sendable {
    public var heaviestLoad: Double?
    public var repRangeLoads: [RepRangeLoadRecord]
    public var repsAtLoads: [RepsAtLoadRecord]
    public var estimatedStrength: Double?
    public var leastAssistance: Double?
    public var bestControlledDuration: Double?

    public var isEmpty: Bool {
        heaviestLoad == nil
            && repRangeLoads.isEmpty
            && repsAtLoads.isEmpty
            && estimatedStrength == nil
            && leastAssistance == nil
            && bestControlledDuration == nil
    }
}

public enum ExercisePersonalRecordEngine {
    public static func records(
        sets: [LoggedSet],
        bodyWeightEntries: [BodyWeightEntry],
        unit: WeightUnit = .current
    ) -> ExercisePersonalRecordBook {
        let completed = sets.filter { $0.reps > 0 }
        // A timed hold's number is seconds: it has a duration record, never
        // a rep record.
        let counted = completed.filter { !$0.isDurationBased }
        let bodyWeightLookup = BodyWeightLookup(entries: bodyWeightEntries)
        let loads = completed.map { $0.totalLoad(in: unit) }.filter { $0 > 0 }
        let repRangeLoads = [5, 8, 10].compactMap { reps -> RepRangeLoadRecord? in
            guard let load = counted
                .filter({ $0.reps == reps })
                .map({ $0.totalLoad(in: unit) })
                .filter({ $0 > 0 })
                .max() else { return nil }
            return RepRangeLoadRecord(reps: reps, load: load)
        }
        let groupedByLoad = Dictionary(grouping: counted.filter { $0.totalLoad(in: unit) > 0 }) {
            Int(($0.totalLoad(in: unit) * 100).rounded())
        }
        let repsAtLoads = groupedByLoad.values.compactMap { loadSets -> RepsAtLoadRecord? in
            guard let sample = loadSets.first, let reps = loadSets.map(\.reps).max() else { return nil }
            return RepsAtLoadRecord(load: sample.totalLoad(in: unit), reps: reps)
        }
        .sorted { lhs, rhs in lhs.load == rhs.load ? lhs.reps > rhs.reps : lhs.load > rhs.load }

        let estimatedStrength = completed.compactMap { set in
            set.estimatedProgress1RM(bodyWeight: bodyWeightLookup.weight(for: set.date))
        }.max().map { unit.fromKg($0) }
        let leastAssistance = completed
            .filter(\.isAssistedBodyweightMovement)
            .map { $0.assistanceLoad(in: unit) }
            .min()
        let duration = completed.compactMap(\.averageRecordedDuration).max()
            ?? completed.filter(\.isDurationBased).map { Double($0.reps) }.max()
        return ExercisePersonalRecordBook(
            heaviestLoad: loads.max(),
            repRangeLoads: repRangeLoads,
            repsAtLoads: Array(repsAtLoads.prefix(3)),
            estimatedStrength: estimatedStrength,
            leastAssistance: leastAssistance,
            bestControlledDuration: duration
        )
    }
}

/// Pure comparisons used while a workout is active. The caller supplies
/// prior facts; this type never fetches or mutates persistence.
public enum LiveTrainingAchievementEngine {
    public static func win(
        current: LoggedSet,
        previous: LoggedSet?,
        history: [LoggedSet],
        unit: WeightUnit = .current
    ) -> TrainingAchievement? {
        guard current.reps > 0 else { return nil }

        if !history.contains(where: { $0.reps > 0 }) {
            return TrainingAchievement(
                kind: .firstTime,
                exerciseID: current.exerciseID,
                title: "First time",
                detail: current.exerciseName
            )
        }

        if current.isTempoEntry {
            guard let duration = current.averageRecordedDuration else { return nil }
            let priorBest = history
                .filter { $0.isTempoEntry && $0.side == current.side }
                .compactMap(\.averageRecordedDuration)
                .max()
            guard let priorBest, duration > priorBest + 0.05 else { return nil }
            return TrainingAchievement(
                kind: .mobilityRecord,
                exerciseID: current.exerciseID,
                title: "Mobility record",
                detail: "\(current.exerciseName) · avg \(Format.compact(duration, decimals: 1)) sec"
            )
        }

        let assistance = current.assistanceLoad(in: unit)
        if current.isAssistedBodyweightMovement,
           let previous,
           previous.isAssistedBodyweightMovement {
            let priorAssistance = previous.assistanceLoad(in: unit)
            let delta = priorAssistance - assistance
            if delta > 0.01, current.reps >= previous.reps {
                return TrainingAchievement(
                    kind: .lessAssistance,
                    exerciseID: current.exerciseID,
                    title: "Less assistance",
                    detail: "\(current.exerciseName) · \(Format.compact(delta)) \(unit.label) less"
                )
            }
        }

        if current.isDurationBased {
            let priorBest = history.filter(\.isDurationBased).map(\.reps).max()
            if let priorBest, current.reps > priorBest {
                return TrainingAchievement(
                    kind: .durationRecord,
                    exerciseID: current.exerciseID,
                    title: "Duration record",
                    detail: "\(current.exerciseName) · \(current.reps) sec"
                )
            }
            return nil
        }

        let currentLoad = current.totalLoad(in: unit)
        if [5, 8, 10].contains(current.reps) {
            let priorBestAtRange = history
                .filter { $0.reps == current.reps }
                .map { $0.totalLoad(in: unit) }
                .max()
            if let priorBestAtRange, currentLoad > priorBestAtRange + 0.01 {
                return TrainingAchievement(
                    kind: .repRangeRecord,
                    exerciseID: current.exerciseID,
                    title: "Best \(current.reps)-rep set",
                    detail: "\(current.exerciseName) · \(Format.compact(currentLoad)) \(unit.label)"
                )
            }
        }

        guard let previous else { return nil }
        let previousLoad = previous.totalLoad(in: unit)
        if currentLoad > previousLoad + 0.01, current.reps >= previous.reps {
            return TrainingAchievement(
                kind: .heavierLoad,
                exerciseID: current.exerciseID,
                title: "Load improved",
                detail: "\(current.exerciseName) · +\(Format.compact(currentLoad - previousLoad)) \(unit.label)"
            )
        }
        if abs(currentLoad - previousLoad) < 0.01, current.reps > previous.reps {
            return TrainingAchievement(
                kind: .moreReps,
                exerciseID: current.exerciseID,
                title: "Rep progress",
                detail: "\(current.exerciseName) · +\(current.reps - previous.reps) reps"
            )
        }
        return nil
    }
}

@MainActor
public enum TrainingAchievementEngine {
    public static func completedWins(
        session: WorkoutSession,
        targetSnapshots: [SessionTargetSnapshot],
        comparisons: [CompletedExerciseProgress],
        context: ModelContext,
        programStore: ProgramProgressStore = .shared,
        unit: WeightUnit = .current
    ) -> CompletedWorkoutWins {
        let targets = targetAttainment(session: session, snapshots: targetSnapshots)
        var records = personalRecords(session: session, context: context, unit: unit)
        if targets.completedEveryTarget,
           !previousSessionCompletedEveryTarget(session: session, context: context) {
            records.append(TrainingAchievement(
                kind: .allTargets,
                title: "Every target achieved",
                detail: "\(targets.achieved) of \(targets.prescribed) prescribed targets"
            ))
        }
        let allSessions = (try? context.fetch(FetchDescriptor<WorkoutSession>())) ?? []
        let category = WorkoutCategory(rawValue: session.workoutCategoryRawValue)
        let rhythm = category.map {
            TrainingRhythmEngine.summary(
                category: $0,
                asOf: session.date,
                sessions: allSessions,
                programStore: programStore
            )
        }
        return CompletedWorkoutWins(
            improvedMovements: comparisons.filter { $0.outcome == .improved },
            targets: targets,
            highlights: Array(records.prefix(6)),
            rhythm: rhythm
        )
    }

    public static func targetAttainment(
        session: WorkoutSession,
        snapshots: [SessionTargetSnapshot]
    ) -> WorkoutTargetAttainment {
        let setsByItem = Dictionary(grouping: session.loggedSets, by: { $0.plannedItemID })
        let prescribed = snapshots.filter { $0.effortValue != nil || $0.loadValue != nil }
        let achievedCount = prescribed.filter { snapshot in
            guard let actuals = setsByItem[snapshot.plannedItemID] else { return false }
            return actuals.contains { targetIsAchieved(snapshot: snapshot, with: $0) }
        }.count
        return WorkoutTargetAttainment(achieved: achievedCount, prescribed: prescribed.count)
    }

    public static func personalRecords(
        session: WorkoutSession,
        context: ModelContext,
        unit: WeightUnit = .current
    ) -> [TrainingAchievement] {
        let currentByExercise = Dictionary(grouping: session.loggedSets.filter { $0.reps > 0 }, by: \.exerciseID)
        var records: [TrainingAchievement] = []
        var firstTimeSets: [LoggedSet] = []

        for (exerciseID, currentSets) in currentByExercise {
            let history = priorSets(exerciseID: exerciseID, before: session.date, context: context)
                .filter { $0.reps > 0 }
            guard let sample = currentSets.min(by: { $0.date < $1.date }) else { continue }
            guard !history.isEmpty else {
                firstTimeSets.append(sample)
                continue
            }

            let currentLoads = currentSets.map { $0.totalLoad(in: unit) }
            let priorLoads = history.map { $0.totalLoad(in: unit) }
            if let currentBest = currentLoads.max(), let priorBest = priorLoads.max(), currentBest > priorBest + 0.01 {
                records.append(TrainingAchievement(
                    kind: .heaviestLoad,
                    exerciseID: exerciseID,
                    title: "Heaviest load",
                    detail: "\(sample.exerciseName) · \(Format.compact(currentBest)) \(unit.label)"
                ))
            }

            for reps in [5, 8, 10] where !sample.isDurationBased {
                guard let currentBest = currentSets.filter({ $0.reps == reps }).map({ $0.totalLoad(in: unit) }).max(),
                      let priorBest = history.filter({ $0.reps == reps }).map({ $0.totalLoad(in: unit) }).max(),
                      currentBest > priorBest + 0.01 else { continue }
                records.append(TrainingAchievement(
                    id: "repRange|\(exerciseID)|\(reps)",
                    kind: .repRangeRecord,
                    exerciseID: exerciseID,
                    title: "Best \(reps)-rep load",
                    detail: "\(sample.exerciseName) · \(Format.compact(currentBest)) \(unit.label)"
                ))
            }

            if let repRecord = mostRepsAtSameLoad(current: currentSets, history: history, unit: unit) {
                records.append(TrainingAchievement(
                    kind: .moreReps,
                    exerciseID: exerciseID,
                    title: sample.isDurationBased ? "Longest hold at this load" : "Most reps at this load",
                    detail: "\(sample.exerciseName) · \(repRecord.reps)\(sample.isDurationBased ? " sec" : "") at \(Format.compact(repRecord.load)) \(unit.label)"
                ))
            }

            let currentStrength = currentSets.compactMap { set in
                set.estimatedProgress1RM(bodyWeight: bodyWeight(for: set.date, context: context))
            }.max()
            let priorStrength = history.compactMap { set in
                set.estimatedProgress1RM(bodyWeight: bodyWeight(for: set.date, context: context))
            }.max()
            if let currentStrength, let priorStrength, currentStrength > priorStrength * 1.005 {
                records.append(TrainingAchievement(
                    kind: .estimatedStrength,
                    exerciseID: exerciseID,
                    title: "Estimated strength",
                    detail: "\(sample.exerciseName) · +\(Int((((currentStrength / priorStrength) - 1) * 100).rounded()))%"
                ))
            }

            let currentAssistance = currentSets.filter(\.isAssistedBodyweightMovement).map { $0.assistanceLoad(in: unit) }.min()
            let priorAssistance = history.filter(\.isAssistedBodyweightMovement).map { $0.assistanceLoad(in: unit) }.min()
            if let currentAssistance, let priorAssistance, currentAssistance < priorAssistance - 0.01 {
                records.append(TrainingAchievement(
                    kind: .leastAssistance,
                    exerciseID: exerciseID,
                    title: "Least assistance",
                    detail: "\(sample.exerciseName) · \(Format.compact(currentAssistance)) \(unit.label)"
                ))
            }

            let currentDuration = currentSets.compactMap(\.averageRecordedDuration).max()
                ?? currentSets.filter(\.isDurationBased).map { Double($0.reps) }.max()
            let priorDuration = history.compactMap(\.averageRecordedDuration).max()
                ?? history.filter(\.isDurationBased).map { Double($0.reps) }.max()
            if let currentDuration, let priorDuration, currentDuration > priorDuration + 0.05 {
                records.append(TrainingAchievement(
                    kind: currentSets.contains(where: \.isTempoEntry) ? .mobilityRecord : .durationRecord,
                    exerciseID: exerciseID,
                    title: currentSets.contains(where: \.isTempoEntry) ? "Best controlled duration" : "Duration record",
                    detail: "\(sample.exerciseName) · \(Format.compact(currentDuration, decimals: 1)) sec"
                ))
            }
        }

        if let density = densityRecord(session: session, context: context) {
            records.append(density)
        }
        if let firstTime = firstTimeRecord(firstTimeSets) {
            records.insert(firstTime, at: 0)
        }
        return deduplicated(records)
    }

    /// One row however many moves are new, so the first day of a program
    /// reads as one win rather than a wall of them.
    private static func firstTimeRecord(_ firstSets: [LoggedSet]) -> TrainingAchievement? {
        let names = firstSets.sorted { $0.date < $1.date }.map(\.exerciseName)
        guard let first = names.first else { return nil }
        if names.count == 1 {
            return TrainingAchievement(
                kind: .firstTime,
                exerciseID: firstSets.first?.exerciseID,
                title: "First \(first)",
                detail: "A new move in your log"
            )
        }
        let shown = names.prefix(4).joined(separator: " · ")
        let extra = names.count > 4 ? " · +\(names.count - 4) more" : ""
        return TrainingAchievement(
            kind: .firstTime,
            title: "\(names.count) first-time moves",
            detail: shown + extra
        )
    }

    private static func targetIsAchieved(snapshot: SessionTargetSnapshot, with actual: LoggedSet) -> Bool {
        if let effort = snapshot.effortValue, Double(actual.reps) + 0.001 < effort { return false }
        guard let load = snapshot.loadValue else { return true }
        let unit = WeightUnit(rawValue: snapshot.loadUnitRawValue) ?? .current
        if snapshot.loadFieldID == SessionTargetSnapshot.relativeExternalLoadFieldID {
            let actualExternal = actual.totalLoad(in: unit) - actual.assistanceLoad(in: unit)
            return actualExternal + 0.01 >= load
        }
        let actualLoad = snapshot.loadFieldID.flatMap { fieldID in
            actual.fields.first { $0.id == fieldID }?.weightValue?.value(in: unit)
        } ?? actual.totalLoad(in: unit)
        if snapshot.loadFieldID == LoggedSetField.assistanceLoadID {
            return actualLoad <= load + 0.01
        }
        return actualLoad + 0.01 >= load
    }

    private static func priorSets(exerciseID: String, before date: Date, context: ModelContext) -> [LoggedSet] {
        var descriptor = FetchDescriptor<LoggedSet>(
            predicate: #Predicate { $0.exerciseID == exerciseID && $0.date < date },
            sortBy: [SortDescriptor(\.date, order: .reverse)]
        )
        descriptor.fetchLimit = 500
        return (try? context.fetch(descriptor)) ?? []
    }

    private static func mostRepsAtSameLoad(
        current: [LoggedSet],
        history: [LoggedSet],
        unit: WeightUnit
    ) -> (reps: Int, load: Double)? {
        current.compactMap { set -> (Int, Double)? in
            let load = set.totalLoad(in: unit)
            guard load > 0 else { return nil }
            let priorBest = history
                .filter { abs($0.totalLoad(in: unit) - load) < 0.01 }
                .map(\.reps)
                .max()
            guard let priorBest, set.reps > priorBest else { return nil }
            return (set.reps, load)
        }.max { $0.0 < $1.0 }
    }

    private static func bodyWeight(for date: Date, context: ModelContext) -> LoggedWeight? {
        let entries = (try? context.fetch(FetchDescriptor<BodyWeightEntry>(sortBy: [SortDescriptor(\.date)]))) ?? []
        return BodyWeightLookup(entries: entries).weight(for: date)
    }

    private static func densityRecord(session: WorkoutSession, context: ModelContext) -> TrainingAchievement? {
        guard session.durationSeconds >= 5 * 60, session.hardSetCount > 0 else { return nil }
        let density = Double(session.hardSetCount) / (Double(session.durationSeconds) / 60)
        let planID = session.planID
        let date = session.date
        var descriptor = FetchDescriptor<WorkoutSession>(
            predicate: #Predicate { $0.planID == planID && $0.date < date && $0.isComplete }
        )
        descriptor.fetchLimit = 100
        let priorBest = ((try? context.fetch(descriptor)) ?? [])
            .filter { $0.durationSeconds >= 5 * 60 && $0.hardSetCount > 0 }
            .map { Double($0.hardSetCount) / (Double($0.durationSeconds) / 60) }
            .max()
        guard let priorBest, density > priorBest * 1.02 else { return nil }
        return TrainingAchievement(
            kind: .sessionDensity,
            title: "Best session density",
            detail: "\(Format.compact(density, decimals: 1)) work sets per minute"
        )
    }

    private static func previousSessionCompletedEveryTarget(session: WorkoutSession, context: ModelContext) -> Bool {
        let planID = session.planID
        let date = session.date
        var descriptor = FetchDescriptor<WorkoutSession>(
            predicate: #Predicate { $0.planID == planID && $0.date < date && $0.isComplete },
            sortBy: [SortDescriptor(\.date, order: .reverse)]
        )
        descriptor.fetchLimit = 1
        guard let prior = try? context.fetch(descriptor).first else { return false }
        let priorID = prior.id
        let snapshots = (try? context.fetch(FetchDescriptor<SessionTargetSnapshot>(
            predicate: #Predicate { $0.sessionID == priorID }
        ))) ?? []
        return targetAttainment(session: prior, snapshots: snapshots).completedEveryTarget
    }

    private static func deduplicated(_ records: [TrainingAchievement]) -> [TrainingAchievement] {
        var seen = Set<String>()
        return records.filter { seen.insert($0.id).inserted }
    }
}
