import Foundation
import WorkoutCore

public struct TargetEntryReference: Equatable, Sendable, Identifiable {
    public var id: String
    public var label: String
    public var detail: String
    public var loads: [String: Double]
    public var effort: Double
    public var firstSetEffort: Double?
    public var progressionOptionID: String?

    public init(
        id: String,
        label: String,
        detail: String,
        loads: [String: Double],
        effort: Double,
        firstSetEffort: Double? = nil,
        progressionOptionID: String? = nil
    ) {
        self.id = id
        self.label = label
        self.detail = detail
        self.loads = loads
        self.effort = effort
        self.firstSetEffort = firstSetEffort
        self.progressionOptionID = progressionOptionID
    }
}

/// Bridges a planned item + its history into `SlotTargetEngine` — the
/// one place a target/judgment input is assembled, so the display string
/// and judgment agree about what an item's target is.
@MainActor
public final class TargetService {
    let history: HistoryService
    let clock: WorkoutClock
    /// The running session's coach-suggested load for an item, if any.
    /// Set by the session engine, which owns the plan.
    var coachLoad: (PlannedItem) -> WeekPlan.SuggestedLoad? = { _ in nil }
    /// The gym in use: what can be loaded comes from it. The session engine
    /// sets it to the running session's.
    public var gym: () -> Gym = { GymStore.shared.usualGym }

    public init(history: HistoryService, clock: WorkoutClock) {
        self.history = history
        self.clock = clock
    }

    /// The load fields an item logs — its exercise's own, unless the
    /// plan overrode them (test week's assisted→added swap).
    public func loadFields(for item: PlannedItem, exercise: Exercise?) -> [ExerciseLoadInput] {
        item.loadOverride ?? exercise?.load ?? []
    }

    public func loadFields(
        for item: PlannedItem,
        exercise: Exercise?,
        progressionOptionID: String?
    ) -> [ExerciseLoadInput] {
        let base = loadFields(for: item, exercise: exercise)
        return exercise?.loadFields(forProgressionOptionID: progressionOptionID, base: base) ?? base
    }

    public func lastProgressionOptionID(for item: PlannedItem, exercise: Exercise?) -> String? {
        guard let exerciseID = item.exerciseID,
              let set = history.lastExposure(exerciseID: exerciseID) else { return nil }
        let optionID = set.progressionOptionID
        return exercise?.progressionOption(id: optionID) == nil ? nil : optionID
    }

    /// The load field an item's target/judgment is computed against —
    /// assistance first when present (the assisted↔added continuum keeps
    /// assistance as the progression axis), else total, else first.
    public func primaryLoadField(for item: PlannedItem, exercise: Exercise?) -> ExerciseLoadInput? {
        let fields = loadFields(for: item, exercise: exercise)
        return fields.first(where: { $0.id == LoggedSetField.assistanceLoadID })
            ?? fields.first(where: { $0.id == LoggedSetField.totalLoadID })
            ?? fields.first
    }

    public func target(for item: PlannedItem, exercise: Exercise?) -> SlotTarget {
        if let prescribed = prescribedTarget(for: item, exercise: exercise) { return prescribed }
        let computed = loadableAfterConversion(logbookTarget(for: item, exercise: exercise), for: item, exercise: exercise)
        guard computed.loadValue == nil, computed.effortValue == nil else { return computed }
        return coachTarget(for: item, exercise: exercise) ?? computed
    }

    /// A last weight logged in the other unit converts to one no plates or
    /// stack make (100 lb is 45.4 kg): the nearest step instead.
    private func loadableAfterConversion(_ target: SlotTarget, for item: PlannedItem, exercise: Exercise?) -> SlotTarget {
        guard let load = target.loadValue, load > 0, let exerciseID = item.exerciseID,
              let fieldID = target.loadFieldID ?? primaryLoadField(for: item, exercise: exercise)?.id,
              let source = history.lastExposure(exerciseID: exerciseID)
                ?? exercise.flatMap({ history.bestPatternCandidate(patternID: $0.patternID)?.set }),
              source.fields.contains(where: { $0.weightValue.map { $0.value > 0 && $0.unit != .current } ?? false })
        else { return target }
        var target = target
        target.loadValue = loadable(load, field: fieldID, for: item, exercise: exercise, unit: .current)
        return target
    }

    /// The nearest weight that can be loaded for a field: one the gym has,
    /// else a whole step.
    func loadable(
        _ value: Double, field fieldID: String, for item: PlannedItem, exercise: Exercise?, unit: WeightUnit
    ) -> Double {
        guard value > 0 else { return value }
        if let exercise, let options = gym().loadOptions(for: exercise, fieldID: fieldID, unit: unit), !options.isEmpty {
            return LoadOptionSelector.nearest(to: value, options: options)
        }
        let fields = loadFields(for: item, exercise: exercise) + (exercise?.progressionOptions.compactMap(\.load) ?? [])
        let step = max(fields.first { $0.id == fieldID }?.step ?? 2.5, 0.5)
        return max((value / step).rounded(), 1) * step
    }

