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

private extension ExerciseRowModel.PillModel {
    /// "Bodyweight" instead of a number.
    var isWord: Bool { !value.contains(where: \.isNumber) && value.count > 2 }
}

// MARK: - Round header

struct RailHeaderRow: View {
    let model: HeaderRowModel

    var body: some View {
        HStack(spacing: 8) {
            Text(model.title.uppercased())
                .sessionFont(11, weight: .semibold)
                .tracking(1.2)
                .foregroundStyle(model.placement == .current ? Theme.ink : Theme.faint)
            if let detail = model.detail {
                Text(detail)
                    .sessionFont(11)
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
    /// What the set just logged was worth, shown here for a moment.
    var win: TrainingAchievement?
    var isReadOnly = false
    /// Opens the number pad on one of the card's numbers.
    var onOpenField: (String) -> Void = { _ in }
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

    private let unit = WeightUnit.current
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
                    if isCurrent { numbers }
                    detailLines
                    // A removed set keeps its numbers for Undo, but was not lifted.
                    if isDone, model.status == .confirmed { pills }
                    if let win {
                        LiveWinLine(win: win)
                            .transition(.opacity)
                    }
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
        .scaleEffect(isCurrent ? 1 : 0.985)
        .appMotion(.stateChange, value: model.placement.rawValue)
        .appMotion(.stateChange, value: win != nil)
        // Upcoming rows stay tappable: every logging control is already
        // gated on `isCurrent`, and the title opens the exercise's page so
        // the next move can be read while resting.
    }

    private var titleLine: some View {
        HStack(alignment: .top, spacing: 6) {
            WrapRow {
                Button {
                    environment.openExercise(model.exerciseID)
                } label: {
                    Text(model.title)
                        .sessionFont(isCurrent ? 16 : 14, weight: .semibold)
                        .foregroundStyle(model.placement == .upcoming ? Theme.dim : Theme.ink)
                        .multilineTextAlignment(.leading)
                        .frame(minHeight: isCurrent ? 44 : 22)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                if let variation = model.variation {
                    Chip(text: variation, color: Theme.dim)
                }
                if model.isOptional {
                    Chip(text: "Optional", color: Theme.faint)
                }
            }
            if isCurrent, !model.swapOptions.isEmpty {
                Menu {
                    Section("Swap exercise for") {
                        ForEach(model.swapOptions) { option in
                            Button(option.name) { onSwap(option.id) }
                        }
                    }
                } label: {
                    Image(systemName: "arrow.triangle.2.circlepath")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(Theme.ink)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("Swap exercise")
            }
        }
    }

    @ViewBuilder
    private var detailLines: some View {
        if let subtitle = model.subtitle {
            detail(subtitle, color: model.placement == .upcoming ? Theme.faint : Theme.dim)
        }
        if let change = model.coachChange {
            Text("Coach · \(change)")
                .sessionFont(13, weight: .semibold)
                .foregroundStyle(Theme.ink)
                .fixedSize(horizontal: false, vertical: true)
        }
        if isCurrent, let coachNote = model.coachNote {
            detail("Coach: \(coachNote)", color: Theme.ink)
        }
        if isCurrent, let baseline = model.baseline {
            detail(baseline)
        }
        if let layout = model.barbellPlateLayout {
            barbellPlates(layout)
        }
        if isCurrent, let cue = model.cue {
            detail(cue)
        }
        if let note = model.noteEcho {
            detail(note)
                .lineLimit(1)
        }
    }

    private func detail(_ text: String, color: Color = Theme.dim) -> some View {
        Text(text)
            .sessionFont(13)
            .foregroundStyle(color)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func barbellPlates(_ layout: BarbellPlateLayout) -> some View {
        WrapRow(spacing: 3) {
            ForEach(Array(layout.leftPlates.enumerated()), id: \.offset) { _, plate in
                plateChip(plate)
            }
            Text("\(Format.compact(layout.barWeight)) \(unit.label) bar")
                .sessionMono(13, weight: .bold)
                .foregroundStyle(Theme.ink)
                .padding(.horizontal, 6)
                .padding(.vertical, 4)
                .background(Theme.cardHi, in: Capsule())
                .overlay { Capsule().stroke(Theme.edge, lineWidth: 1) }
            ForEach(Array(layout.rightPlates.enumerated()), id: \.offset) { _, plate in
                plateChip(plate)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Plates")
        .accessibilityValue(plateLayoutAccessibilityValue(layout))
    }

    private func plateChip(_ plate: Double) -> some View {
        Text(Format.compact(plate))
            .sessionMono(13, weight: .bold)
            .foregroundStyle(Theme.ink)
            .frame(minWidth: 18)
            .padding(.horizontal, 2)
            .padding(.vertical, 5)
            .background(Theme.cardHi, in: RoundedRectangle(cornerRadius: 3))
            .overlay { RoundedRectangle(cornerRadius: 3).stroke(Theme.edge, lineWidth: 1) }
    }

    private func plateLayoutAccessibilityValue(_ layout: BarbellPlateLayout) -> String {
        let plates = layout.platesPerSide.map { Format.compact($0) }.joined(separator: ", ")
        let perSide = plates.isEmpty ? "no plates" : "\(plates) on each side"
        return "\(Format.compact(layout.totalWeight)) \(unit.spokenName) in all, bar \(Format.compact(layout.barWeight)), \(perSide)"
    }

    /// The weight and reps of the current set, read at arm's length. Each
    /// opens the number pad on itself.
    @ViewBuilder
    private var numbers: some View {
        if !model.pills.isEmpty {
            AdaptiveRow(alignment: .firstTextBaseline, spacing: 14, stackedSpacing: 2) {
                ForEach(model.pills) { pill in
                    Button { onOpenField(pill.editorFieldID) } label: {
                        HStack(alignment: .firstTextBaseline, spacing: 5) {
                            Text(pill.value)
                                .sessionMono(pill.isWord ? 24 : 34, weight: .bold)
                                .foregroundStyle(pill.isPlaceholder ? Theme.dim : Theme.ink)
                                .minimumScaleFactor(0.5)
                            if !pill.label.isEmpty {
                                Text(pill.label)
                                    .sessionFont(13, weight: .semibold)
                                    .foregroundStyle(Theme.dim)
                            }
                        }
                        .lineLimit(1)
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint("Opens the number pad")
                    .accessibilityIdentifier("number-\(pill.id)")
                }
            }
        }
    }

    /// A finished set's numbers: all of them open the correction.
    @ViewBuilder
    private var pills: some View {
        if !model.pills.isEmpty {
            let row = WrapRow {
                ForEach(model.pills) { pill in
                    Text(pill.label.isEmpty ? pill.value : "\(pill.value) \(pill.label)")
                        .sessionMono(13, weight: pill.isPlaceholder ? .regular : .bold)
                        .foregroundStyle(pill.isPlaceholder ? Theme.dim : Theme.ink)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(Theme.cardHi, in: Capsule())
                }
            }
            if canEditDone {
                Button(action: onEdit) { row }
                    .buttonStyle(.plain)
                    .accessibilityHint("Corrects this set")
            } else {
                row
            }
        }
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
                    .sessionMono(16, weight: .bold)
                    .foregroundStyle(Theme.ink)
                } else {
                    Image(systemName: "play.fill")
                        .font(.system(size: 22))
                        .foregroundStyle(Theme.ink)
                        .contentTransition(.symbolEffect(.replace))
                }
            }
            .buttonStyle(AppPressButtonStyle())
            .appMotion(.numeric, value: model.stopwatchSeconds ?? 0)
            .frame(minWidth: 60, minHeight: 44)
            .accessibilityLabel(model.stopwatchSeconds == nil ? "Start the clock" : "Stop the clock")
        } else {
            Button {
                model.isConfirmed ? onUnconfirm() : onConfirm()
            } label: {
                Image(systemName: model.isConfirmed ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 30))
                    .foregroundStyle(model.isConfirmed ? Theme.beat : Theme.ink)
                    .contentTransition(.symbolEffect(.replace))
                    .appMotion(.stateChange, value: model.isConfirmed)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(AppPressButtonStyle())
            .accessibilityLabel(model.isConfirmed ? "Undo this set" : "Log set")
            .accessibilityIdentifier("confirm-station")
        }
    }

    private var editButton: some View {
        Button(action: onEdit) {
            Image(systemName: "square.and.pencil")
                .font(.system(size: 18))
                .foregroundStyle(Theme.dim)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Correct set")
        .accessibilityIdentifier("edit-logged-set")
    }

    @ViewBuilder
    private var finishedStatus: some View {
        switch model.status {
        case .confirmed:
            Image(systemName: "checkmark")
                .sessionFont(14, weight: .bold)
                .foregroundStyle(Theme.beat)
                .accessibilityLabel("Done")
        case .skipped, .passed:
            Text("Skipped")
                .sessionFont(13)
                .foregroundStyle(Theme.faint)
        case .pending:
            EmptyView()
        }
    }

    private var drillControls: some View {
        HStack(spacing: 14) {
            if model.hasDetailsToLog {
                Button("Log details") { onOpenSheet() }
                    .buttonStyle(.app(.quiet, isCompact: true, fillsWidth: false))
            }
            Spacer()
            Button("Skip") { onSkip() }
                .buttonStyle(.app(.quiet, isCompact: true, fillsWidth: false))
                .accessibilityIdentifier("skip-exercise")
        }
    }

    private func timedControls(_ timed: ExerciseRowModel.TimedReadout) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                Button(action: onTempoToggle) {
                    TransportSymbol(name: timedTransportIcon(timed.mode))
                }
                .buttonStyle(AppPressButtonStyle())
                .accessibilityLabel(timed.mode == .running ? "Pause" : "Start")
                .appMotion(.stateChange, value: timed.mode)
                .accessibilityIdentifier("timed-toggle")
                WorkoutTimerText(
                    seconds: timed.secondsRemaining,
                    format: .minutesAndSeconds,
                    size: 34
                )
                SwiftUI.ProgressView(
                    value: Double(timed.totalSeconds - timed.secondsRemaining),
                    total: Double(max(timed.totalSeconds, 1))
                )
                .tint(Theme.ink)
                .appMotion(.numeric, value: timed.secondsRemaining)
                if let heartRate = timed.heartRate {
                    HStack(spacing: 3) {
                        Image(systemName: "heart.fill")
                            .sessionFont(13)
                        Text("\(heartRate)")
                            .sessionMono(16, weight: .bold)
                            .monospacedDigit()
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("Heart rate \(heartRate)")
                    .foregroundStyle(Theme.color(forZone: timed.zone))
                }
            }
            if !model.metrics.isEmpty {
                AdaptiveRow {
                    ForEach(model.metrics) { metric in
                        MetricDialControl(
                            label: metric.label,
                            value: metric.value,
                            onAdjust: { onAdjustMetric(metric.metric, $0) }
                        )
                    }
                }
            }
            HStack(spacing: 14) {
                if let partialFinish = timed.partialFinish {
                    Button(partialFinish.title, action: onFinishPartialTimed)
                        .buttonStyle(.app(.second, isCompact: true, fillsWidth: false))
                        .accessibilityIdentifier(partialFinish.accessibilityIdentifier)
                }
                Spacer()
                Button("Skip") { onSkip() }
                    .buttonStyle(.app(.quiet, isCompact: true, fillsWidth: false))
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
                TransportSymbol(name: isRunning ? "stop.fill" : "play.fill")
            }
            .buttonStyle(AppPressButtonStyle())
            .accessibilityLabel(isRunning ? "Stop" : "Start")
            .appMotion(.stateChange, value: isRunning)
            .accessibilityIdentifier("stopwatch-toggle")

            VStack(alignment: .leading, spacing: 1) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text("Hold")
                        .sessionFont(16, weight: .semibold)
                        .foregroundStyle(Theme.ink)
                    if let seconds = readout.runningSeconds {
                        WorkoutTimerText(seconds: seconds, format: .seconds, size: 34, isPaused: false)
                            .accessibilityIdentifier("stopwatch-seconds")
                    }
                }
                WrapRow {
                    Text(progressLabel)
                        .sessionFont(13, weight: .semibold)
                        .foregroundStyle(Theme.dim)
                    Chip(text: readout.side.displayName, color: Theme.dim)
                }
            }
            Spacer()
            Button(action: onOpenSheet) {
                Image(systemName: "checkmark.circle")
                    .font(.system(size: 30))
                    .foregroundStyle(Theme.ink)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(AppPressButtonStyle())
            .accessibilityLabel("Log set")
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

    private var showsCount: Bool {
        readout.mode == .running || readout.mode == .speaking
            || (readout.mode == .paused && readout.secondsRemaining > 0)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if showsCount { count }
            HStack(spacing: 12) {
                Button(action: onToggle) {
                    TransportSymbol(name: transportIcon)
                }
                .buttonStyle(AppPressButtonStyle())
                .appMotion(.stateChange, value: readout.mode)
                .accessibilityLabel(transportName)
                .accessibilityIdentifier("tempo-toggle")

                if readout.mode == .awaitingRepCount {
                    repDial
                } else {
                    VStack(alignment: .leading, spacing: 3) {
                        if !showsCount, let step = readout.stepLabel {
                            Text(step)
                                .sessionFont(16, weight: .semibold)
                                .foregroundStyle(Theme.ink)
                        }
                        WrapRow {
                            Text(readout.progressLabel)
                                .sessionFont(13, weight: .semibold)
                                .foregroundStyle(Theme.dim)
                            if let side = readout.sideLabel {
                                Chip(text: side, color: Theme.dim)
                            }
                        }
                    }
                }
                Spacer(minLength: 0)
                if showsManualComplete {
                    Button(action: onComplete) {
                        Image(systemName: readout.mode == .complete ? "checkmark.circle.fill" : "checkmark.circle")
                            .font(.system(size: 30))
                            .foregroundStyle(readout.mode == .complete ? Theme.beat : Theme.ink)
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(AppPressButtonStyle())
                    .accessibilityLabel("Mark as done")
                    .accessibilityIdentifier("advance-activity")
                }
            }
            if let note = readout.repCountNote {
                Text(note)
                    .sessionFont(13)
                    .foregroundStyle(Theme.dim)
            }
            if showsFinishEarly, let onFinishEarly, let partialFinish = readout.partialFinish {
                Button(partialFinish.title, action: onFinishEarly)
                    .buttonStyle(.app(.second, isCompact: true))
                    .accessibilityIdentifier(partialFinish.accessibilityIdentifier)
            }
            if let onEnterResult, let prompt = readout.resultPrompt {
                Button(prompt, action: onEnterResult)
                    .buttonStyle(.app(.main, isCompact: true))
                    .accessibilityIdentifier("enter-result")
            }
        }
        .padding(.top, 4)
    }

    /// Read from the floor or across the room: the count, and what to do.
    private var count: some View {
        VStack(spacing: 0) {
            WorkoutTimerText(
                seconds: readout.secondsRemaining,
                format: .count,
                size: 96,
                isPaused: readout.mode == .paused
            )
            .minimumScaleFactor(0.5)
            .accessibilityIdentifier("tempo-seconds")
            if let step = readout.stepLabel {
                Text(step)
                    .sessionFont(34, weight: .bold)
                    .foregroundStyle(Theme.ink)
                    .multilineTextAlignment(.center)
                    .minimumScaleFactor(0.5)
            }
        }
        .lineLimit(2)
        .frame(maxWidth: .infinity)
        .opacity(readout.mode == .speaking ? 0.6 : 1)
    }

    private var repDial: some View {
        HStack(spacing: 6) {
            dialButton("minus.circle", name: "One rep less") { onAdjustReps(-1) }
            Text("\(readout.pendingRepCount) reps")
                .sessionMono(20, weight: .bold)
                .foregroundStyle(Theme.ink)
                .contentTransition(.numericText())
                .appMotion(.numeric, value: readout.pendingRepCount)
            dialButton("plus.circle", name: "One rep more") { onAdjustReps(1) }
        }
    }

    private func dialButton(_ symbol: String, name: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 24))
                .foregroundStyle(Theme.ink)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(AppPressButtonStyle())
        .accessibilityLabel(name)
    }

    private var transportName: String {
        switch readout.mode {
        case .running where readout.endsHoldOnTap: "Stop"
        case .running, .speaking: "Pause"
        case .awaitingRepCount: "Log reps"
        default: "Start"
        }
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

/// Play, pause or stop, large enough for a thumb.
struct TransportSymbol: View {
    let name: String

    var body: some View {
        Image(systemName: name)
            .font(.system(size: 30))
            .foregroundStyle(Theme.ink)
            .contentTransition(.symbolEffect(.replace))
            .frame(width: 44, height: 44)
            .contentShape(Rectangle())
    }
}

// MARK: - Rest row

struct RestRowView: View {
    let model: RestRowModel
    let onToggle: () -> Void
    let onSkip: () -> Void
    var onAdjust: (Int) -> Void = { _ in }

    private var isCurrent: Bool { model.placement == .current }

    var body: some View {
        Card(.row, isElevated: isCurrent) {
            VStack(alignment: .leading, spacing: 10) {
                Text(model.isStretch ? model.title : "Rest")
                    .sessionFont(isCurrent ? 16 : 13, weight: .semibold)
                    .foregroundStyle(isCurrent ? Theme.ink : Theme.faint)
                if isCurrent, let tempo = model.tempo {
                    TempoControlCluster(
                        readout: tempo,
                        onToggle: onToggle,
                        onComplete: onSkip,
                        onAdjustReps: { _ in }
                    )
                } else if isCurrent, let remaining = model.secondsRemaining, let total = model.totalSeconds, total > 0 {
                    AdaptiveRow(spacing: 8) {
                        WorkoutTimerText(seconds: remaining, format: .minutesAndSeconds, size: 34)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .accessibilityIdentifier("rest-seconds")
                        adjustButton("−15 s", name: "15 seconds less", seconds: -15)
                        adjustButton("+30 s", name: "30 seconds more", seconds: 30)
                    }
                    SwiftUI.ProgressView(value: Double(max(total - remaining, 0)), total: Double(total))
                        .tint(Theme.ink)
                        .appMotion(.numeric, value: remaining)
                }
                if isCurrent {
                    CTAButton(title: model.isStretch ? "Skip stretch" : "Skip rest", rank: .second, action: onSkip)
                        .accessibilityIdentifier("skip-rest")
                    if !model.isStretch { RestAlertQuestion() }
                }
            }
        }
        .scaleEffect(isCurrent ? 1 : 0.985)
        .appMotion(.stateChange, value: model.placement.rawValue)
        .allowsHitTesting(isCurrent)
    }

    private func adjustButton(_ title: String, name: String, seconds: Int) -> some View {
        Button(title) { onAdjust(seconds) }
            .buttonStyle(.app(.second, isCompact: true, fillsWidth: false))
            .accessibilityLabel(name)
    }
}

/// Asked once, at the first rest: the moment a person can tell what the
/// alert is for. Only while iOS has not been asked yet.
struct RestAlertQuestion: View {
    @State private var coordinator = WorkoutNotificationCoordinator.shared

    var body: some View {
        if coordinator.asksAboutRestAlerts {
            VStack(alignment: .leading, spacing: 2) {
                Text("Tell you when the rest is over?")
                    .sessionFont(14, weight: .semibold)
                    .foregroundStyle(Theme.ink)
                Text("Also when the phone is locked.")
                    .sessionFont(13)
                    .foregroundStyle(Theme.dim)
                HStack(spacing: 20) {
                    Button("Yes") { coordinator.answerRestAlerts(true) }
                        .accessibilityIdentifier("rest-alerts-yes")
                    Button("No, thanks") { coordinator.answerRestAlerts(false) }
                        .accessibilityIdentifier("rest-alerts-no")
                }
                .buttonStyle(.app(.quiet, fillsWidth: false))
            }
            .transition(.opacity)
        }
    }
}

struct MetricDialControl: View {
    let label: String
    let value: Int
    let onAdjust: (Int) -> Void

    var body: some View {
        HStack(spacing: 0) {
            dialButton("minus", name: "\(label), 5 less") { onAdjust(-5) }
            VStack(spacing: 0) {
                Text("\(value)")
                    .sessionMono(16, weight: .bold)
                    .foregroundStyle(Theme.ink)
                    .monospacedDigit()
                    .contentTransition(.numericText())
                    .appMotion(.numeric, value: value)
                Text(label)
                    .sessionFont(13)
                    .foregroundStyle(Theme.dim)
            }
            .frame(minWidth: 30)
            dialButton("plus", name: "\(label), 5 more") { onAdjust(5) }
        }
    }

    private func dialButton(_ symbol: String, name: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Theme.ink)
                .frame(width: 28, height: 28)
                .background(Theme.cardHi, in: Circle())
                .overlay { Circle().stroke(Theme.outline, lineWidth: 1) }
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(AppPressButtonStyle())
        .accessibilityLabel(name)
    }
}
