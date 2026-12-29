import Foundation
import SwiftData
import WorkoutCore

/// The engine's ONE write path into SwiftData — session rows, rounds,
/// sets, mobility entries, cardio logs, activity timings, and the
/// resume-or-reap rule.
@MainActor
public final class SessionRecorder {
    public var modelContext: ModelContext?
    public var persistenceError: String?
    let clock: WorkoutClock
    var saveOperation: @MainActor (ModelContext) throws -> Void = { try $0.save() }

    public init(clock: WorkoutClock, modelContext: ModelContext? = nil) {
        self.clock = clock
        self.modelContext = modelContext
    }

    @discardableResult
    func save(action: String) -> Bool {
        guard let modelContext else { return true }
        do {
            try saveOperation(modelContext)
            return true
        } catch {
            persistenceError = "\(action): \(error.localizedDescription)"
            return false
        }
    }

    // MARK: - Session lifecycle

    /// Inserts the session row a fresh start writes into. `nil` when
    /// there's no store (watch/previews) — the session still runs.
    public func beginSession(plan: SessionPlan, startedAt: Date) -> WorkoutSession? {
        guard let modelContext else { return nil }
        let session = WorkoutSession(date: startedAt, plan: plan)
        modelContext.insert(session)
        guard save(action: "Could not start workout") else {
            modelContext.rollback()
            return nil
        }
        return session
    }

    public func persistTargetSnapshots(_ snapshots: [SessionTargetSnapshot]) -> Bool {
        guard let modelContext else { return true }
        snapshots.forEach(modelContext.insert)
        guard save(action: "Could not save workout targets") else {
            modelContext.rollback()
            return false
        }
        return true
    }

    public func finalize(_ session: WorkoutSession, durationSeconds: Int, endedEarly: Bool) -> Bool {
        session.durationSeconds = durationSeconds
        session.endedEarly = endedEarly
        session.isComplete = true
        guard save(action: "Could not save workout") else {
            modelContext?.rollback()
            return false
        }
        return true
    }

    public func discard(_ session: WorkoutSession) -> Bool {
        modelContext?.delete(session)
        guard save(action: "Could not discard workout") else {
            modelContext?.rollback()
            return false
        }
        return true
    }

    public func setNote(_ note: String, on session: WorkoutSession) {
        let trimmed = note.trimmingCharacters(in: .whitespacesAndNewlines)
        session.note = trimmed.isEmpty ? nil : trimmed
        save(action: "Could not save session note")
    }

    // MARK: - Rounds and sets

    /// Persists one stations round: a `WorkoutRound` holding one
    /// `LoggedSet` per confirmed item.
    public func persistStationsRound(
        storageRound: Int,
        startedAt: Date,
        session: WorkoutSession,
        sets: [(item: PlannedItem, exercise: Exercise?, entry: EntryState, fields: [ExerciseLoadInput])],
        at date: Date? = nil
    ) -> Bool {
        guard let modelContext, !sets.isEmpty else { return true }
        let completedAt = date ?? clock.now()
        let round = WorkoutRound(roundNumber: storageRound, startedAt: startedAt)
        round.finish(at: completedAt)
        round.session = session
        session.rounds.append(round)

        for record in sets {
            let trimmedNote = record.entry.note.trimmingCharacters(in: .whitespacesAndNewlines)
            // A per-side stopwatch hold is two rows, one per side, each
            // with that side's own seconds; everything else is one row.
            var rows: [(side: ExerciseSide?, entry: EntryState)] = [(nil, record.entry)]
            if let left = record.entry.leftEffort, let right = record.entry.rightEffort,
               record.entry.effort == min(left, right) {
                rows = [(.left, left), (.right, right)].map { side, seconds in
                    var sided = record.entry
                    sided.effort = seconds
                    return (side, sided)
                }
            }
            for row in rows {
                let set = makeLoggedSet(
                    date: completedAt,
                    item: record.item,
                    exercise: record.exercise,
                    fields: loggedFields(
                        entry: row.entry,
                        loadFields: record.fields,
                        effortUnit: record.exercise?.effortUnit ?? .reps,
                        grip: record.item.grip,
                        progressionOptionID: record.entry.progressionOptionID
                    ),
                    note: trimmedNote.isEmpty ? nil : trimmedNote,
                    side: row.side
                )
                set.round = round
                round.sets.append(set)
                modelContext.insert(set)
            }
        }
        modelContext.insert(round)
        guard save(action: "Could not save giant set") else {
            modelContext.rollback()
            return false
        }
        return true
    }