    /// The coach's suggested load as a target: that load at the bottom of
    /// the rep range, the same shape the layoff rule uses for a lift that
    /// is coming back. Reached only when the logbook yields nothing, and
    /// never read back as history.
    private func coachTarget(for item: PlannedItem, exercise: Exercise?) -> SlotTarget? {
        guard let suggestion = coachLoad(item), let fieldID = suggestion.loadFieldID,
              let field = loadFields(for: item, exercise: exercise).first(where: { $0.id == fieldID }),
              case .effort(let reps, _) = item.prescription else { return nil }
        return SlotTarget(
            loadValue: converted(suggestion, to: field.unit),
            effortValue: Double(reps.lowerBound),
            source: .coach,
            loadFieldID: fieldID
        )
    }

    /// A coach workout's fixed weight, at the bottom of the rep range.
    /// Neither the logbook nor the layoff rule changes it.
    private func prescribedTarget(for item: PlannedItem, exercise: Exercise?) -> SlotTarget? {
        guard let load = item.prescribedLoad, let fieldID = load.loadFieldID else { return nil }
        let optionFields = exercise?.progressionOptions.compactMap(\.load) ?? []
        guard let field = (loadFields(for: item, exercise: exercise) + optionFields).first(where: { $0.id == fieldID })
        else { return nil }
        return SlotTarget(
            loadValue: converted(load, to: field.unit),
            effortValue: progressionRange(for: item)?.lowerBound,
            source: .prescribed,
            loadFieldID: fieldID
        )
    }

    private func converted(_ load: WeekPlan.SuggestedLoad, to unit: WeightUnit) -> Double {
        load.unit == unit ? load.value : unit.fromKg(load.unit.toKg(load.value))
    }

    /// Whether the set this target prefills is the one that beats the
    /// logbook. A coach's weight never is.
    private func isLogbookAttempt(_ item: PlannedItem, _ target: SlotTarget) -> Bool {
        item.progressionGate == .topSet && item.progressionSet == 3
            && target.source != .coach && target.source != .prescribed
    }

    /// What the logbook alone prescribes.
    private func logbookTarget(for item: PlannedItem, exercise: Exercise?) -> SlotTarget {
        if isRelativeStrengthExercise(item: item, exercise: exercise) {
            return relativeStrengthTarget(for: item, exercise: exercise)
        }
        if case .restPause(let firstSet, let total, _) = item.prescription {
            return restPauseTarget(for: item, exercise: exercise, firstSet: firstSet, total: total)
        }
        let input = progressionInput(for: item, exercise: exercise)
        var target = SlotTargetEngine.target(for: input)
        if let factor = item.loadFactor, let load = target.loadValue {
            // A backoff set rides the slot's working target at a
            // fraction, snapped to the load step or a real machine option.
            let step = max(input.roundLoadStep, 0.5)
            let rawTarget = load * factor
            target.loadValue = input.loadOptions == nil
                ? (rawTarget / step).rounded() * step
                : LoadOptionSelector.nearest(to: rawTarget, options: input.loadOptions)
            if case .effort(let reps, _) = item.prescription {
                target.effortValue = Double(reps.lowerBound)
            }
        } else if case .effort = item.prescription,
                  let exercise,
                  item.progressionSet > 0,
                  item.progressionGate == .topSet {
            target = ExerciseProgression.target(
                target,
                forRound: item.progressionSet,
                type: exercise.progressionType,
                input: input
            )
        }
        if target.loadValue != nil {
            target.loadFieldID = primaryLoadField(for: item, exercise: exercise)?.id
        }
        return target
    }

    public func snapshot(
        sessionID: String,
        item: PlannedItem,
        exercise: Exercise?,
        isBackfilled: Bool = false
    ) -> SessionTargetSnapshot? {
        guard item.role == .work, let exerciseID = item.exerciseID else { return nil }
        let target = target(for: item, exercise: exercise)
        guard target.loadValue != nil || target.effortValue != nil else { return nil }
        let isRelative = isRelativeStrengthExercise(item: item, exercise: exercise)
        let loadField = target.loadFieldID.flatMap { id in
            loadFields(for: item, exercise: exercise).first { $0.id == id }
        } ?? primaryLoadField(for: item, exercise: exercise)
        return SessionTargetSnapshot(
            sessionID: sessionID,
            plannedItemID: item.id,
            exerciseID: exerciseID,
            loadValue: isRelative ? externalLoad(for: target) : target.loadValue,
            effortValue: target.effortValue,
            loadFieldID: isRelative ? SessionTargetSnapshot.relativeExternalLoadFieldID : loadField?.id,
            loadUnit: loadField?.unit ?? .current,
            effortUnitLabel: exercise?.effortUnit.inputLabel ?? "reps",
            source: target.source,
            isBackfilled: isBackfilled
        )
    }

