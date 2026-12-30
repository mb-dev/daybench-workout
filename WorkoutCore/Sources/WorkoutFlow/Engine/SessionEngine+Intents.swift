import Foundation
import WorkoutCore

/// Entry mutations, confirms, tempo/timed/stopwatch controls, swaps,
/// skips — in one place. The base file owns the walk; this file owns
/// what the athlete can do to it.
public extension SessionEngine {

    // MARK: - Entry values

    func setLoad(_ value: Double, field fieldID: String, for itemID: String) {
        mutateState { state in
            var entry = state[entry: itemID]
            entry.loads[fieldID] = value
            if let item = state.plan.items.first(where: { $0.id == itemID }),
               targets.isRelativeStrengthExercise(item: item, exercise: exercise(for: item)),
               value > 0 {
                let opposite = fieldID == LoggedSetField.assistanceLoadID
                    ? LoggedSetField.totalLoadID
                    : LoggedSetField.assistanceLoadID
                entry.loads.removeValue(forKey: opposite)
            }
            state[entry: itemID] = entry
            copyToFutureWorkItems(in: &state, after: itemID) { future in
                future.loads[fieldID] = value
            }
        }
    }

    func setFirstSetEffort(_ value: Double, for itemID: String) {
        mutateState { state in
            var entry = state[entry: itemID]
            entry.firstSetEffort = value > 0 ? value : nil
            state[entry: itemID] = entry
            copyToFutureWorkItems(in: &state, after: itemID) { future in
                future.firstSetEffort = value > 0 ? value : nil
            }
        }
    }

    func setEffort(_ value: Double, for itemID: String) {
        mutateState { state in
            var entry = state[entry: itemID]
            entry.effort = value
            state[entry: itemID] = entry
            copyToFutureWorkItems(in: &state, after: itemID) { future in
                future.effort = value
            }
        }
    }

    func setNote(_ note: String, for itemID: String) {
        mutateState { state in
            var entry = state[entry: itemID]
            entry.note = note
            state[entry: itemID] = entry
        }
    }

    /// Stores the EVALUATED number ("5+2" -> "7"): the recorder parses plain
    /// numbers only, so a raw expression would silently log nothing. An
    /// unfinished or malformed expression leaves the previous value; empty
    /// clears it. Range is checked at confirm, not here, so the sheet can
    /// show the out-of-range value and say why.
    func setMeasurement(_ text: String, side: ExerciseSide?, for itemID: String) {
        guard let plan = state?.plan,
              let item = plan.items.first(where: { $0.id == itemID }),
              exercise(for: item)?.measurement?.isTaken(in: plan) == true
        else { return }
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        let stored: String
        if trimmed.isEmpty {
            stored = ""
        } else if let value = NumericExpression.parse(trimmed).value {
            stored = Self.measurementText(value)
        } else {
            return
        }
        mutateState { state in
            var entry = state[entry: itemID]
            switch side {
            case .left: entry.leftMeasurementText = stored
            case .right: entry.rightMeasurementText = stored
            case nil: entry.measurementText = stored
            }
            state[entry: itemID] = entry
        }
    }

    /// Up to two decimals, no trailing zeros ("7", "2.5", "0.33").
    private static func measurementText(_ value: Double) -> String {
        var text = String(format: "%.2f", value)
        while text.hasSuffix("0") { text.removeLast() }
        if text.hasSuffix(".") { text.removeLast() }
        return text == "-0" ? "0" : text
    }

    // MARK: - Stations: confirm / round completion

    /// Whether an item has a real computed target to one-tap confirm —
    /// callers must check this, not `target != nil`, to distinguish a
    /// first exposure from a real prefill.
    func hasComputedTarget(for item: PlannedItem) -> Bool {
        targets.hasComputedTarget(for: item, exercise: exercise(for: item))
    }

    func target(for item: PlannedItem) -> SlotTarget {
        targets.target(for: item, exercise: exercise(for: item))
    }

    func targetText(for item: PlannedItem) -> String {
        targets.targetText(for: item, exercise: exercise(for: item))
    }

    func judgment(for item: PlannedItem) -> SlotJudgment? {
        targets.judgment(for: item, exercise: exercise(for: item), entry: entry(for: item.id))
    }

    func judgmentIgnoringStatus(for item: PlannedItem) -> SlotJudgment? {
        targets.judgmentIgnoringStatus(for: item, exercise: exercise(for: item), entry: entry(for: item.id))
    }

