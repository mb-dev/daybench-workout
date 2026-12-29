import Foundation
import SwiftData
import WorkoutCore

/// Live Activity + completion-screen derivations — read from the same
/// state everything else reads.
public extension SessionEngine {

    func displayName(for group: StepGroups.Group) -> String {
        switch group {
        case .stations:
            return "Circuit"
        case .single(let index):
            guard let item = state?.plan.items[safe: index] else { return workoutName }
            switch item.prescription {
            case .rest: return "Rest"
            case .effort, .tempo, .restPause, .timed:
                return exercise(for: item)?.name ?? item.exerciseName ?? "Exercise"
            }
        }
    }

    var liveActivitySnapshot: SessionLiveActivitySnapshot? {
        guard phase != .notStarted, phase != .complete else { return nil }
        switch phase {
        case .rest:
            let next = groups[safe: (state?.groupIndex ?? 0) + 1].map(displayName(for:))
            let startedAt = state?.groupStartedAt
            let endsAt = startedAt?.addingTimeInterval(TimeInterval(restTotalSeconds))
            return SessionLiveActivitySnapshot(
                workoutName: workoutName,
                kind: .rest,
                title: "Rest",
                nextStationName: next,
                secondsRemaining: restSecondsRemaining,
                totalSeconds: restTotalSeconds,
                countdownStartedAt: startedAt,
                countdownEndsAt: endsAt,
                stepNumber: stepNumber,
                totalSteps: totalSteps,
                positionText: workPosition?.text
            )
        case .timed:
            guard let exercise = currentTimedExercise else { return nil }
            let startedAt = state?.timed.runStartedAt
            let secondsAtStart = max(0, timedTotalSeconds - (state?.timed.elapsedBeforePause ?? 0))
            let endsAt = startedAt?.addingTimeInterval(TimeInterval(secondsAtStart))
            return SessionLiveActivitySnapshot(
                workoutName: workoutName,
                kind: .timed,
                title: exercise.name,
                subtitle: exercise.target?.summary,
                secondsRemaining: timedSecondsRemaining,
                totalSeconds: timedTotalSeconds,
                countdownStartedAt: startedAt,
                countdownEndsAt: endsAt,
                liveHeartRate: currentTimedHeartRate.map { Int($0.rounded()) },
                zoneState: timedZoneState,
                stepNumber: stepNumber,
                totalSteps: totalSteps,
                positionText: workPosition?.text
            )
        default:
            if let context = currentTempoContext,
               context.tempo.mode != .idle,
               context.tempo.mode != .complete {
                let isRunning = context.tempo.mode == .running
                let deadline = isRunning
                    ? context.anchor?.addingTimeInterval(TimeInterval(context.tempo.remainingInStep))
                    : nil
                let step = TempoRunner.currentStep(context.tempo, exercise: context.exercise)
                let side = TempoRunner.sideLabel(
                    pass: context.tempo.pass,
                    totalPasses: context.tempo.totalPasses,
                    sides: context.exercise.sides
                )
                let rep = TempoRunner.repetitionNumber(
                    pass: context.tempo.pass,
                    totalPasses: context.tempo.totalPasses,
                    sides: context.exercise.sides
                )
                let detail = [step?.label, side.map { "\($0) side" }, "Rep \(rep)"].compactMap { $0 }.joined(separator: " · ")
                return SessionLiveActivitySnapshot(
                    workoutName: workoutName,
                    kind: .tempo,
                    title: context.exercise.name,
                    subtitle: detail,
                    secondsRemaining: context.tempo.remainingInStep > 0 ? context.tempo.remainingInStep : nil,
                    totalSeconds: step?.timing.maximumSeconds,
                    countdownStartedAt: isRunning ? context.anchor : nil,
                    countdownEndsAt: deadline,
                    stepNumber: stepNumber,
                    totalSteps: totalSteps,
                positionText: workPosition?.text
                )
            }
            let title = currentGroup.map(displayName(for:)) ?? workoutName
            return SessionLiveActivitySnapshot(
                workoutName: workoutName,
                kind: .working,
                title: title,
                stepNumber: stepNumber,
                totalSteps: totalSteps,
                positionText: workPosition?.text
            )
        }
    }

    /// The next haptics Watch can schedule without relying on message
    /// delivery at each beat. A new generation is emitted only when the
    /// underlying deadline/phase changes.
    var watchHapticSchedule: WatchHapticSchedule? {
        guard let state, phase != .notStarted, phase != .complete else { return nil }

        if let deadline = liveActivitySnapshot?.countdownEndsAt {
            return countdownHapticSchedule(
                sessionID: state.sessionRowID,
                generation: "\(phase)-\(deadline.timeIntervalSinceReferenceDate)",
                deadline: deadline
            )
        }

        if let context = currentTempoContext,
           context.tempo.mode == .running,
           let anchor = context.anchor {
            let deadline = anchor.addingTimeInterval(TimeInterval(context.tempo.remainingInStep))
            return countdownHapticSchedule(
                sessionID: state.sessionRowID,
                generation: "tempo-\(context.item.id)-\(context.tempo.pass)-\(context.tempo.stepIndex)-\(deadline.timeIntervalSinceReferenceDate)",
                deadline: deadline,
                includesPhaseCue: true
            )
        }

        return WatchHapticSchedule(
            sessionID: state.sessionRowID,
            generation: "idle-\(state.groupIndex)",
            events: []
        )
    }

