import SwiftUI
import WorkoutCore
import WorkoutFlow

/// The tempo bench: ~12 playable cells, one per distinct tempo/ordering
/// shape in the mobility catalog, each driving the REAL
/// `ExerciseTempoTimerViewModel` + a real `MeasuredSpeechAnnouncer` — every
/// Wall cell is hit-testable now, so these need no special opt-in. Goldens
/// capture idle only (the default `.idle` state, before play is ever
/// tapped) — pressing play is for live design review on the Wall itself,
/// not for the snapshot suite.
struct TempoBenchSection: View {
    var body: some View {
        WallSection(title: "Tempo bench", subtitle: "one cell per tempo/ordering shape in the catalog — play runs the real timer + real speech") {
            ForEach(TempoBenchCatalog.entries) { entry in
                TempoBenchCell(entry: entry)
            }
            StopwatchBenchCell()
        }
    }
}

/// One catalog entry: a real catalog `Exercise` standing in for a named
/// tempo shape (CR 3+3, long hold, roundVariations, ...). Picking real content
/// rather than synthetic ones means the bench IS the catalog — a bug in
/// a real spec's tempo shape shows up here too.
struct TempoBenchCatalogEntry: Identifiable {
    let id: String
    let shapeName: String
    let exercise: Exercise
}

enum TempoBenchCatalog {
    /// One drill per tempo shape the installed catalog has: run with
    /// `WORKOUT_CONTENT_DIR` to see a private pack's.
    static let entries: [TempoBenchCatalogEntry] = {
        var shapes: Set<String> = []
        return Catalog.exercises.sorted { $0.id < $1.id }.compactMap { exercise in
            guard let tempo = exercise.tempo else { return nil }
            let shape = tempo.steps.map(\.label).joined(separator: " · ")
                + (exercise.sides == .bilateral ? "" : " · \(exercise.sides.rawValue)")
            guard shapes.insert(shape).inserted else { return nil }
            return TempoBenchCatalogEntry(id: exercise.id, shapeName: shape, exercise: exercise)
        }
    }()
}

/// Internal, not `private` — `DesignWallTests` (via `@testable import
/// DesignWall`) snapshots this directly in its idle state, one per
/// `TempoBenchCatalog` entry, rather than duplicating its layout in a
/// second "preview harness" type.
struct TempoBenchCell: View {
    let entry: TempoBenchCatalogEntry
    @State private var viewModel: TempoBenchDriver

    init(entry: TempoBenchCatalogEntry) {
        self.entry = entry
        _viewModel = State(initialValue: TempoBenchDriver(exercise: entry.exercise))
    }

    var body: some View {
        WallCell(id: "tempo-bench-\(entry.id)", label: entry.shapeName, caption: "\(entry.exercise.name) — \(entry.exercise.humanizedPrescriptionText ?? "")", status: .shipped, height: 220) {
            VStack(alignment: .leading, spacing: 10) {
                Text(entry.exercise.name)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Theme.ink)
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text(viewModel.currentPhaseLabel ?? "—")
                        .sessionMono(20, weight: .bold)
                        .foregroundStyle(Theme.ink)
                    if viewModel.isCountingDown {
                        Text("\(viewModel.secondsRemainingInPhase)s")
                            .sessionMono(16)
                            .foregroundStyle(Theme.dim)
                    }
                    if let side = viewModel.currentSideLabel {
                        Chip(text: side, color: Theme.mobility)
                    }
                }
                Text("rep \(viewModel.currentRep) of \(viewModel.totalReps) · \(stateLabel)")
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.dim)
                Spacer()
                HStack(spacing: 12) {
                    Button {
                        viewModel.toggle()
                    } label: {
                        Image(systemName: playPauseSymbolName)
                            .font(.system(size: 13, weight: .bold))
                            .frame(width: 64, height: 32)
                            .background(Theme.beat)
                            .foregroundStyle(Color.black)
                            .clipShape(Capsule())
                    }
                    Button {
                        viewModel.stop()
                    } label: {
                        (Text(Image(systemName: "stop.fill")) + Text(" stop"))
                            .font(.system(size: 13, weight: .bold))
                            .frame(width: 72, height: 32)
                            .overlay(Capsule().stroke(Theme.edge, lineWidth: 1))
                            .foregroundStyle(Theme.dim)
                    }
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.card)
        }
    }

    private var playPauseSymbolName: String {
        switch viewModel.state {
        case .idle, .complete, .paused: "play.fill"
        case .running, .speaking: "pause.fill"
        case .awaitingRepCount: "ellipsis"
        }
    }

    private var stateLabel: String {
        switch viewModel.state {
        case .idle: "idle"
        case .awaitingRepCount: "choosing reps"
        case .running, .speaking: "running"
        case .paused: "paused"
        case .complete: "complete"
        }
    }
}

/// A wall-clock bench harness over the pure `TempoRunner` — real 1s
/// ticks, real speech, no session. The bench proves phase walking,
/// side alternation, and rep sourcing straight from the reducer.
@MainActor
@Observable
final class TempoBenchDriver {
    private let exercise: Exercise
    private let announcer = MeasuredSpeechAnnouncer()
    private(set) var tempo: TempoState
    private var ticker: Timer?

    init(exercise: Exercise) {
        self.exercise = exercise
        self.tempo = TempoRunner.initialState(for: exercise)
    }