    /// Layer 1's ✓ — confirms the pre-filled computed target as-is when
    /// the entry is untouched, then logs the round automatically once
    /// every station is confirmed. No-ops into the editor path when
    /// there's nothing computed to confirm and nothing entered.
    func confirmTarget(for item: PlannedItem) {
        guard let exercise = exercise(for: item) else { return }
        let target = targets.target(for: item, exercise: exercise)
        guard targets.hasComputedTarget(for: item, exercise: exercise) else { return }
        let previous = targets.lastReference(for: item, exercise: exercise)
        mutateState { state in
            var entry = state[entry: item.id]
            if entry.progressionOptionID == nil,
               let optionID = previous?.progressionOptionID,
               exercise.progressionOption(id: optionID) != nil {
                entry.progressionOptionID = optionID
                if let conditional = exercise.progressionOption(id: optionID)?.load,
                   entry.loads[conditional.id] == nil,
                   let previousLoad = previous?.loads[conditional.id],
                   previousLoad > 0 {
                    entry.loads[conditional.id] = previousLoad
                }
                copyToFutureWorkItems(in: &state, after: item.id) { future in
                    future.progressionOptionID = optionID
                    if let conditional = exercise.progressionOption(id: optionID)?.load,
                       let previousLoad = previous?.loads[conditional.id],
                       previousLoad > 0 {
                        future.loads[conditional.id] = previousLoad
                    }
                }
            }
            if entry.effort == 0, let effort = target.effortValue {
                entry.effort = effort
                copyToFutureWorkItems(in: &state, after: item.id) { future in
                    future.effort = effort
                }
            }
            if let load = target.loadValue,
               let primary = target.loadFieldID.flatMap({ id in
                   targets.loadFields(for: item, exercise: exercise).first { $0.id == id }
               }) ?? targets.primaryLoadField(for: item, exercise: exercise),
               entry.loads[primary.id] == nil {
                let hasRelativeLoad = targets.isRelativeStrengthExercise(item: item, exercise: exercise)
                    && ((entry.loads[LoggedSetField.assistanceLoadID] ?? 0) > 0
                        || (entry.loads[LoggedSetField.totalLoadID] ?? 0) > 0)
                if !hasRelativeLoad {
                    entry.loads[primary.id] = load
                    copyToFutureWorkItems(in: &state, after: item.id) { future in
                        future.loads[primary.id] = load
                    }
                }
            }
            entry.status = .confirmed
            state[entry: item.id] = entry
        }
        registerSetCompletion()
        autoCompleteRoundIfReady()
        autoCompleteSingleEffortIfReady()
    }

    private func copyToFutureWorkItems(
        in state: inout SessionState,
        after sourceItemID: String,
        apply: (inout EntryState) -> Void
    ) {
        guard let source = state.plan.items.first(where: { $0.id == sourceItemID }),
              source.role == .work,
              let slotID = source.slotID else { return }
        if let exercise = exercise(for: source),
           exercise.progressionType != .none,
           targets.hasComputedTarget(for: source, exercise: exercise) {
            return
        }
        for item in state.plan.items where item.role == .work && item.slotID == slotID && item.round > source.round {
            guard state.entries[item.id]?.status != .confirmed else { continue }
            var future = state[entry: item.id]
            let before = future
            apply(&future)
            // A set the coach weighted keeps that weight and those reps.
            if item.prescribedLoad != nil {
                future.loads = before.loads
                if item.prescription != source.prescription { future.effort = before.effort }
            }
            state[entry: item.id] = future
        }
    }

    /// The manual confirm — whatever the entry holds is the outcome.
    func confirmEntry(for item: PlannedItem) {
        mutateState { state in
            var entry = state[entry: item.id]
            if entry.progressionOptionID == nil,
               let firstOption = exercise(for: item)?.progressionOptions.first {
                entry.progressionOptionID = firstOption.id
            }
            entry.status = .confirmed
            state[entry: item.id] = entry
        }
        registerSetCompletion()
        autoCompleteRoundIfReady()
        autoCompleteSingleEffortIfReady()
    }

    func unconfirm(itemID: String) {
        mutateState { state in
            var entry = state[entry: itemID]
            entry.status = .pending
            // A per-side hold is redone from the left.
            entry.leftEffort = nil
            entry.rightEffort = nil
            state[entry: itemID] = entry
        }
    }