    /// The logbook rule as the computed target: beat last exposure's
    /// TOTAL at the same load; the load moves only when the FIRST
    /// mini-set topped its range last time (then the total rebuilds from
    /// the bottom of its range). No history → nothing computed, same as
    /// any first exposure.
    private func restPauseTarget(for item: PlannedItem, exercise: Exercise?, firstSet: ClosedRange<Int>, total: ClosedRange<Int>) -> SlotTarget {
        guard let exerciseID = item.exerciseID, let last = history.lastExposure(exerciseID: exerciseID) else {
            return emptyTarget
        }
        let lastLoad = last.totalLoad(in: .current)
        switch layoffStage(since: last.date) {
        case .none:
            break
        case .hold:
            return SlotTarget(
                loadValue: lastLoad > 0 ? lastLoad : nil,
                effortValue: Double(total.lowerBound),
                source: .doubleProgression
            )
        case .reset:
            return emptyTarget
        }
        let lastTotal = Double(last.reps)
        let lastFirstSet = last.fields.first { $0.id == LoggedSetField.firstSetRepsID }?.numberValue

        let input = progressionInput(for: item, exercise: exercise)
        let step = max(input.loadStep, 0.5)
        if let lastFirstSet, Int(lastFirstSet) >= firstSet.upperBound, lastLoad > 0 {
            return SlotTarget(
                loadValue: lastLoad + step,
                effortValue: Double(total.lowerBound),
                source: .doubleProgression
            )
        }
        return SlotTarget(
            loadValue: lastLoad > 0 ? lastLoad : nil,
            effortValue: max(lastTotal + 1, Double(total.lowerBound)),
            source: .lastSame
        )
    }

    private var emptyTarget: SlotTarget {
        SlotTarget(loadValue: nil, effortValue: nil, source: .empty)
    }

    /// The layoff rule for the targets that bypass `SlotTargetEngine`.
    private func layoffStage(since lastExposure: Date) -> LayoffRule.Stage {
        LayoffRule.stage(lastExposure: lastExposure, asOf: clock.now())
    }

    public func targetText(for item: PlannedItem, exercise: Exercise?) -> String {
        let target = target(for: item, exercise: exercise)
        if isRelativeStrengthExercise(item: item, exercise: exercise) {
            guard let effort = target.effortValue else { return "" }
            let prefix = isLogbookAttempt(item, target) ? "beat " : ""
            if target.loadFieldID == LoggedSetField.assistanceLoadID, let load = target.loadValue {
                return "\(prefix)assist \(Format.weight(load)) \(WeightUnit.current.label) × \(Format.compact(effort)) reps"
            }
            if target.loadFieldID == LoggedSetField.totalLoadID, let load = target.loadValue {
                return "\(prefix)added \(Format.weight(load)) \(WeightUnit.current.label) × \(Format.compact(effort)) reps"
            }
            return "\(prefix)bodyweight × \(Format.compact(effort)) reps"
        }
        if let primary = primaryLoadField(for: item, exercise: exercise),
           primary.isOptional, target.loadValue == 0, let effort = target.effortValue {
            let prefix = isLogbookAttempt(item, target) ? "beat " : ""
            return "\(prefix)bodyweight × \(Format.compact(effort)) \(exercise?.effortUnit.displaySuffix ?? "reps")"
        }
        let input = progressionInput(for: item, exercise: exercise)
        let marksLogbookAttempt = exercise.map {
            $0.progressionType != ExerciseProgressionType.none && isLogbookAttempt(item, target)
        } ?? false
        return SlotTargetEngine.displayText(
            for: target,
            input: input,
            marksLogbookAttempt: marksLogbookAttempt
        )
    }

    public func hasComputedTarget(for item: PlannedItem, exercise: Exercise?) -> Bool {
        let target = target(for: item, exercise: exercise)
        guard target.effortValue != nil else { return false }
        if item.prescription.isRestPause { return false }
        let requiredLoadFields = loadFields(for: item, exercise: exercise).filter { !$0.isOptional }
        guard !requiredLoadFields.isEmpty else { return true }
        guard target.loadValue != nil else { return false }
        let fieldID = target.loadFieldID ?? primaryLoadField(for: item, exercise: exercise)?.id
        return requiredLoadFields.contains { $0.id == fieldID }
    }