    // MARK: - Circuit items

    /// Persists one tempo item's outcome into the one ledger: per-side
    /// `LoggedSet` rows with side/targetReps/measurement columns, placed
    /// in the item's storage round — created on the round's first drill,
    /// reused by the rest.
    ///
    /// `measuredTempo` is the runner state whose timer actually ran; its
    /// held seconds become each row's `heldSeconds`. Pass `nil` for a
    /// manual ✓ on a drill that never started: the passes are the
    /// athlete's assertion and nothing was measured. A drill whose timer
    /// ran but finished no pass (skipped or ended mid-first-rep) still
    /// writes its row with 0 passes, so the held time is not lost.
    public func persistTempoItem(
        item: PlannedItem,
        exercise: Exercise,
        entry: EntryState,
        completedPasses: Int,
        totalPasses: Int,
        recordedDurations: [Int],
        measuredTempo: TempoState?,
        storageRound: Int,
        roundStartedAt: Date,
        session: WorkoutSession,
        at date: Date? = nil
    ) -> Bool {
        let date = date ?? clock.now()
        let sets = tempoSets(
            item: item,
            exercise: exercise,
            entry: entry,
            completedPasses: completedPasses,
            totalPasses: totalPasses,
            recordedDurations: recordedDurations,
            measuredTempo: measuredTempo,
            date: date
        )
        return insert(
            sets,
            at: date,
            storageRound: storageRound,
            roundStartedAt: roundStartedAt,
            session: session,
            failure: "Could not save exercise"
        )
    }

    /// Persists a fixed-duration item that is not cardio work (a stretch
    /// between strength rounds, or a rest-period stretch): one row whose
    /// `heldSeconds` is the time actually served, joined to the plan by
    /// `plannedItemID`. It reads as one pass of a one-pass drill, complete
    /// only when the whole prescribed duration was served.
    public func persistTimedHold(
        item: PlannedItem,
        exercise: Exercise,
        servedSeconds: Int,
        completed: Bool,
        storageRound: Int,
        roundStartedAt: Date,
        session: WorkoutSession,
        at date: Date? = nil
    ) -> Bool {
        guard servedSeconds > 0 else { return true }
        let date = date ?? clock.now()
        let set = makeLoggedSet(
            date: date,
            item: item,
            exercise: exercise,
            fields: [.number(id: LoggedSetField.repsID, label: "reps", value: completed ? 1 : 0)],
            targetReps: 1,
            heldSeconds: servedSeconds
        )
        return insert(
            [set],
            at: date,
            storageRound: storageRound,
            roundStartedAt: roundStartedAt,
            session: session,
            failure: "Could not save exercise"
        )
    }

    private func insert(
        _ sets: [LoggedSet],
        at date: Date,
        storageRound: Int,
        roundStartedAt: Date,
        session: WorkoutSession,
        failure: String
    ) -> Bool {
        guard let modelContext, !sets.isEmpty else { return true }
        let round = findOrCreateRound(number: storageRound, in: session, startedAt: roundStartedAt)
        round.finish(at: date)
        for set in sets {
            set.round = round
            round.sets.append(set)
            modelContext.insert(set)
        }
        guard save(action: failure) else {
            modelContext.rollback()
            return false
        }
        return true
    }

    private func findOrCreateRound(number: Int, in session: WorkoutSession, startedAt: Date) -> WorkoutRound {
        if let existing = session.rounds.first(where: { $0.roundNumber == number }) {
            return existing
        }
        let round = WorkoutRound(roundNumber: number, startedAt: startedAt)
        round.session = session
        session.rounds.append(round)
        modelContext?.insert(round)
        return round
    }