    /// An entry is loggable once it's confirmed with a real effort.
    func isReadyToPersist(_ item: PlannedItem) -> Bool {
        let entry = entry(for: item.id)
        return entry.status == .confirmed && hasRequiredEntryValues(item, entry: entry)
    }

    func hasRequiredEntryValues(_ item: PlannedItem, entry: EntryState? = nil) -> Bool {
        let entry = entry ?? self.entry(for: item.id)
        guard entry.effort > 0 else { return false }
        if item.prescription.isRestPause, (entry.firstSetEffort ?? 0) <= 0 { return false }
        let exercise = exercise(for: item)
        if let exercise, !exercise.progressionOptions.isEmpty,
           exercise.progressionOption(id: entry.progressionOptionID) == nil {
            return false
        }
        let requiredLoads = targets.loadFields(
            for: item,
            exercise: exercise,
            progressionOptionID: entry.progressionOptionID
        ).filter { !$0.isOptional }
        guard requiredLoads.allSatisfy({ (entry.loads[$0.id] ?? 0) > 0 }) else { return false }
        // Same rules the entry sheet shows via `validationMessage`.
        return EntryValidation.message(
            measurement: takenMeasurement(for: exercise),
            measurementTexts: measurementTexts(of: entry, exercise: exercise),
            isRestPause: item.prescription.isRestPause,
            firstSet: entry.firstSetEffort,
            total: entry.effort
        ) == nil
    }

    var canCompleteRound: Bool {
        guard case .stations(_, let indices) = currentGroup, let state else { return false }
        let items = indices.compactMap { state.plan.items[safe: $0] }
        return !items.isEmpty && items.allSatisfy { isReadyToPersist($0) }
    }

    var hasPersistableRoundWork: Bool {
        guard case .stations(_, let indices) = currentGroup, let state else { return false }
        return indices.compactMap { state.plan.items[safe: $0] }.contains { isReadyToPersist($0) }
    }

    /// Confirming the round's LAST station IS finishing the round — the
    /// rest that follows is the one auto-running timer the standing rule
    /// allows.
    internal func autoCompleteRoundIfReady() {
        guard phase == .superset, canCompleteRound else { return }
        completeRound()
    }

    /// The slot-major analog: confirming a walked-singly .effort set IS
    /// finishing that set — persist it and advance; the rest item that
    /// follows auto-runs under the same standing rule.
    internal func autoCompleteSingleEffortIfReady() {
        guard phase == .exercise, let item = currentItem, item.role == .work,
              item.prescription.isLoggedEffortShaped, isReadyToPersist(item) else { return }
        guard persistSingleEffort(item) else { return }
        advance()
    }

    internal func persistSingleEffort(_ item: PlannedItem) -> Bool {
        guard let state, let activeSession else { return true }
        let exercise = exercise(for: item)
        let persisted = recorder.persistStationsRound(
            storageRound: StorageRounds.storageRound(forPlanRound: item.round),
            startedAt: state.groupStartedAt ?? clock.now(),
            session: activeSession,
            sets: [(item: item, exercise: exercise, entry: state[entry: item.id], fields: targets.loadFields(for: item, exercise: exercise))]
        )
        if persisted { publishLiveWin(for: [item]) }
        return persisted
    }

    /// The explicit "Complete Round" — still the only path for a
    /// deliberately partial round via `endRoundEarly`.
    func completeRound() {
        guard canCompleteRound else { return }
        guard persistCurrentRound(requireAll: true) else { return }
        advance()
    }

    /// Ends the round with whatever's confirmed so far.
    func endRoundEarly() {
        guard phase == .superset, hasPersistableRoundWork else { return }
        guard persistCurrentRound(requireAll: false) else { return }
        advance()
    }

    internal func persistCurrentRound(requireAll: Bool, at date: Date? = nil) -> Bool {
        guard let state, case .stations(let round, let indices) = currentGroup else { return true }
        guard let activeSession else { return true }
        let records = indices.compactMap { index -> (PlannedItem, Exercise?, EntryState, [ExerciseLoadInput])? in
            guard let item = state.plan.items[safe: index], isReadyToPersist(item) else { return nil }
            let exercise = exercise(for: item)
            let entry = state[entry: item.id]
            return (
                item,
                exercise,
                entry,
                targets.loadFields(
                    for: item,
                    exercise: exercise,
                    progressionOptionID: entry.progressionOptionID
                )
            )
        }
        guard !records.isEmpty else { return true }
        let persisted = recorder.persistStationsRound(
            storageRound: StorageRounds.storageRound(forPlanRound: round),
            startedAt: state.groupStartedAt ?? clock.now(),
            session: activeSession,
            sets: records.map { (item: $0.0, exercise: $0.1, entry: $0.2, fields: $0.3) },
            at: date
        )
        if persisted { publishLiveWin(for: records.map(\.0)) }
        return persisted
    }