    public func lastReference(for item: PlannedItem, exercise: Exercise?) -> TargetEntryReference? {
        guard let exerciseID = item.exerciseID else { return nil }
        let exposures = history.lastSessionExposures(exerciseID: exerciseID)
        if item.progressionGate == .allSets {
            let ordered = orderedProgressionSets(exposures)
            guard !ordered.isEmpty else { return nil }
            let matchingRound = ordered.first { $0.round?.roundNumber == item.progressionSet }
            let setIndex = min(max(item.progressionSet - 1, 0), ordered.count - 1)
            return entryReference(
                for: matchingRound ?? ordered[setIndex],
                item: item,
                exercise: exercise,
                id: "last",
                label: "Previous workout"
            )
        }
        let candidates = exposures.map {
            ProgressionSetCandidate(
                load: $0.totalLoad(in: .current),
                assistance: $0.assistanceLoad(in: .current),
                effort: Double($0.reps)
            )
        }
        guard let index = ExerciseProgression.topSetIndex(
            in: candidates,
            type: exercise?.progressionType ?? .none
        ) else { return nil }
        return entryReference(
            for: exposures[index],
            item: item,
            exercise: exercise,
            id: "last",
            label: "Previous workout"
        )
    }

    /// Converts one real logged set into a quick-fill entry. This is shared
    /// by prior-workout history and the active session's most recent set so
    /// both references preserve exercise-specific load fields and units.
    func entryReference(
        for set: LoggedSet,
        item: PlannedItem,
        exercise: Exercise?,
        id: String,
        label: String
    ) -> TargetEntryReference {
        var loads: [String: Double] = [:]
        let progressionOptionID = set.progressionOptionID
        for field in loadFields(for: item, exercise: exercise, progressionOptionID: progressionOptionID) {
            let value: Double
            switch field.id {
            case LoggedSetField.assistanceLoadID: value = set.assistanceLoad(in: field.unit)
            case LoggedSetField.totalLoadID: value = set.totalLoad(in: field.unit)
            default:
                value = set.fields.first(where: { $0.id == field.id })?.weightValue?.value(in: field.unit) ?? 0
            }
            if value > 0 || field.isOptional { loads[field.id] = value }
        }
        let variationText = set.progressionOptionLabel.map { " · \($0)" }
            ?? set.grip.map { " · \($0.displayName)" }
            ?? ""
        return TargetEntryReference(
            id: id,
            label: label,
            detail: "\(set.displayResultText(unit: .current))\(variationText)",
            loads: loads,
            effort: Double(set.reps),
            firstSetEffort: set.fields.first { $0.id == LoggedSetField.firstSetRepsID }?.numberValue,
            progressionOptionID: progressionOptionID
        )
    }

    public func proposedReference(for item: PlannedItem, exercise: Exercise?) -> TargetEntryReference? {
        let target = target(for: item, exercise: exercise)
        guard let effort = target.effortValue else { return nil }
        let previous = lastReference(for: item, exercise: exercise)
        let progressionOptionID = previous?.progressionOptionID
        var loads: [String: Double] = [:]
        let fieldID = target.loadFieldID ?? primaryLoadField(for: item, exercise: exercise)?.id
        if let fieldID, let load = target.loadValue, load > 0 {
            loads[fieldID] = load
        } else {
            for field in loadFields(for: item, exercise: exercise) where field.isOptional {
                loads[field.id] = 0
            }
        }
        if let progressionOptionID {
            for field in loadFields(
                for: item,
                exercise: exercise,
                progressionOptionID: progressionOptionID
            ) where loads[field.id] == nil {
                if let previousLoad = previous?.loads[field.id] {
                    loads[field.id] = previousLoad
                }
            }
        }
        return TargetEntryReference(
            id: "proposed",
            label: "Recommended",
            detail: targetText(for: item, exercise: exercise),
            loads: loads,
            effort: effort,
            progressionOptionID: progressionOptionID
        )
    }

    public func lastReferenceText(for item: PlannedItem, exercise: Exercise?) -> String? {
        lastReference(for: item, exercise: exercise).map { "Last: \($0.detail)" }
    }

    /// Tri-state judgment of a logged entry against its target — `nil`
    /// until confirmed, or when there's no numeric target to judge.
    public func judgment(for item: PlannedItem, exercise: Exercise?, entry: EntryState) -> SlotJudgment? {
        guard entry.status == .confirmed else { return nil }
        return judgmentIgnoringStatus(for: item, exercise: exercise, entry: entry)
    }