    /// Per-side fan-out — the logged split must always match what the
    /// athlete saw live (L/R sequencing mirrors `TempoRunner.sideLabel`).
    private func tempoSets(
        item: PlannedItem,
        exercise: Exercise,
        entry: EntryState,
        completedPasses: Int,
        totalPasses: Int,
        recordedDurations: [Int],
        measuredTempo: TempoState?,
        date: Date
    ) -> [LoggedSet] {
        let note = entry.note.trimmingCharacters(in: .whitespacesAndNewlines)
        let normalizedNote = note.isEmpty ? nil : note

        func measurementValue(for side: ExerciseSide?) -> Double? {
            guard let measurement = exercise.measurement else { return nil }
            let text: String
            if exercise.sides.isPerSide {
                text = side == .right ? entry.rightMeasurementText : entry.leftMeasurementText
            } else {
                text = entry.measurementText
            }
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, let value = Double(trimmed.replacingOccurrences(of: ",", with: "")) else { return nil }
            return value.clamped(to: measurement.range)
        }

        func makeSet(reps: Int, target: Int, side: ExerciseSide?, durations: [Int]) -> LoggedSet {
            var fields = exercise.load.compactMap { authoredField -> LoggedSetField? in
                var field = authoredField
                field.value = entry.loads[field.id] ?? 0
                return field.loggedField()
            }
            fields.append(.number(id: LoggedSetField.repsID, label: "reps", value: Double(reps)))
            fields.append(contentsOf: techniqueFields(grip: item.grip, progressionOptionID: entry.progressionOptionID))
            let value = measurementValue(for: side)
            return makeLoggedSet(
                date: date,
                item: item,
                exercise: exercise,
                fields: fields,
                recordedDurations: durations,
                note: normalizedNote,
                side: side,
                targetReps: target,
                measurementLabel: value == nil ? nil : exercise.measurement?.label,
                measurementValue: value,
                measurementUnit: value == nil ? nil : exercise.measurement?.unit,
                heldSeconds: measuredTempo?.heldSeconds(side: side)
            )
        }

        guard exercise.sides.isPerSide else {
            guard completedPasses > 0 || (measuredTempo?.heldSeconds ?? 0) > 0 else { return [] }
            return [makeSet(reps: completedPasses, target: totalPasses, side: nil, durations: recordedDurations)]
        }

        func passSide(_ pass: Int) -> ExerciseSide {
            TempoRunner.sideLabel(pass: pass, totalPasses: totalPasses, sides: exercise.sides) == "R" ? .right : .left
        }
        func count(_ upTo: Int, side: ExerciseSide) -> Int {
            guard upTo > 0 else { return 0 }
            return (1...upTo).filter { passSide($0) == side }.count
        }
        let adjustableSteps = exercise.tempo?.steps.filter {
            if case .adjustable = $0.timing { return true }
            return false
        }.count ?? 0
        func durations(for side: ExerciseSide) -> [Int] {
            guard adjustableSteps > 0 else { return [] }
            return recordedDurations.enumerated().compactMap { offset, duration in
                let pass = offset / adjustableSteps + 1
                return passSide(pass) == side ? duration : nil
            }
        }

        return ExerciseSide.allCases.compactMap { side in
            let completed = count(completedPasses, side: side)
            guard completed > 0 || (measuredTempo?.heldSeconds(side: side) ?? 0) > 0 else { return nil }
            return makeSet(
                reps: completed,
                target: count(totalPasses, side: side),
                side: side,
                durations: durations(for: side)
            )
        }
    }

    // MARK: - Cardio

    /// Persists every timed exercise walked this session as one
    /// `CardioSessionLog` — called once at session end.
    public func persistCardioLog(ledger: CardioLedger, session: WorkoutSession) {
        guard let modelContext, ledger.pendingDurationSeconds > 0 else { return }
        let average: Double? = ledger.pendingSamples.map(\.bpm).average
        let log = CardioSessionLog(
            date: session.date,
            planID: session.planID,
            workoutName: session.workoutName,
            totalDurationSeconds: ledger.pendingDurationSeconds,
            mainPhaseDurationSeconds: ledger.pendingDurationSeconds,
            averageHeartRate: average,
            activityKind: session.plan?.cardioActivityKind ?? .other,
            source: .iphone,
            readings: ledger.pendingReadings,
            heartRateSamples: ledger.pendingSamples
        )
        log.session = session
        session.cardioLogs.append(log)
        modelContext.insert(log)
        if let average {
            session.averageHeartRate = average
        }
    }

