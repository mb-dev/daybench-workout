import SwiftUI
import WorkoutCore
import WorkoutFlow

@MainActor
extension EnvironmentValues {
    func openExercise(_ exerciseID: String?) {
        guard let exerciseID else { return }
        let exercise = Catalog.exercise(id: exerciseID)
        navigate(.exerciseHistory(
            exerciseID: exerciseID,
            exerciseName: exercise?.name ?? exerciseID,
            pattern: exercise?.pattern ?? "",
            usesLoggedSets: exercise?.logsAsSet ?? true
        ))
    }
}

// MARK: - Round header

struct RailHeaderRow: View {
    let model: HeaderRowModel

    var body: some View {
        HStack(spacing: 8) {
            Text(model.title.uppercased())
                .sessionFont(10, weight: .semibold)
                .tracking(1.2)
                .foregroundStyle(model.placement == .current ? Theme.ink : Theme.faint)
            if let detail = model.detail {
                Text(detail)
                    .sessionFont(10)
                    .foregroundStyle(Theme.faint)
            }
            Spacer()
        }
        .padding(.top, model.title.hasSuffix("1") ? 4 : 14)
        .appMotion(.stateChange, value: model.placement.rawValue)
    }
}

// MARK: - Exercise row

struct ExerciseRowView: View {
    let model: ExerciseRowModel
    var isReadOnly = false
    let onConfirm: () -> Void
    let onUnconfirm: () -> Void
    let onOpenSheet: () -> Void
    let onStopwatch: () -> Void
    let onSwap: (String) -> Void
    let onTempoToggle: () -> Void
    let onComplete: () -> Void
    let onSkip: () -> Void
    let onAdjustReps: (Int) -> Void
    let onFinishPartialTimed: () -> Void
    let onAdjustMetric: (ExerciseMetric, Int) -> Void
    let onEdit: () -> Void

    @Environment(\.self) private var environment

    private var isCurrent: Bool { model.placement == .current }
    private var isDone: Bool { model.placement == .done }
    private var canEditDone: Bool { model.editableSetID != nil && !isReadOnly }
    private var isTimed: Bool { model.timed != nil }

    private var usesStationControls: Bool {
        model.usesStationControls
    }

    var body: some View {
        Card(.row, isElevated: isCurrent) {
            HStack(alignment: .top, spacing: 10) {
                RoundedRectangle(cornerRadius: 2)
                    .fill(Theme.color(for: model.judgment))
                    .frame(width: 3)
                VStack(alignment: .leading, spacing: 7) {
                    titleLine
                    detailLines
                    pills
                    if isCurrent, let tempo = model.tempo {
                        TempoControlCluster(
                            readout: tempo,
                            onToggle: onTempoToggle,
                            // A drill waiting for its result is finished
                            // from the entry sheet, never past it.
                            onComplete: tempo.resultPrompt == nil ? onComplete : onOpenSheet,
                            onAdjustReps: onAdjustReps,
                            onFinishEarly: onComplete,
                            onEnterResult: onOpenSheet
                        )
                        .transition(.opacity.combined(with: .move(edge: .top)))
                    }
                    if isCurrent, let sided = model.sidedStopwatch {
                        SidedStopwatchCluster(
                            readout: sided,
                            onToggle: onStopwatch,
                            onOpenSheet: onOpenSheet
                        )
                        .transition(.opacity.combined(with: .move(edge: .top)))
                    }
                    if isCurrent, let timed = model.timed {
                        timedControls(timed)
                            .transition(.opacity.combined(with: .move(edge: .top)))
                    } else if isCurrent, !usesStationControls {
                        drillControls
                            .transition(.opacity.combined(with: .move(edge: .top)))
                    }
                }
                Spacer(minLength: 6)
                statusTrailing
                    .transition(.opacity)
            }
        }
        .opacity(model.placement == .upcoming ? 0.45 : 1)
        .scaleEffect(isCurrent ? 1 : 0.985)
        .appMotion(.stateChange, value: model.placement.rawValue)
        // Upcoming rows stay tappable: every logging control is already
        // gated on `isCurrent`, and the title opens the exercise's page so
        // the next move can be read while resting.
    }

    private var titleLine: some View {
        HStack(spacing: 6) {
            Button {
                environment.openExercise(model.exerciseID)
            } label: {
                Text(model.title)
                    .sessionFont(14, weight: .semibold)
                    .foregroundStyle(Theme.ink)
                    .multilineTextAlignment(.leading)
            }
            .buttonStyle(.plain)
            if let variation = model.variation {
                Chip(text: variation, color: Theme.dim)
            }
            if model.isOptional {
                Chip(text: "OPTIONAL", color: Theme.faint)
            }
            if !model.swapOptions.isEmpty {
                Menu {
                    ForEach(model.swapOptions) { option in
                        Button(option.name) { onSwap(option.id) }
                    }
                } label: {
                    Image(systemName: "arrow.triangle.2.circlepath")
                        .font(.caption2)
                        .foregroundStyle(Theme.faint)
                }
            }
        }
    }