    /// Same computation without the confirmed gate — the Session
    /// Complete screen judges final-round values after statuses reset.
    public func judgmentIgnoringStatus(for item: PlannedItem, exercise: Exercise?, entry: EntryState) -> SlotJudgment? {
        let judgment = judgmentAgainstTarget(for: item, exercise: exercise, entry: entry)
        // Meeting or passing a coach's weight is doing what was asked, not
        // beating the logbook.
        return judgment == .beat && item.prescribedLoad != nil ? .matched : judgment
    }

    private func judgmentAgainstTarget(for item: PlannedItem, exercise: Exercise?, entry: EntryState) -> SlotJudgment? {
        let input = progressionInput(for: item, exercise: exercise)
        let target = target(for: item, exercise: exercise)

        if isRelativeStrengthExercise(item: item, exercise: exercise) {
            guard let targetEffort = target.effortValue else { return nil }
            let targetExternal = externalLoad(for: target)
            let loggedExternal = (entry.loads[LoggedSetField.totalLoadID] ?? 0)
                - (entry.loads[LoggedSetField.assistanceLoadID] ?? 0)
            return lexicographicJudgment(
                loggedPrimary: loggedExternal,
                targetPrimary: targetExternal,
                loggedSecondary: entry.effort,
                targetSecondary: targetEffort
            )
        }

        if input.loadDirection == .lessIsProgress {
            guard let targetLoad = target.loadValue else { return nil }
            let logged = primaryLoadField(for: item, exercise: exercise).flatMap { entry.loads[$0.id] } ?? 0
            guard logged > 0 else { return nil }
            return SlotTargetEngine.judge(loggedValue: logged, targetValue: targetLoad, higherIsBetter: false)
        }

        guard let targetEffort = target.effortValue else { return nil }
        if exercise?.progressionType == .load,
           let primary = primaryLoadField(for: item, exercise: exercise),
           let targetLoad = target.loadValue {
            return lexicographicJudgment(
                loggedPrimary: entry.loads[primary.id] ?? 0,
                targetPrimary: targetLoad,
                loggedSecondary: entry.effort,
                targetSecondary: targetEffort
            )
        }
        return SlotTargetEngine.judge(loggedValue: entry.effort, targetValue: targetEffort)
    }

    /// The prescribed effort range as a bare display hint ("4–6") for a
    /// first-exposure station.
    public func effortRangeHint(for item: PlannedItem) -> String? {
        let range: ClosedRange<Int>
        switch item.prescription {
        case .effort(let reps, _): range = reps
        case .restPause(_, let total, _): range = total
        default: return nil
        }
        return range.lowerBound == range.upperBound
            ? "\(range.lowerBound)"
            : "\(range.lowerBound)–\(range.upperBound)"
    }

    // MARK: - Input assembly