    /// Persists the watch feed for the whole workout. It deliberately
    /// lives on WorkoutSession rather than CardioSessionLog so strength
    /// and mobility telemetry never contributes conditioning minutes.
    public func persistHeartRate(samples: [HeartRateSample], session: WorkoutSession) {
        guard !samples.isEmpty else { return }
        session.heartRateSamples = samples
        session.averageHeartRate = samples.map(\.bpm).average
    }

    // MARK: - Activity timings

    /// Reverse the two timing changes made by a skip before subsequent work.
    /// Save first so a failure leaves both the walk and its timing ledger intact.
    func undoSkippedTiming(
        _ timing: WorkoutActivityTiming?,
        nextTiming: WorkoutActivityTiming?,
        resumedStartedAt: Date
    ) -> Bool {
        guard let modelContext else { return true }
        let session = timing?.session ?? nextTiming?.session
        let originalTimings = session?.activityTimings
        let originalStartedAt = timing?.startedAt
        let originalEndedAt = timing?.endedAt
        let originalDuration = timing?.durationSeconds
        let originalSkipped = timing?.skipped
        if let nextTiming {
            nextTiming.session?.activityTimings.removeAll { $0.id == nextTiming.id }
            modelContext.delete(nextTiming)
        }
        if let timing {
            timing.skipped = false
            timing.endedAt = nil
            timing.durationSeconds = 0
            timing.startedAt = resumedStartedAt
        }
        guard save(action: "Could not undo skipped step") else {
            modelContext.rollback()
            // SwiftData rollback does not reliably refresh already-observed
            // relationship arrays/scalars in memory. Keep the live objects
            // identical to their saved state so a retry is safe as well.
            if let originalTimings { session?.activityTimings = originalTimings }
            if let nextTiming { nextTiming.session = session }
            if let timing, let originalStartedAt, let originalDuration, let originalSkipped {
                timing.startedAt = originalStartedAt
                timing.endedAt = originalEndedAt
                timing.durationSeconds = originalDuration
                timing.skipped = originalSkipped
            }
            return false
        }
        return true
    }

    /// Opens (or resumes) the timing row for a step. Reuses an unclosed
    /// row for the same index after a relaunch.
    public func beginTiming(
        session: WorkoutSession,
        activityIndex: Int,
        kind: WorkoutActivityTimingKind,
        label: String,
        scheduledSeconds: Int?,
        startedAt: Date
    ) -> WorkoutActivityTiming? {
        guard let modelContext else { return nil }
        if let existing = session.activityTimings.first(where: {
            $0.activityIndex == activityIndex && $0.endedAt == nil
        }) {
            return existing
        }
        let timing = WorkoutActivityTiming(
            activityIndex: activityIndex,
            kind: kind,
            label: label,
            startedAt: startedAt,
            scheduledDurationSeconds: scheduledSeconds
        )
        timing.session = session
        session.activityTimings.append(timing)
        modelContext.insert(timing)
        guard save(action: "Could not save workout timing") else {
            modelContext.rollback()
            return nil
        }
        return timing
    }

    public func finishTiming(_ timing: WorkoutActivityTiming?, skipped: Bool) -> Bool {
        guard let timing else { return true }
        timing.finish(at: clock.now(), skipped: skipped)
        guard save(action: "Could not save workout timing") else {
            modelContext?.rollback()
            return false
        }
        return true
    }

    /// Removes specific rows — the partial-work rows a skip wrote, when
    /// that skip is undone. A round left empty goes with them.
    func removeLoggedSets(ids: Set<String>, from session: WorkoutSession) -> Bool {
        guard let modelContext, !ids.isEmpty else { return true }
        for round in session.rounds {
            let removed = round.sets.filter { ids.contains($0.id) }
            guard !removed.isEmpty else { continue }
            round.sets.removeAll { ids.contains($0.id) }
            removed.forEach(modelContext.delete)
            if round.sets.isEmpty {
                session.rounds.removeAll { $0.id == round.id }
                modelContext.delete(round)
            }
        }
        guard save(action: "Could not undo skipped step") else {
            modelContext.rollback()
            return false
        }
        return true
    }