    // MARK: - Tempo controls

    /// One tap drives whatever the item's tempo state needs next.
    func toggleTempo(for item: PlannedItem) {
        guard var current = state, var entry = current.entries[item.id],
              var tempo = entry.tempo, let exercise = exercise(for: item) else { return }
        normalizeTempoState(&tempo, for: exercise)
        var effects: [TempoEffect] = []
        switch tempo.mode {
        case .idle, .complete:
            effects = TempoRunner.start(&tempo, exercise: exercise)
            if tempo.mode == .awaitingRepCount, let suggestion = suggestedTempoReps(for: item, exercise: exercise) {
                tempo.pendingRepCount = suggestion.reps
            }
        case .running where TempoRunner.isAthleteEndedHold(tempo, exercise: exercise):
            // A hold the athlete ends has no pause: the tap is "I let go".
            effects = TempoRunner.endHold(&tempo, exercise: exercise)
        case .running:
            TempoRunner.pause(&tempo)
        case .speaking:
            spokenTask?.cancel()
            spokenTask = nil
            announcer.stop()
            TempoRunner.pause(&tempo)
        case .paused:
            effects = TempoRunner.resume(&tempo, exercise: exercise)
        case .awaitingRepCount:
            effects = TempoRunner.confirmRepCount(&tempo, exercise: exercise)
        }
        tempo.lastAdvancedAt = tempo.mode == .running ? clock.now() : nil
        entry.tempo = tempo
        current[entry: item.id] = entry
        state = current
        handle(effects: effects, item: item, exercise: exercise)
        persistActiveState()
    }

    /// The rep count a rep-range tempo drill opens on, so the athlete is
    /// not choosing from scratch: the count already used earlier in this
    /// workout, else one more than every set reached last time (double
    /// progression), else the bottom of the range. `note` says why.
    func suggestedTempoReps(for item: PlannedItem, exercise: Exercise) -> (reps: Int, note: String)? {
        guard let exerciseID = item.exerciseID, let range = exercise.tempo?.repRange else { return nil }
        let clamp = { (reps: Int) in min(max(reps, range.lowerBound), range.upperBound) }
        let today = (activeSession?.loggedSets ?? [])
            .filter { $0.exerciseID == exerciseID && $0.reps > 0 }
            .max { $0.date < $1.date }
        if let today {
            return (clamp(today.reps), "Same as your last set")
        }
        let last = history.lastSessionExposures(exerciseID: exerciseID).filter { $0.reps > 0 }
        guard let reached = last.map(\.reps).min() else {
            return (range.lowerBound, "First time: start at \(range.lowerBound)")
        }
        if reached >= range.upperBound {
            return exercise.tracksWeight
                ? (range.lowerBound, "All sets hit \(range.upperBound) last time: add weight")
                : (range.upperBound, "All sets hit \(range.upperBound) last time")
        }
        return (clamp(reached + 1), "Last time \(reached): one more")
    }

    func adjustPendingRepCount(for item: PlannedItem, by delta: Int) {
        guard let exercise = exercise(for: item) else { return }
        mutateState { state in
            var entry = state[entry: item.id]
            guard var tempo = entry.tempo else { return }
            TempoRunner.adjustPendingRepCount(&tempo, exercise: exercise, by: delta)
            entry.tempo = tempo
            state[entry: item.id] = entry
        }
    }