    @ViewBuilder
    private var detailLines: some View {
        if let subtitle = model.subtitle {
            Text(subtitle)
                .sessionFont(11)
                .foregroundStyle(Theme.dim)
        }
        if let change = model.coachChange {
            Text("Coach · \(change)")
                .sessionFont(10, weight: .semibold)
                .foregroundStyle(Theme.matched)
                .fixedSize(horizontal: false, vertical: true)
        }
        if isCurrent, let coachNote = model.coachNote {
            Text("Coach: \(coachNote)")
                .sessionFont(11)
                .foregroundStyle(Theme.ink)
                .fixedSize(horizontal: false, vertical: true)
        }
        if isCurrent, let cue = model.cue {
            Text(cue)
                .sessionFont(10)
                .foregroundStyle(Theme.faint)
        }
        if isCurrent, let baseline = model.baseline {
            Text(baseline)
                .sessionFont(10)
                .foregroundStyle(Theme.faint)
        }
        if let layout = model.barbellPlateLayout {
            barbellPlates(layout)
        }
        if let note = model.noteEcho {
            Text(note)
                .sessionFont(10)
                .foregroundStyle(Theme.faint)
                .lineLimit(1)
        }
    }

    private func barbellPlates(_ layout: BarbellPlateLayout) -> some View {
        HStack(spacing: 3) {
            ForEach(Array(layout.leftPlates.enumerated()), id: \.offset) { _, plate in
                plateChip(plate)
            }
            Text("45 BAR")
                .sessionMono(8, weight: .bold)
                .foregroundStyle(Theme.ink)
                .padding(.horizontal, 6)
                .padding(.vertical, 4)
                .background(Theme.cardHi, in: Capsule())
            ForEach(Array(layout.rightPlates.enumerated()), id: \.offset) { _, plate in
                plateChip(plate)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Barbell plate layout")
        .accessibilityValue(plateLayoutAccessibilityValue(layout))
    }

    private func plateChip(_ plate: Double) -> some View {
        Text(Format.compact(plate))
            .sessionMono(8, weight: .bold)
            .foregroundStyle(Theme.matched)
            .frame(minWidth: 18)
            .padding(.horizontal, 2)
            .padding(.vertical, 5)
            .background(Theme.cardHi, in: RoundedRectangle(cornerRadius: 3))
    }

    private func plateLayoutAccessibilityValue(_ layout: BarbellPlateLayout) -> String {
        let plates = layout.platesPerSide.map { Format.compact($0) }.joined(separator: ", ")
        return "\(Format.compact(layout.totalWeight)) pounds total, \(plates.isEmpty ? "empty" : plates) pounds per side"
    }

    @ViewBuilder
    private var pills: some View {
        if !model.pills.isEmpty, isCurrent || isDone {
            HStack(spacing: 6) {
                ForEach(model.pills) { pill in
                    pillCell(pill)
                }
            }
            .padding(.top, 1)
        }
    }

    @ViewBuilder
    private func pillCell(_ pill: ExerciseRowModel.PillModel) -> some View {
        if isCurrent || canEditDone {
            Button {
                canEditDone ? onEdit() : onOpenSheet()
            } label: {
                pillText(pill)
            }
            .buttonStyle(.plain)
        } else {
            pillText(pill)
        }
    }

    private func pillText(_ pill: ExerciseRowModel.PillModel) -> some View {
        Text("\(pill.value) \(pill.label)")
            .sessionMono(11, weight: pill.isPlaceholder ? .regular : .bold)
            .foregroundStyle(pill.isPlaceholder ? Theme.dim : Theme.ink)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(Theme.cardHi, in: Capsule())
    }

    @ViewBuilder
    private var statusTrailing: some View {
        if isCurrent, isTimed || model.sidedStopwatch != nil {
            EmptyView()
        } else if isCurrent, usesStationControls {
            stationTrailing
        } else if canEditDone {
            editButton
        } else {
            finishedStatus
        }
    }

    @ViewBuilder
    private var stationTrailing: some View {
        if model.isStopwatch, !model.isConfirmed {
            Button(action: onStopwatch) {
                if let seconds = model.stopwatchSeconds {
                    HStack(spacing: 4) {
                        Image(systemName: "stop.fill")
                        Text(seconds.mmss)
                            .monospacedDigit()
                            .contentTransition(.numericText())
                    }
                    .sessionMono(13, weight: .bold)
                    .foregroundStyle(Theme.matched)
                } else {
                    Image(systemName: "play.fill")
                        .foregroundStyle(Theme.ink)
                        .contentTransition(.symbolEffect(.replace))
                }
            }
            .buttonStyle(AppPressButtonStyle())
            .appMotion(.numeric, value: model.stopwatchSeconds ?? 0)
            .frame(width: 60, height: 34)
        } else {
            Button {
                model.isConfirmed ? onUnconfirm() : onConfirm()
            } label: {
                Image(systemName: model.isConfirmed ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 24))
                    .foregroundStyle(model.isConfirmed ? Theme.beat : Theme.faint)
                    .contentTransition(.symbolEffect(.replace))
                    .appMotion(.stateChange, value: model.isConfirmed)
            }
            .buttonStyle(AppPressButtonStyle())
            .accessibilityIdentifier("confirm-station")
        }
    }

    private var editButton: some View {
        Button(action: onEdit) {
            Image(systemName: "square.and.pencil")
                .font(.system(size: 18))
                .foregroundStyle(Theme.faint)
        }
        .buttonStyle(.plain)
        .frame(width: 44, height: 34)
        .accessibilityIdentifier("edit-logged-set")
    }

    @ViewBuilder
    private var finishedStatus: some View {
        switch model.status {
        case .confirmed:
            Image(systemName: "checkmark")
                .font(.caption)
                .foregroundStyle(Theme.beat)
        case .skipped, .passed:
            Text("skipped")
                .sessionFont(10)
                .foregroundStyle(Theme.faint)
        case .pending:
            EmptyView()
        }
    }

    private var drillControls: some View {
        HStack(spacing: 14) {
            Button("Log details") { onOpenSheet() }
                .sessionFont(11, weight: .semibold)
                .foregroundStyle(Theme.dim)
            Spacer()
            Button("Skip") { onSkip() }
                .sessionFont(11, weight: .semibold)
                .foregroundStyle(Theme.dim)
                .accessibilityIdentifier("skip-exercise")
        }
    }

    private func timedControls(_ timed: ExerciseRowModel.TimedReadout) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                Button(action: onTempoToggle) {
            Image(systemName: timedTransportIcon(timed.mode))
                        .font(.system(size: 30))
                        .foregroundStyle(Theme.ink)
                        .contentTransition(.symbolEffect(.replace))
                }
                .buttonStyle(AppPressButtonStyle())
                .appMotion(.stateChange, value: timed.mode)
                .accessibilityIdentifier("timed-toggle")
                WorkoutTimerText(
                    seconds: timed.secondsRemaining,
                    format: .minutesAndSeconds,
                    size: 24
                )
                SwiftUI.ProgressView(
                    value: Double(timed.totalSeconds - timed.secondsRemaining),
                    total: Double(max(timed.totalSeconds, 1))
                )
                .tint(timed.secondsRemaining <= 5 && timed.secondsRemaining > 0 ? Theme.missed : Theme.matched)
                .appMotion(.numeric, value: timed.secondsRemaining)
                if let heartRate = timed.heartRate {
                    HStack(spacing: 3) {
                        Image(systemName: "heart.fill")
                            .font(.caption2)
                        Text("\(heartRate)")
                            .sessionMono(14, weight: .bold)
                            .monospacedDigit()
                    }
                    .foregroundStyle(Theme.color(forZone: timed.zone))
                }
            }
            HStack(spacing: 8) {
                ForEach(model.metrics) { metric in
                    MetricDialControl(
                        label: metric.label,
                        value: metric.value,
                        onAdjust: { onAdjustMetric(metric.metric, $0) }
                    )
                }
                Spacer()
                if let partialFinish = timed.partialFinish {
                    Button(action: onFinishPartialTimed) {
                        Text(partialFinish.title)
                            .sessionFont(11, weight: .semibold)
                            .foregroundStyle(Theme.bg)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(Theme.beat, in: Capsule())
                    }
                    .buttonStyle(AppPressButtonStyle())
                    .accessibilityIdentifier(partialFinish.accessibilityIdentifier)
                }
                Button("Skip") { onSkip() }
                    .sessionFont(11, weight: .semibold)
                    .foregroundStyle(Theme.dim)
                    .accessibilityIdentifier("skip-timed")
            }
        }
    }

    private func timedTransportIcon(_ mode: TimedRunState.Mode) -> String {
        mode == .running ? "pause.fill" : "play.fill"
    }
}