    // MARK: - Editing persisted sets

    /// Rewrites a persisted set's load/reps/note in place — the
    /// "completed rows stay editable" contract.
    public func editLoggedSet(
        _ set: LoggedSet,
        loadValue: Double?,
        reps: Double?,
        note: String? = nil,
        clearNote: Bool = false
    ) {
        set.applyEdit(loadValue: loadValue, reps: reps, note: note, clearNote: clearNote)
        save(action: "Could not update logged set")
    }

    public func correctLoggedSets(
        _ sets: [LoggedSet],
        correction: LoggedSetCorrection,
        exercise: Exercise,
        session: WorkoutSession?,
        resolvedPlan: SessionPlan?
    ) -> Bool {
        for set in sets {
            set.applyEdit(
                fieldDrafts: correction.fieldDrafts(for: set.side),
                displayUnit: correction.displayUnit,
                note: correction.note
            )
            set.applyExerciseCorrection(exercise)
        }
        if let session, let resolvedPlan {
            session.plan = resolvedPlan
        }
        guard save(action: "Could not correct logged exercise") else {
            modelContext?.rollback()
            return false
        }
        return true
    }

    // MARK: - Shared field assembly

    func loggedFields(
        entry: EntryState,
        loadFields: [ExerciseLoadInput],
        effortUnit: ExerciseEffortUnit,
        grip: ExerciseGrip? = nil,
        progressionOptionID: String? = nil
    ) -> [LoggedSetField] {
        var fields: [LoggedSetField] = loadFields.compactMap { field in
            var live = field
            live.value = entry.loads[field.id] ?? 0
            return live.loggedField()
        }
        if entry.effort > 0 {
            fields.append(.number(id: LoggedSetField.repsID, label: effortUnit.inputLabel, value: entry.effort))
        }
        if let firstSet = entry.firstSetEffort, firstSet > 0 {
            fields.append(.number(id: LoggedSetField.firstSetRepsID, label: "first set", value: firstSet))
        }
        fields.append(contentsOf: techniqueFields(grip: grip, progressionOptionID: progressionOptionID))
        return fields
    }

    /// The technique columns both write paths append after load and effort.
    private func techniqueFields(grip: ExerciseGrip?, progressionOptionID: String?) -> [LoggedSetField] {
        var fields: [LoggedSetField] = []
        if let grip {
            fields.append(.text(id: LoggedSetField.gripID, label: "grip", value: grip.rawValue))
        }
        if let progressionOptionID {
            fields.append(.text(
                id: LoggedSetField.progressionOptionID,
                label: "progression",
                value: progressionOptionID
            ))
        }
        return fields
    }

    /// The ONE `LoggedSet` constructor: identity, pattern, and the body
    /// region snapshotted from the exercise at log time.
    private func makeLoggedSet(
        date: Date,
        item: PlannedItem,
        exercise: Exercise?,
        fields: [LoggedSetField],
        recordedDurations: [Int] = [],
        note: String? = nil,
        side: ExerciseSide? = nil,
        targetReps: Int? = nil,
        measurementLabel: String? = nil,
        measurementValue: Double? = nil,
        measurementUnit: String? = nil,
        heldSeconds: Int? = nil
    ) -> LoggedSet {
        LoggedSet(
            date: date,
            exerciseID: item.exerciseID ?? exercise?.id ?? "",
            exerciseName: exercise?.name ?? item.exerciseName ?? "",
            plannedItemID: item.id,
            patternID: exercise?.patternID ?? "",
            pattern: exercise?.pattern ?? "",
            fields: fields,
            recordedDurations: recordedDurations,
            note: note,
            side: side,
            targetReps: targetReps,
            measurementLabel: measurementLabel,
            measurementValue: measurementValue,
            measurementUnit: measurementUnit,
            heldSeconds: heldSeconds,
            regionID: exercise?.region?.rawValue
        )
    }
}

/// The storage↔display round mapping. Plans and storage both use the
/// same 1-based round numbers.
public enum StorageRounds {
    public static func storageRound(forPlanRound planRound: Int) -> Int {
        planRound
    }
}