    /// What the Watch should show right now: the station lines being worked,
    /// or, during a rest, the sets coming up. Derived from `rows` — the list
    /// the phone renders — so the two can never disagree. Holds no per-second
    /// values: it is equal from tick to tick unless the athlete would read
    /// something different.
    var watchSessionCard: WatchSessionCard? {
        guard let state, phase != .notStarted, phase != .complete else { return nil }
        let rows = self.rows
        let sessionID = state.sessionRowID

        func stationRows(where predicate: (ExerciseRowModel) -> Bool) -> [ExerciseRowModel] {
            rows.compactMap { row in
                if case .exercise(let model) = row, model.usesStationControls, predicate(model) { return model }
                return nil
            }
        }

        func heading(above first: ExerciseRowModel) -> String? {
            var latest: String?
            for row in rows {
                if case .header(let header) = row { latest = header.title }
                if case .exercise(let model) = row, model.id == first.id { return latest }
            }
            return nil
        }

        if phase == .rest {
            let endsAt = liveActivitySnapshot?.countdownEndsAt
            let currentGroupIndex = state.groupIndex
            let upcoming = stationRows { $0.placement == .upcoming }
            let nextGroupIndex = upcoming
                .compactMap { model in
                    state.plan.items.firstIndex { $0.id == model.itemID }.map(groupIndex(containing:))
                }
                .filter { $0 > currentGroupIndex }
                .min()
            let next = upcoming.filter { model in
                guard let index = state.plan.items.firstIndex(where: { $0.id == model.itemID }) else { return false }
                return groupIndex(containing: index) == nextGroupIndex
            }
            return WatchSessionCard(
                sessionID: sessionID,
                heading: "Rest",
                countdownEndsAt: endsAt,
                lines: next.map(watchCardLine(for:))
            )
        }

        let current = stationRows { $0.placement == .current }
        guard let first = current.first else { return nil }
        return WatchSessionCard(
            sessionID: sessionID,
            heading: heading(above: first) ?? workoutName,
            countdownEndsAt: nil,
            lines: current.map(watchCardLine(for:))
        )
    }

    private func watchCardLine(for row: ExerciseRowModel) -> WatchSessionCard.Line {
        let item = state?.plan.items.first { $0.id == row.itemID }

        let loads = row.pills
            .filter { !$0.isPlaceholder && $0.id != "effort" && $0.id != "first-set" }
            .map(\.value)
            .joined(separator: " + ")
        var effort: String?
        if let pill = row.pills.first(where: { $0.id == "effort" }), !pill.isPlaceholder {
            effort = row.isStopwatch ? "\(pill.value) \(pill.label)" : pill.value
        }
        let target: String?
        switch (loads.isEmpty ? nil : loads, effort) {
        case let (load?, effort?): target = "\(load) × \(effort)"
        case let (load?, nil): target = load
        case let (nil, effort?): target = effort
        case (nil, nil): target = nil
        }

        var scheme: String?
        if let item {
            scheme = state?.plan.targetText(for: item, unit: exercise(for: item)?.effortUnit ?? .reps)
        }

        var plates: String?
        if let layout = row.barbellPlateLayout {
            plates = layout.platesPerSide.isEmpty
                ? "bar only"
                : layout.platesPerSide.map { Format.compact($0) }.joined(separator: " + ") + " per side"
        }

        return WatchSessionCard.Line(
            id: row.itemID,
            name: row.title,
            variation: row.variation,
            target: target,
            scheme: scheme,
            plates: plates,
            last: row.baseline,
            isDone: row.isConfirmed
        )
    }

    var tempoAudioSchedule: TempoAudioSchedule? {
        guard let context = currentTempoContext,
              context.tempo.mode == .running,
              let anchor = context.anchor else { return nil }
        let deadline = anchor.addingTimeInterval(TimeInterval(context.tempo.remainingInStep))
        let projection = projectedTempoCues(
            from: context.tempo,
            exercise: context.exercise,
            anchor: anchor
        )
        return TempoAudioSchedule(
            generation: "\(context.item.id)-\(context.tempo.audioGeneration ?? String(anchor.timeIntervalSinceReferenceDate))",
            phaseStartedAt: anchor,
            deadline: deadline,
            cues: projection.cues,
            coverageEndsAt: projection.coverageEndsAt
        )
    }