/// A per-side stopwatch hold's controls, laid out like a guided stretch's
/// (`TempoControlCluster`): transport on the left, the side and running
/// time beside it, the manual check on the right.
struct SidedStopwatchCluster: View {
    let readout: ExerciseRowModel.SidedStopwatchReadout
    let onToggle: () -> Void
    let onOpenSheet: () -> Void

    private var isRunning: Bool { readout.runningSeconds != nil }

    var body: some View {
        HStack(spacing: 12) {
            Button(action: onToggle) {
                Image(systemName: isRunning ? "stop.fill" : "play.fill")
                    .font(.system(size: 30))
                    .foregroundStyle(Theme.ink)
                    .contentTransition(.symbolEffect(.replace))
            }
            .buttonStyle(AppPressButtonStyle())
            .appMotion(.stateChange, value: isRunning)
            .accessibilityIdentifier("stopwatch-toggle")

            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 6) {
                    Text("Hold")
                        .sessionFont(12, weight: .semibold)
                        .foregroundStyle(Theme.ink)
                    if let seconds = readout.runningSeconds {
                        WorkoutTimerText(seconds: seconds, format: .seconds, size: 13, isPaused: false)
                            .accessibilityIdentifier("stopwatch-seconds")
                    }
                }
                HStack(spacing: 6) {
                    Text(progressLabel)
                        .sessionFont(11, weight: .semibold)
                        .foregroundStyle(Theme.dim)
                    Chip(text: readout.side.displayName, color: Theme.dim)
                }
            }
            Spacer()
            Button(action: onOpenSheet) {
                Image(systemName: "checkmark.circle")
                    .font(.system(size: 24))
                    .foregroundStyle(Theme.faint)
            }
            .buttonStyle(AppPressButtonStyle())
            .accessibilityIdentifier("confirm-station")
        }
    }

    private var progressLabel: String {
        guard let left = readout.leftSeconds else { return "Left, then right" }
        return "Left \(left.holdText) · now right"
    }
}