    var state: TempoState.Mode { tempo.mode }
    var currentPhaseLabel: String? { TempoRunner.currentStep(tempo, exercise: exercise)?.label }
    var isCountingDown: Bool { tempo.mode == .running }
    var secondsRemainingInPhase: Int { tempo.remainingInStep }
    var currentSideLabel: String? {
        TempoRunner.sideLabel(pass: tempo.pass, totalPasses: tempo.totalPasses, sides: exercise.sides)
    }
    var currentRep: Int { tempo.pass }
    var totalReps: Int { tempo.totalPasses }

    func toggle() {
        var effects: [TempoEffect] = []
        switch tempo.mode {
        case .idle, .complete:
            effects = TempoRunner.start(&tempo, exercise: exercise)
            startTicker()
        case .awaitingRepCount:
            effects = TempoRunner.confirmRepCount(&tempo, exercise: exercise)
        case .running, .speaking:
            TempoRunner.pause(&tempo)
        case .paused:
            effects = TempoRunner.resume(&tempo, exercise: exercise)
        }
        handle(effects)
    }

    func stop() {
        TempoRunner.stop(&tempo, exercise: exercise)
        ticker?.invalidate()
        ticker = nil
        announcer.stop()
    }

    private func startTicker() {
        ticker?.invalidate()
        ticker = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { _ in
            Task { @MainActor [weak self] in
                guard let self, self.tempo.mode == .running else { return }
                self.handle(TempoRunner.tick(&self.tempo, exercise: self.exercise))
            }
        }
    }

    private func handle(_ effects: [TempoEffect]) {
        for effect in effects {
            switch effect {
            case .announce(let text, let short, let budget):
                if let short, let budget {
                    announcer.speak(text, orShorter: short, budgetSeconds: budget)
                } else {
                    announcer.speak(text)
                }
            case .announceAndAwait(let text):
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    await self.announcer.speakAndWait(text)
                    self.handle(TempoRunner.spokenFinished(&self.tempo, exercise: self.exercise))
                }
            case .sideSwitch:
                ticker?.invalidate()
                ticker = nil
            case .completed:
                ticker?.invalidate()
                ticker = nil
            }
        }
    }
}

/// The bench's one true stopwatch shape — Suitcase Carry's play/stop
/// mechanism (`SessionEngine.startStopwatch`/`stopStopwatch`), not the tempo
/// timer, since a duration-effort station has no phases to autopilot
/// through. A single-slot throwaway workout stands in for a real session.
private struct StopwatchBenchCell: View {
    @State private var viewModel = StopwatchBenchCell.makeVM()
    @State private var displaySeconds: Int = 0
    @State private var ticker: Timer?

    var body: some View {
        WallCell(id: "tempo-bench-stopwatch", label: "Stopwatch", caption: "Suitcase Carry — sec × total load, injected clock, real play/stop mechanism", status: .shipped, height: 220) {
            VStack(alignment: .leading, spacing: 10) {
                Text("Suitcase Carry").font(.system(size: 14, weight: .semibold)).foregroundStyle(Theme.ink)
                Text("elapsed")
                    .font(.system(size: 11)).foregroundStyle(Theme.dim)
                Text(elapsedText)
                    .sessionMono(26, weight: .bold)
                    .foregroundStyle(Theme.ink)
                Spacer()
                HStack(spacing: 12) {
                    Button {
                        if isRunning {
                            viewModel.stopStopwatch()
                            stopTicker()
                        } else if let item = carryItem {
                            viewModel.startStopwatch(for: item)
                            startTicker()
                        }
                    } label: {
                        Group {
                            if isRunning {
                                Text(Image(systemName: "stop.fill")) + Text(" stop")
                            } else {
                                Text(Image(systemName: "play.fill"))
                            }
                        }
                            .font(.system(size: 13, weight: .bold))
                            .frame(width: 72, height: 32)
                            .background(isRunning ? Color.clear : Theme.beat)
                            .overlay(Capsule().stroke(Theme.edge, lineWidth: isRunning ? 1 : 0))
                            .foregroundStyle(isRunning ? Theme.dim : Color.black)
                            .clipShape(Capsule())
                    }
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.card)
        }
        .onDisappear { stopTicker() }
    }

    private var carryItem: PlannedItem? {
        viewModel.state?.plan.items.first
    }

    private var isRunning: Bool {
        viewModel.runningStopwatchItemID != nil
    }

    private var elapsedText: String {
        let seconds = carryItem.flatMap { viewModel.stopwatchElapsedSeconds(for: $0.id) } ?? displaySeconds
        return String(format: "%d:%02d", seconds / 60, seconds % 60)
    }

    private func startTicker() {
        ticker?.invalidate()
        ticker = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { _ in
            Task { @MainActor in
                viewModel.applicationDidBecomeActive()
                if let item = carryItem, let seconds = viewModel.stopwatchElapsedSeconds(for: item.id) {
                    displaySeconds = seconds
                }
            }
        }
    }

    private func stopTicker() {
        ticker?.invalidate()
        ticker = nil
    }

    @MainActor
    private static func makeVM() -> SessionEngine {
        let engine = SessionEngine(announcer: SilentAnnouncer())
        let plan = SessionPlan(
            dayID: "design-wall-stopwatch-bench",
            dayName: "Tempo Bench Stopwatch",
            category: .strength,
            wave: 1,
            isTestWeek: false,
            roundStyle: .stations,
            items: [
                PlannedItem(
                    id: "wall-stopwatch-r1",
                    round: 1,
                    role: .work,
                    slotID: "wall-stopwatch",
                    exerciseID: "suitcase-hold-carry",
                    exerciseName: "Suitcase Hold / Carry",
                    prescription: .effort(reps: 30...40, note: nil)
                ),
            ]
        )
        _ = engine.start(plan: plan)
        return engine
    }
}