    private var currentTempoContext: (item: PlannedItem, exercise: Exercise, tempo: TempoState, anchor: Date?)? {
        guard let state, let currentGroup else { return nil }
        for index in currentGroup.itemIndices {
            guard let item = state.plan.items[safe: index],
                  let tempo = state.entries[item.id]?.tempo,
                  let exercise = exercise(for: item) else { continue }
            if tempo.mode == .running { return (item, exercise, tempo, tempo.lastAdvancedAt) }
        }
        for index in currentGroup.itemIndices {
            guard let item = state.plan.items[safe: index],
                  let tempo = state.entries[item.id]?.tempo,
                  let exercise = exercise(for: item),
                  tempo.mode != .idle,
                  tempo.mode != .complete else { continue }
            return (item, exercise, tempo, tempo.lastAdvancedAt)
        }
        return nil
    }

    private func projectedTempoCues(
        from tempo: TempoState,
        exercise: Exercise,
        anchor: Date
    ) -> (cues: [TempoAudioSchedule.Cue], coverageEndsAt: Date) {
        var projected = tempo
        var cursor = anchor
        var cues: [TempoAudioSchedule.Cue] = []
        var isPhaseStart = true
        var iterations = 0

        while projected.mode == .running, iterations < 7_200 {
            let kind: TempoAudioSchedule.Cue.Kind
            // A phase boundary is more important than the generic final-three
            // count. Short tempos such as a 2-3-1
            // otherwise render every beat as the identical countdown sound,
            // making Lower -> Hold -> Lift feel as though phases were skipped.
            if isPhaseStart {
                kind = .phase
            } else if TempoRunner.isInFinalCount(projected, exercise: exercise) {
                kind = .countdown
            } else {
                kind = .beat
            }
            cues.append(.init(date: cursor, kind: kind))

            let oldPass = projected.pass
            let oldStep = projected.stepIndex
            let effects = TempoRunner.tick(&projected, exercise: exercise)
            cursor = cursor.addingTimeInterval(1)
            iterations += 1
            isPhaseStart = projected.pass != oldPass || projected.stepIndex != oldStep

            if projected.mode != .running {
                let terminalKind: TempoAudioSchedule.Cue.Kind = effects.contains(.completed)
                    ? .completion
                    : .transition
                cues.append(.init(date: cursor, kind: terminalKind))
            }
        }

        return (cues, cursor.addingTimeInterval(0.08))
    }

    private func countdownHapticSchedule(
        sessionID: String,
        generation: String,
        deadline: Date,
        includesPhaseCue: Bool = false
    ) -> WatchHapticSchedule {
        var events: [WatchHapticSchedule.Event] = []
        let observedAt = clock.now()
        if includesPhaseCue {
            events.append(.init(date: observedAt, cue: .phase))
        }
        for offset in stride(from: 3, through: 1, by: -1) {
            let date = deadline.addingTimeInterval(TimeInterval(-offset))
            if date > observedAt {
                events.append(.init(date: date, cue: .countdown))
            }
        }
        events.append(.init(date: deadline, cue: .completion))
        return WatchHapticSchedule(sessionID: sessionID, generation: generation, events: events)
    }

    // MARK: - Completion summary

    struct CompletedSessionSummary {
        public var name: String
        public var roundCount: Int
        public var setCount: Int
        public var exerciseCount: Int
        public var note: String?
    }

    var completedSessionSummary: CompletedSessionSummary? {
        guard let activeSession else { return nil }
        return CompletedSessionSummary(
            name: activeSession.workoutName,
            roundCount: activeSession.countedRounds,
            setCount: activeSession.totalSets,
            exerciseCount: Set(activeSession.loggedSets.map(\.exerciseID)).count,
            note: activeSession.note
        )
    }

    var completedProgressComparisons: [CompletedExerciseProgress] {
        guard let activeSession, let modelContext else { return [] }
        return CompletedWorkoutProgressEngine.comparisons(
            session: activeSession,
            targetSnapshots: completedTargetSnapshots,
            context: modelContext
        )
    }

    var completedWorkoutWins: CompletedWorkoutWins? {
        guard let activeSession, let modelContext else { return nil }
        return TrainingAchievementEngine.completedWins(
            session: activeSession,
            targetSnapshots: completedTargetSnapshots,
            comparisons: completedProgressComparisons,
            context: modelContext,
            programStore: programStore
        )
    }

    private var completedTargetSnapshots: [SessionTargetSnapshot] {
        guard let activeSession, let modelContext else { return [] }
        let sessionID = activeSession.id
        let descriptor = FetchDescriptor<SessionTargetSnapshot>(
            predicate: #Predicate { $0.sessionID == sessionID }
        )
        return (try? modelContext.fetch(descriptor)) ?? []
    }
}

private extension TempoTiming {
    var maximumSeconds: Int? {
        switch self {
        case .fixed(let seconds): seconds
        case .adjustable(_, let max): max
        case .spoken: nil
        }
    }
}