struct TempoControlCluster: View {
    let readout: ExerciseRowModel.TempoReadout
    let onToggle: () -> Void
    let onComplete: () -> Void
    let onAdjustReps: (Int) -> Void
    var onFinishEarly: (() -> Void)?
    var onEnterResult: (() -> Void)?

    private var showsFinishEarly: Bool {
        onFinishEarly != nil && readout.partialFinish != nil
    }

    private var showsManualComplete: Bool {
        readout.mode == .idle || readout.mode == .complete
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                Button(action: onToggle) {
                    Image(systemName: transportIcon)
                        .font(.system(size: 30))
                        .foregroundStyle(Theme.ink)
                        .contentTransition(.symbolEffect(.replace))
                }
                .buttonStyle(AppPressButtonStyle())
                .appMotion(.stateChange, value: readout.mode)
                .accessibilityIdentifier("tempo-toggle")

                if readout.mode == .awaitingRepCount {
                    HStack(spacing: 10) {
                        Button { onAdjustReps(-1) } label: {
                            Image(systemName: "minus.circle")
                                .foregroundStyle(Theme.dim)
                        }
                        .buttonStyle(AppPressButtonStyle())
                        Text("\(readout.pendingRepCount) reps")
                            .sessionMono(15, weight: .bold)
                            .foregroundStyle(Theme.ink)
                            .contentTransition(.numericText())
                            .appMotion(.numeric, value: readout.pendingRepCount)
                        Button { onAdjustReps(1) } label: {
                            Image(systemName: "plus.circle")
                                .foregroundStyle(Theme.dim)
                        }
                        .buttonStyle(AppPressButtonStyle())
                    }
                } else {
                    VStack(alignment: .leading, spacing: 1) {
                        HStack(spacing: 6) {
                            if let step = readout.stepLabel {
                                Text(step)
                                    .sessionFont(12, weight: .semibold)
                                    .foregroundStyle(Theme.ink)
                            }
                            if readout.mode == .running || (readout.mode == .paused && readout.secondsRemaining > 0) {
                                WorkoutTimerText(
                                    seconds: readout.secondsRemaining,
                                    format: .seconds,
                                    size: 13,
                                    isPaused: readout.mode == .paused
                                )
                                    .accessibilityIdentifier("tempo-seconds")
                            }
                        }
                        HStack(spacing: 6) {
                            Text(readout.progressLabel)
                                .sessionFont(11, weight: .semibold)
                                .foregroundStyle(Theme.dim)
                            if let side = readout.sideLabel {
                                Chip(text: side, color: Theme.dim)
                            }
                        }
                    }
                }
                Spacer()
                if showsManualComplete {
                    Button(action: onComplete) {
                        Image(systemName: readout.mode == .complete ? "checkmark.circle.fill" : "checkmark.circle")
                            .font(.system(size: 24))
                            .foregroundStyle(readout.mode == .complete ? Theme.beat : Theme.faint)
                    }
                    .buttonStyle(AppPressButtonStyle())
                    .accessibilityIdentifier("advance-activity")
                }
            }
            if let note = readout.repCountNote {
                Text(note)
                    .sessionFont(11)
                    .foregroundStyle(Theme.faint)
            }
            if showsFinishEarly, let onFinishEarly, let partialFinish = readout.partialFinish {
                Button(action: onFinishEarly) {
                    Text(partialFinish.title)
                        .sessionFont(12, weight: .semibold)
                        .foregroundStyle(Theme.bg)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(Theme.beat, in: Capsule())
                }
                .buttonStyle(AppPressButtonStyle())
                .accessibilityIdentifier(partialFinish.accessibilityIdentifier)
            }
            if let onEnterResult, let prompt = readout.resultPrompt {
                Button(action: onEnterResult) {
                    Text(prompt)
                        .sessionFont(12, weight: .semibold)
                        .foregroundStyle(Theme.bg)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(Theme.beat, in: Capsule())
                }
                .buttonStyle(AppPressButtonStyle())
                .accessibilityIdentifier("enter-result")
            }
        }
        .padding(.top, 4)
    }

    private var transportIcon: String {
        switch readout.mode {
        case .running where readout.endsHoldOnTap: "stop.fill"
        case .running, .speaking: "pause.fill"
        case .awaitingRepCount: "checkmark.circle.fill"
        default: "play.fill"
        }
    }
}