    /// Skips whatever the current single step is — visible as skipped.
    /// An optional step that was never started is declined instead: no
    /// skip flag, nothing counted against the session.
    func skipCurrentStep() {
        let before = state
        let skippedTiming = currentTiming
        let skippedAt = clock.now()
        let supportsUndo = currentItem?.prescription != .timed && currentItem != nil
        let declinesOptional = currentItem.map {
            $0.optional && $0.prescription != .timed && !hasTempoProgress($0)
        } ?? false
        let loggedBefore = Set(activeSession?.loggedSets.map(\.id) ?? [])
        skipUndo = nil
        graceTask?.cancel()
        spokenTask?.cancel()
        announcer.stop()
        // Work already done is logged, not lost: a tempo drill whose timer
        // ran writes its measured rows (possibly 0 passes), a timed item
        // books its served time.
        if let item = currentItem, hasTempoProgress(item) {
            guard persistTempo(item: item, fullCreditIfIdle: false) else { return }
        }
        if let state, case .single(let index) = currentGroup,
           state.plan.items[safe: index]?.prescription == .timed {
            finalizeCurrentTimedExercise()
        }
        if let item = currentItem {
            mutateState { state in
                var entry = state[entry: item.id]
                entry.status = declinesOptional ? .passed : .skipped
                if declinesOptional { entry.tempo = nil }
                state[entry: item.id] = entry
            }
        }
        advance(skipped: !declinesOptional)
        if supportsUndo, let before, let after = state, !isFinalized,
           after.groupIndex == before.groupIndex + 1 {
            let loggedAfter = Set(activeSession?.loggedSets.map(\.id) ?? [])
            skipUndo = SkipUndo(
                before: before, after: after, skippedAt: skippedAt,
                skippedTiming: skippedTiming, nextTiming: currentTiming,
                loggedSetIDs: loggedAfter,
                skipWrittenSetIDs: loggedAfter.subtracting(loggedBefore)
            )
        }
    }

    /// Undo is available until the next step is edited, started, or advanced.
    /// Telemetry can continue arriving without invalidating an accidental skip.
    var canUndoSkip: Bool {
        guard let undo = skipUndo, var current = state, !isFinalized,
              activeSession?.isComplete != true,
              Set(activeSession?.loggedSets.map(\.id) ?? []) == undo.loggedSetIDs else { return false }
        var expected = undo.after
        current.heartRateSamples = []
        expected.heartRateSamples = []
        return current == expected
    }

    /// Restores only an untouched walk step; never reopens a finalized
    /// session. The only rows it removes are the ones the skip itself
    /// wrote for the drill's partial work — the restored drill resumes
    /// paused with its measured time and logs once, when it really ends.
    /// The restored active state is crash-safe.
    @discardableResult
    func undoSkip() -> Bool {
        guard canUndoSkip, let undo = skipUndo, let current = state else { return false }
        let resumedAt = clock.now()
        let gap = max(0, resumedAt.timeIntervalSince(undo.skippedAt))
        let groupStartedAt = (undo.before.groupStartedAt ?? undo.skippedAt).addingTimeInterval(gap)
        if let activeSession {
            guard recorder.removeLoggedSets(ids: undo.skipWrittenSetIDs, from: activeSession) else { return false }
        }
        guard recorder.undoSkippedTiming(
            undo.skippedTiming, nextTiming: undo.nextTiming, resumedStartedAt: groupStartedAt
        ) else { return false }
        graceTask?.cancel()
        spokenTask?.cancel()
        announcer.stop()
        var restored = undo.before
        restored.heartRateSamples = current.heartRateSamples
        restored.groupStartedAt = groupStartedAt
        for (id, entry) in restored.entries {
            guard var tempo = entry.tempo, tempo.mode == .running || tempo.mode == .speaking else { continue }
            tempo.mode = .paused
            tempo.lastAdvancedAt = nil
            var paused = entry
            paused.tempo = tempo
            restored.entries[id] = paused
        }
        skipUndo = nil
        state = restored
        currentTiming = undo.skippedTiming
        now = resumedAt
        persistActiveState()
        return true
    }

    /// Declines an optional occurrence. Same as skipping it: neutral when
    /// it was never started, logged as partial work when it was.
    func passCurrentItem() {
        guard currentItem?.optional == true else { return }
        skipCurrentStep()
    }

    // MARK: - Swap

    /// Swaps a slot to another pool exercise — this round's item and
    /// every later not-yet-confirmed item of the same slot.
    func swap(slotID: String, to exerciseID: String) {
        guard let exercise = Catalog.exercise(id: exerciseID) else { return }
        mutateState { state in
            replaceExercise(
                in: &state,
                slotID: slotID,
                with: exercise,
                scope: .allUnconfirmed,
                requiresPoolMembership: true
            )
        }
    }