    public func progressionInput(for item: PlannedItem, exercise: Exercise?) -> SlotProgressionInput {
        let primary = primaryLoadField(for: item, exercise: exercise)
        let isAssistance = primary?.id == LoggedSetField.assistanceLoadID
        let gym = gym()
        // The bar and plates, for a barbell total at a gym whose plates are
        // in that unit.
        let bar = exercise.flatMap { exercise in
            primary.flatMap { field in
                exercise.equipment.contains(.barbell) && field.id == LoggedSetField.totalLoadID
                    ? gym.barInventory(for: exercise.id, unit: field.unit)
                    : nil
            }
        }
        let hasLoad = !loadFields(for: item, exercise: exercise).isEmpty
        let effortUnit = exercise?.effortUnit ?? .reps
        let loadOptions = exercise.flatMap { exercise in
            primary.flatMap { field in
                gym.loadOptions(for: exercise, fieldID: field.id, unit: field.unit)
            }
        }
        let range = progressionRange(for: item)

        var history: [SlotExposureRecord] = []
        if let exerciseID = item.exerciseID {
            let exposures = self.history.lastSessionExposures(exerciseID: exerciseID)
            if item.progressionGate == .allSets,
               let range,
               let state = allSetsState(
                    exposures: exposures,
                    requiredSetCount: item.progressionSetCount,
                    upperEffort: range.upperBound,
                    effortStep: effortUnit.step,
                    controllingLoad: { set in
                        isAssistance ? set.assistanceLoad(in: .current) : set.totalLoad(in: .current)
                    }
               ) {
                let rawLoad = isAssistance
                    ? state.reference.assistanceLoad(in: .current)
                    : state.reference.totalLoad(in: .current)
                let loadValue = hasLoad && (isAssistance || primary?.isOptional == true || rawLoad > 0) ? rawLoad : nil
                history = [SlotExposureRecord(
                    date: state.reference.date,
                    loadValue: loadValue,
                    effortValue: state.effort
                )]
            } else {
                let candidates = exposures.map {
                    ProgressionSetCandidate(
                        load: $0.totalLoad(in: .current),
                        assistance: $0.assistanceLoad(in: .current),
                        effort: Double($0.reps)
                    )
                }
                if let index = ExerciseProgression.topSetIndex(
                    in: candidates,
                    type: exercise?.progressionType ?? .none
                ) {
                    let top = exposures[index]
                    let rawLoad = isAssistance
                        ? top.assistanceLoad(in: .current)
                        : top.totalLoad(in: .current)
                    let loadValue = hasLoad && (isAssistance || primary?.isOptional == true || rawLoad > 0) ? rawLoad : nil
                    history = [SlotExposureRecord(
                        date: top.date,
                        loadValue: loadValue,
                        effortValue: Double(top.reps)
                    )]
                }
            }
        }

        var fallback = SlotFallbackReference()
        if history.isEmpty, let patternID = exercise?.patternID,
           let best = self.history.bestPatternCandidate(patternID: patternID),
           isCompatibleFallback(best.set, with: exercise, primary: primary) {
            let fallbackLoad = isAssistance
                ? best.set.assistanceLoad(in: .current)
                : best.set.totalLoad(in: .current)
            fallback = SlotFallbackReference(
                loadValue: hasLoad && (isAssistance || primary?.isOptional == true || fallbackLoad > 0) ? fallbackLoad : nil,
                effortValue: Double(best.set.reps),
                isSameExercise: false
            )
        }

        return SlotProgressionInput(
            kind: range.map(SlotProgressionKind.rangedEffort) ?? .directEffort,
            loadDirection: isAssistance ? .lessIsProgress : .moreIsProgress,
            hasLoad: hasLoad,
            loadStep: bar?.progressionIncrement ?? primary?.step ?? 2.5,
            roundLoadStep: bar?.roundingIncrement,
            loadOptions: loadOptions,
            effortStep: effortUnit.step,
            minimumLoad: bar?.barWeight ?? 0,
            bodyWeight: isAssistance ? self.history.bodyWeight(for: clock.now())?.value(in: .current) : nil,
            loadUnitLabel: (primary?.unit ?? .current).label(for: exercise),
            effortUnitLabel: effortUnit.displaySuffix,
            history: history,
            fallback: fallback,
            asOf: clock.now(),
            minimumRampStep: bar?.minimumAddableStep
        )
    }

    // MARK: - Relative-strength continuum

    public func isRelativeStrengthExercise(item: PlannedItem, exercise: Exercise?) -> Bool {
        guard exercise?.movesBodyweight == true else { return false }
        let ids = Set(loadFields(for: item, exercise: exercise).map(\.id))
        return ids.contains(LoggedSetField.assistanceLoadID)
            && ids.contains(LoggedSetField.totalLoadID)
    }

    private func relativeStrengthTarget(for item: PlannedItem, exercise: Exercise?) -> SlotTarget {
        guard let exercise, let exerciseID = item.exerciseID,
              case .effort(let reps, _) = item.prescription else {
            return emptyTarget
        }

        let range = Double(reps.lowerBound)...Double(reps.upperBound)
        let assistanceOptions = gym().loadOptions(
            for: exercise,
            fieldID: LoggedSetField.assistanceLoadID,
            unit: .current
        )
        let exposures = history.lastSessionExposures(exerciseID: exerciseID)
        let candidates = exposures.map {
            ProgressionSetCandidate(
                load: $0.totalLoad(in: .current),
                assistance: $0.assistanceLoad(in: .current),
                effort: Double($0.reps)
            )
        }

        var external: Double?
        var effort: Double?
        var source: SlotTargetSource = .empty
        var lastDate: Date?
        if item.progressionGate == .allSets,
           let state = allSetsState(
                exposures: exposures,
                requiredSetCount: item.progressionSetCount,
                upperEffort: range.upperBound,
                effortStep: exercise.effortUnit.step,
                controllingLoad: { $0.totalLoad(in: .current) - $0.assistanceLoad(in: .current) }
           ) {
            external = state.reference.totalLoad(in: .current) - state.reference.assistanceLoad(in: .current)
            effort = state.effort
            lastDate = state.reference.date
            source = .doubleProgression
        } else if let index = ExerciseProgression.topSetIndex(in: candidates, type: .assistance) {
            let top = exposures[index]
            external = top.totalLoad(in: .current) - top.assistanceLoad(in: .current)
            effort = Double(top.reps)
            lastDate = top.date
            source = .doubleProgression
        } else if let patternID = exercise.patternID.nilIfEmpty,
                  let best = history.bestPatternCandidate(patternID: patternID),
                  isCompatibleFallback(best.set, with: exercise, primary: nil) {
            external = best.set.totalLoad(in: .current) - best.set.assistanceLoad(in: .current)
            effort = Double(best.set.reps)
            source = .bestPattern
        }

        guard var external, let priorEffort = effort else { return emptyTarget }

        // Only this exercise's own history can be a layoff; a pattern
        // fallback has no date of its own.
        let layoff = lastDate.map(layoffStage(since:)) ?? .none
        if layoff == .reset { return emptyTarget }

        let targetEffort: Double
        if layoff == .hold || priorEffort < range.upperBound {
            if let assistanceOptions, external < 0 {
                external = -nearestSelectableAssistance(
                    to: abs(external),
                    options: assistanceOptions
                )
            }
            targetEffort = layoff == .hold
                ? range.lowerBound
                : min(max(priorEffort + 1, range.lowerBound), range.upperBound)
        } else {
            if let assistanceOptions {
                external = harderRelativeExternalLoad(
                    after: external,
                    assistanceOptions: assistanceOptions
                )
            } else {
                external += 5
            }
            targetEffort = range.lowerBound
        }

        if let assistanceOptions, item.progressionGate == .topSet {
            let easierSteps: Int
            switch item.progressionSet {
            case ...1: easierSteps = 2
            case 2: easierSteps = 1
            case 3: easierSteps = 0
            default: easierSteps = 1
            }
            for _ in 0..<easierSteps {
                external = easierRelativeExternalLoad(
                    before: external,
                    assistanceOptions: assistanceOptions
                )
            }
        } else if item.progressionGate == .topSet {
            switch item.progressionSet {
            case ...1: external -= 10
            case 2: external -= 5
            case 3: break
            default: external -= 5
            }
        }
        return relativeTarget(externalLoad: external, effort: targetEffort, source: source)
    }