// MARK: - Rest row

struct RestRowView: View {
    let model: RestRowModel
    let onToggle: () -> Void
    let onSkip: () -> Void

    private var isCurrent: Bool { model.placement == .current }

    var body: some View {
        Card(.row, isElevated: isCurrent) {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(model.isStretch ? model.title : "Rest")
                        .sessionFont(13, weight: .semibold)
                        .foregroundStyle(Theme.dim)
                    Spacer()
                    if isCurrent {
                        Button("Skip Rest") { onSkip() }
                            .sessionFont(11, weight: .semibold)
                            .foregroundStyle(Theme.dim)
                            .accessibilityIdentifier("skip-rest")
                    }
                }
                if isCurrent, let tempo = model.tempo {
                    TempoControlCluster(
                        readout: tempo,
                        onToggle: onToggle,
                        onComplete: onSkip,
                        onAdjustReps: { _ in }
                    )
                } else if isCurrent, let remaining = model.secondsRemaining, let total = model.totalSeconds, total > 0 {
                    HStack(spacing: 10) {
                        WorkoutTimerText(seconds: remaining, format: .minutesAndSeconds, size: 20)
                        SwiftUI.ProgressView(value: Double(total - remaining), total: Double(total))
                            .tint(remaining <= 5 && remaining > 0 ? Theme.missed : Theme.matched)
                            .appMotion(.numeric, value: remaining)
                    }
                }
            }
        }
        .opacity(model.placement == .upcoming ? 0.45 : 1)
        .scaleEffect(isCurrent ? 1 : 0.985)
        .appMotion(.stateChange, value: model.placement.rawValue)
        .allowsHitTesting(isCurrent)
    }
}

struct MetricDialControl: View {
    let label: String
    let value: Int
    let onAdjust: (Int) -> Void

    var body: some View {
        HStack(spacing: 4) {
            Button { onAdjust(-5) } label: {
                Image(systemName: "minus")
                    .font(.caption2)
                    .foregroundStyle(Theme.dim)
                    .frame(width: 22, height: 22)
                    .background(Theme.cardHi, in: Circle())
            }
            .buttonStyle(AppPressButtonStyle())
            VStack(spacing: 0) {
                Text("\(value)")
                    .sessionMono(12, weight: .bold)
                    .foregroundStyle(Theme.ink)
                    .monospacedDigit()
                    .contentTransition(.numericText())
                    .appMotion(.numeric, value: value)
                Text(label)
                    .sessionFont(8)
                    .foregroundStyle(Theme.faint)
            }
            .frame(minWidth: 30)
            Button { onAdjust(5) } label: {
                Image(systemName: "plus")
                    .font(.caption2)
                    .foregroundStyle(Theme.dim)
                    .frame(width: 22, height: 22)
                    .background(Theme.cardHi, in: Circle())
            }
            .buttonStyle(AppPressButtonStyle())
        }
    }
}