    /// One transaction for correcting actual history and the instantiated
    /// occurrence. The source item is rewritten for stable display, later
    /// unconfirmed sets inherit it, and the session snapshot is saved with
    /// the corrected logged rows before live state publishes.
    @discardableResult
    func correctLoggedSets(
        _ sets: [LoggedSet],
        for source: PlannedItem,
        correction: LoggedSetCorrection
    ) -> Bool {
        guard !sets.isEmpty, source.role != .rest,
              let replacement = Catalog.exercise(id: correction.exerciseID),
              var nextState = state else { return false }
        if let sourceExercise = exercise(for: source),
           !ExerciseReplacementCompatibility.canCorrectHistory(from: sourceExercise, to: replacement) {
            recorder.persistenceError = "Choose an exercise with compatible effort and load fields."
            return false
        }
        if correction.exerciseID != source.exerciseID {
            guard let slotID = source.slotID else {
                recorder.persistenceError = "This exercise cannot be replaced from the completed set."
                return false
            }
            replaceExercise(
                in: &nextState,
                slotID: slotID,
                with: replacement,
                scope: .correctedItemAndFuture(sourceItemID: source.id, sourceRound: source.round),
                requiresPoolMembership: false
            )
        }
        guard recorder.correctLoggedSets(
            sets,
            correction: correction,
            exercise: replacement,
            session: activeSession,
            resolvedPlan: nextState.plan
        ) else {
            return false
        }
        if correction.exerciseID == source.exerciseID, let corrected = sets.first {
            carryCorrection(of: corrected, for: source, in: &nextState)
        }
        state = nextState
        groups = StepGroups.groups(for: nextState.plan)
        persistActiveState()
        return true
    }

    /// The next sets were filled in from this one, so a mistyped weight or
    /// rep count must not come back with them. A value typed for a later set
    /// stays.
    private func carryCorrection(of set: LoggedSet, for source: PlannedItem, in state: inout SessionState) {
        let before = state[entry: source.id]
        var after = before
        for field in set.fields {
            guard before.loads[field.id] != nil, let weight = field.weightValue else { continue }
            after.loads[field.id] = weight.value(in: .current)
        }
        if before.effort > 0, set.reps > 0 { after.effort = Double(set.reps) }
        state[entry: source.id] = after
        copyToFutureWorkItems(in: &state, after: source.id) { future in
            for (id, value) in after.loads where future.loads[id] == before.loads[id]
                || isFilledIn(future.loads[id] ?? 0, from: before.loads[id] ?? 0, field: id, of: source, unit: .current) {
                future.loads[id] = value
            }
            if future.effort == before.effort { future.effort = after.effort }
        }
    }

    /// A set that is in the log but not yet in `state`: its numbers, there
    /// and in the later sets that were filled in alike.
    internal func carryLoggedNumbers(of set: LoggedSet, for item: PlannedItem, in state: inout SessionState) {
        let before = state[entry: item.id]
        var after = before
        for field in set.fields {
            if let weight = field.weightValue { after.loads[field.id] = weight.value(in: .current) }
        }
        if set.reps > 0 { after.effort = Double(set.reps) }
        state[entry: item.id] = after
        copyToFutureWorkItems(in: &state, after: item.id) { future in
            for (id, value) in after.loads where future.loads[id] == before.loads[id] { future.loads[id] = value }
            if future.effort == before.effort { future.effort = after.effort }
        }
    }

    private enum ExerciseReplacementScope {
        case allUnconfirmed
        case correctedItemAndFuture(sourceItemID: String, sourceRound: Int)
    }

    private func replaceExercise(
        in state: inout SessionState,
        slotID: String,
        with exercise: Exercise,
        scope: ExerciseReplacementScope,
        requiresPoolMembership: Bool
    ) {
        let planBeforeReplacement = state.plan
        let day = ProgramLibrary.activeProgram(store: programStore)?.day(id: state.plan.dayID)
        state.plan.items = state.plan.items.map { item in
            guard item.role == .work, item.slotID == slotID else { return item }
            if requiresPoolMembership, !item.swapPool.contains(exercise.id) { return item }

            let shouldReplace: Bool
            let shouldClearEntry: Bool
            switch scope {
            case .allUnconfirmed:
                shouldReplace = state.entries[item.id]?.status != .confirmed
                shouldClearEntry = shouldReplace
            case .correctedItemAndFuture(let sourceItemID, let sourceRound):
                shouldReplace = item.id == sourceItemID
                    || (item.round > sourceRound && state.entries[item.id]?.status != .confirmed)
                shouldClearEntry = item.id != sourceItemID && shouldReplace
            }
            guard shouldReplace else { return item }
            let scheme = planBeforeReplacement.authoredScheme(for: item, exerciseID: exercise.id, day: day)
            guard ExerciseReplacementCompatibility.canReplacePlannedItem(
                item,
                from: item.exerciseID.flatMap { Catalog.exercise(id: $0) },
                to: exercise,
                hasAuthoredScheme: scheme != nil
            ) else { return item }
            if shouldClearEntry {
                var entry = state[entry: item.id]
                entry.loads = [:]
                entry.effort = 0
                entry.firstSetEffort = nil
                state[entry: item.id] = entry
            }
            return planBeforeReplacement.replacingExercise(
                for: item,
                with: exercise,
                scheme: scheme,
                loadOverride: nil,
                guidanceOverride: item.guidanceOverride
            )
        }
    }