    private struct AllSetsState {
        /// A set at the working load — the latest one, so its date is the
        /// date the athlete last trained at that load.
        var reference: LoggedSet
        var completed: Bool
        /// The effort to hand the engine as "what was achieved": the top of
        /// the range when the gate was earned (so load progresses),
        /// otherwise the weakest set at the working load, never above one
        /// step short of the top (so an incomplete gate can't progress load).
        var effort: Double
    }

    /// Reduces the most recent actual workout to a conservative straight-set
    /// gate. A scheduled set that was never logged cannot qualify, and mixed
    /// loads cannot accidentally earn a progression from one fresh set.
    ///
    /// The gate is judged on the first `requiredSetCount` sets in round
    /// order. The working load is the load most of them were done at (a tie
    /// goes to the load of the latest set among the tied loads), so one
    /// heavy opener or a dropped-load finisher doesn't redefine what the
    /// athlete is working at. The weakest set at that load sets the pace:
    /// 9, 9, 4 asks for the range bottom, not the top.
    private func allSetsState(
        exposures: [LoggedSet],
        requiredSetCount: Int,
        upperEffort: Double,
        effortStep: Double,
        controllingLoad: (LoggedSet) -> Double
    ) -> AllSetsState? {
        let ordered = orderedProgressionSets(exposures)
        guard !ordered.isEmpty else { return nil }
        let requiredCount = max(requiredSetCount, 1)
        let considered = Array(ordered.prefix(requiredCount))

        var groups: [[LoggedSet]] = []
        for set in considered {
            let load = controllingLoad(set)
            if let index = groups.firstIndex(where: { abs(controllingLoad($0[0]) - load) < 0.001 }) {
                groups[index].append(set)
            } else {
                groups.append([set])
            }
        }
        func latest(_ group: [LoggedSet]) -> LoggedSet { group.max { $0.date < $1.date }! }
        let working = groups.max { lhs, rhs in
            if lhs.count != rhs.count { return lhs.count < rhs.count }
            return latest(lhs).date < latest(rhs).date
        }!

        let completed = considered.count == requiredCount
            && groups.count == 1
            && considered.allSatisfy { Double($0.reps) >= upperEffort }
        let weakest = working.map { Double($0.reps) }.min() ?? 0
        return AllSetsState(
            reference: latest(working),
            completed: completed,
            effort: completed ? upperEffort : min(weakest, upperEffort - effortStep)
        )
    }

    /// One entry per set, in round order. A hold timed one side at a time is
    /// stored as two rows (left and right) for a single set; the weaker side
    /// stands for that set, so two sides are never mistaken for two sets and
    /// progression waits for the side that is behind.
    private func orderedProgressionSets(_ exposures: [LoggedSet]) -> [LoggedSet] {
        let ordered = exposures.sorted { lhs, rhs in
            let leftRound = lhs.round?.roundNumber ?? Int.max
            let rightRound = rhs.round?.roundNumber ?? Int.max
            if leftRound != rightRound { return leftRound < rightRound }
            return lhs.date < rhs.date
        }
        var sets: [LoggedSet] = []
        var indexBySidedSet: [String: Int] = [:]
        for row in ordered {
            guard row.side != nil, let roundID = row.round?.id else {
                sets.append(row)
                continue
            }
            let key = "\(roundID)|\(row.plannedItemID ?? row.exerciseID)"
            if let index = indexBySidedSet[key] {
                if row.reps < sets[index].reps { sets[index] = row }
            } else {
                indexBySidedSet[key] = sets.count
                sets.append(row)
            }
        }
        return sets
    }

    private func progressionRange(for item: PlannedItem) -> ClosedRange<Double>? {
        switch item.prescription {
        case .effort(let reps, _):
            return Double(reps.lowerBound)...Double(reps.upperBound)
        case .restPause(_, let total, _):
            return Double(total.lowerBound)...Double(total.upperBound)
        case .tempo, .rest, .timed:
            return nil
        }
    }

    /// Advance one real selector position toward a harder relative-strength
    /// load. Assistance values descend, then cross bodyweight, then added
    /// load resumes in ordinary 5 lb steps.
    private func harderRelativeExternalLoad(
        after external: Double,
        assistanceOptions: [Double]
    ) -> Double {
        guard external < -0.001 else { return external + 5 }
        let currentAssistance = abs(external)
        guard let next = assistanceOptions.last(where: { $0 < currentAssistance - 0.001 }) else {
            return 0
        }
        return -next
    }

    /// Back off one real selector position for an earlier round. This keeps
    /// every suggestion actionable even when adjacent stack jumps alternate
    /// between 5 and 10 lb.
    private func easierRelativeExternalLoad(
        before external: Double,
        assistanceOptions: [Double]
    ) -> Double {
        if external > 0.001 {
            return max(0, external - 5)
        }
        if external >= -0.001 {
            return -(assistanceOptions.first ?? 0)
        }
        let currentAssistance = abs(external)
        let normalized = nearestSelectableAssistance(to: currentAssistance, options: assistanceOptions)
        let next = assistanceOptions.first(where: { $0 > normalized + 0.001 }) ?? normalized
        return -next
    }

    private func nearestSelectableAssistance(to desired: Double, options: [Double]) -> Double {
        options.min { lhs, rhs in
            let leftDistance = abs(lhs - desired)
            let rightDistance = abs(rhs - desired)
            if leftDistance == rightDistance { return lhs > rhs }
            return leftDistance < rightDistance
        } ?? desired
    }

    private func relativeTarget(externalLoad: Double, effort: Double, source: SlotTargetSource) -> SlotTarget {
        if externalLoad < -0.001 {
            return SlotTarget(
                loadValue: abs(externalLoad),
                effortValue: effort,
                source: source,
                loadFieldID: LoggedSetField.assistanceLoadID
            )
        }
        if externalLoad > 0.001 {
            return SlotTarget(
                loadValue: externalLoad,
                effortValue: effort,
                source: source,
                loadFieldID: LoggedSetField.totalLoadID
            )
        }
        return SlotTarget(loadValue: nil, effortValue: effort, source: source, loadFieldID: nil)
    }

    private func externalLoad(for target: SlotTarget) -> Double {
        if target.loadFieldID == LoggedSetField.assistanceLoadID { return -(target.loadValue ?? 0) }
        if target.loadFieldID == LoggedSetField.totalLoadID { return target.loadValue ?? 0 }
        return 0
    }

    private func lexicographicJudgment(
        loggedPrimary: Double,
        targetPrimary: Double,
        loggedSecondary: Double,
        targetSecondary: Double
    ) -> SlotJudgment {
        if loggedPrimary != targetPrimary {
            return loggedPrimary > targetPrimary ? .beat : .missed
        }
        return SlotTargetEngine.judge(loggedValue: loggedSecondary, targetValue: targetSecondary)
    }

    private func isCompatibleFallback(_ set: LoggedSet, with exercise: Exercise?, primary: ExerciseLoadInput?) -> Bool {
        guard let exercise, let source = Catalog.exercise(id: set.exerciseID) else { return false }
        if exercise.movesBodyweight || source.movesBodyweight {
            return exercise.movesBodyweight == source.movesBodyweight
                && Set(exercise.load.map(\.id)) == Set(source.load.map(\.id))
        }
        guard Set(exercise.equipment) == Set(source.equipment) else { return false }
        if let primary {
            return source.load.contains { $0.id == primary.id && $0.unit == primary.unit }
        }
        return Set(exercise.load.map(\.id)) == Set(source.load.map(\.id))
    }
}

private extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}