    // MARK: - Stopwatch (duration-effort stations)

    func isStopwatchItem(_ item: PlannedItem) -> Bool {
        exercise(for: item)?.effortUnit == .seconds && item.role == .work
    }

    func startStopwatch(for item: PlannedItem) {
        guard isStopwatchItem(item), let exercise = exercise(for: item) else { return }
        mutateState { state in
            // Prefill the load when untouched — the weight is already in
            // hand when the carry starts.
            var entry = state[entry: item.id]
            if let load = targets.target(for: item, exercise: exercise).loadValue,
               let primary = targets.primaryLoadField(for: item, exercise: exercise),
               entry.loads[primary.id, default: 0] == 0 {
                entry.loads[primary.id] = load
            }
            // A levelled hold starts at the level used last time, else the
            // easiest, so stopping the watch can finish the set; the entry
            // sheet still changes it.
            if entry.progressionOptionID == nil, !exercise.progressionOptions.isEmpty {
                entry.progressionOptionID = targets.lastProgressionOptionID(for: item, exercise: exercise)
                    ?? exercise.progressionOptions.first?.id
            }
            state[entry: item.id] = entry
            state.stopwatchItemID = item.id
            state.stopwatchStartedAt = clock.now()
        }
        if exercise.sides.isPerSide {
            let entry = entry(for: item.id)
            announcer.speak(entry.leftEffort != nil && entry.rightEffort == nil ? "Right side" : "Left side")
        }
    }

    /// Stops the running stopwatch and logs the elapsed whole seconds as
    /// that item's effort.
    func stopStopwatch() {
        guard let state, let itemID = state.stopwatchItemID,
              let startedAt = state.stopwatchStartedAt,
              item(withID: itemID) != nil else {
            mutateState { state in
                state.stopwatchItemID = nil
                state.stopwatchStartedAt = nil
            }
            return
        }
        let elapsed = max(0, Int(clock.now().timeIntervalSince(startedAt).rounded()))
        var bankedLeftSide = false
        mutateState { state in
            var entry = state[entry: itemID]
            let item = state.plan.items.first { $0.id == itemID }
            if item.flatMap({ exercise(for: $0) })?.sides.isPerSide == true {
                // One run per side: stop, switch, start again. The first
                // stop only banks the left side.
                guard let left = entry.leftEffort, entry.rightEffort == nil else {
                    entry.leftEffort = Double(elapsed)
                    entry.rightEffort = nil
                    entry.effort = 0
                    entry.status = .pending
                    state[entry: itemID] = entry
                    state.stopwatchItemID = nil
                    state.stopwatchStartedAt = nil
                    bankedLeftSide = true
                    return
                }
                entry.rightEffort = Double(elapsed)
                entry.effort = min(left, Double(elapsed))
            } else {
                entry.effort = Double(elapsed)
            }
            if let item {
                entry.status = hasRequiredEntryValues(item, entry: entry) ? .confirmed : .pending
            }
            state[entry: itemID] = entry
            state.stopwatchItemID = nil
            state.stopwatchStartedAt = nil
        }
        if bankedLeftSide {
            // Same words and Watch tap as a guided stretch's side change.
            announcer.speak("Switch to right side")
            onWatchHapticCue?(.sideSwitch)
            return
        }
        autoCompleteRoundIfReady()
        autoCompleteSingleEffortIfReady()
    }

    func stopwatchElapsedSeconds(for itemID: String) -> Int? {
        guard let state, state.stopwatchItemID == itemID, let startedAt = state.stopwatchStartedAt else { return nil }
        return max(0, Int(now.timeIntervalSince(startedAt)))
    }

    var runningStopwatchItemID: String? {
        state?.stopwatchItemID
    }

    // MARK: - Persisted-row editing

    func editLoggedSet(
        _ set: LoggedSet,
        loadValue: Double?,
        reps: Double?,
        note: String? = nil,
        clearNote: Bool = false
    ) {
        recorder.editLoggedSet(set, loadValue: loadValue, reps: reps, note: note, clearNote: clearNote)
    }

    /// Every persisted set behind one finished occurrence. Guided
    /// per-side exercises have two linked rows that must be edited as one.
    /// A sets-by-sets day stores one round per confirmed set, so several
    /// rounds carry the same number: look in all of them.
    func loggedSets(for item: PlannedItem) -> [LoggedSet] {
        guard let activeSession, item.role != .rest else { return [] }
        let storageRound = StorageRounds.storageRound(forPlanRound: item.round)
        return activeSession.rounds
            .filter { $0.roundNumber == storageRound }
            .flatMap(\.sets)
            .filter { $0.plannedItemID == item.id }
            .sorted { lhs, rhs in
                if lhs.side == rhs.side { return lhs.date < rhs.date }
                return lhs.side == .left
            }
    }

    /// The persisted strength set behind a finished station row. Tempo
    /// occurrences use `loggedSets(for:)` because they can fan out by side.
    func loggedSet(for item: PlannedItem) -> LoggedSet? {
        loggedSets(for: item).first { !$0.isTempoEntry }
    }

    /// Edits a finished row's set in place mid-session — load/reps/note
    /// only. Never un-logs the set or moves the walk; republishes so
    /// the rail's logged-value pills refresh off the rewritten set.
    func editLoggedSet(
        for item: PlannedItem,
        loadValue: Double?,
        reps: Double?,
        note: String? = nil,
        clearNote: Bool = false
    ) {
        guard let set = loggedSet(for: item) else { return }
        recorder.editLoggedSet(set, loadValue: loadValue, reps: reps, note: note, clearNote: clearNote)
        republish()
    }

    /// Takes a finished set out of the workout. Its row then reads as not
    /// done, and the walk stays where it is.
    @discardableResult
    func removeLoggedSets(for item: PlannedItem) -> Bool {
        let sets = loggedSets(for: item)
        guard !sets.isEmpty, let state, !isFinalized, let modelContext else { return false }
        let entry = state[entry: item.id]
        do {
            let removed = try LoggedSetCorrectionService(modelContext: modelContext).remove(sets)
            removalUndo = RemovalUndo(removed: removed, itemID: item.id, entry: entry, groupIndex: state.groupIndex)
        } catch {
            recorder.persistenceError = "Could not remove the set. Try again."
            return false
        }
        skipUndo = nil
        mutateState { $0[entry: item.id].status = .skipped }
        republish()
        return true
    }

    /// Until the next set is logged or skipped, like "Undo skip".
    var canUndoRemoval: Bool {
        guard let removalUndo, let state, !isFinalized else { return false }
        return state.groupIndex == removalUndo.groupIndex
    }

    @discardableResult
    func undoRemoval() -> Bool {
        guard canUndoRemoval, let undo = removalUndo, let modelContext else { return false }
        do {
            try LoggedSetCorrectionService(modelContext: modelContext).restore(undo.removed)
        } catch {
            recorder.persistenceError = "Could not bring the set back. Try again."
            return false
        }
        removalUndo = nil
        mutateState { $0[entry: undo.itemID] = undo.entry }
        republish()
        return true
    }

    /// Tri-state judgment of one persisted round's set against the prior
    /// round's set for the same exercise.
    func roundOverRoundJudgment(current: LoggedSet, previous: LoggedSet?) -> SlotJudgment? {
        guard let previous else { return nil }
        if current.isAssistedBodyweightMovement {
            let currentAssistance = current.assistanceLoad(in: .current)
            let previousAssistance = previous.assistanceLoad(in: .current)
            guard currentAssistance > 0 || previousAssistance > 0 else { return nil }
            return SlotTargetEngine.judge(loggedValue: currentAssistance, targetValue: previousAssistance, higherIsBetter: false)
        }
        let currentScore = current.estimated1RM
        let previousScore = previous.estimated1RM
        guard currentScore > 0 || previousScore > 0 else { return nil }
        return SlotTargetEngine.judge(loggedValue: currentScore, targetValue: previousScore, higherIsBetter: true)
    }
}
