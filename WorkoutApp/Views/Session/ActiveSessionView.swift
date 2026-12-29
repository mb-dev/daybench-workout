import SwiftUI
import WorkoutCore
import WorkoutFlow

struct ActiveSessionView: View {
    @Bindable var engine: SessionEngine
    @Binding var selectedTab: AppTab
    @State private var showingQuitConfirm = false
    @State private var showsSetCompletionPulse = false
    @State private var pulseSequence = 0
    @State private var isEntrySheetPresented = false
    @State private var pendingSetCompletionSequence: Int?
    @State private var watchCoordinator = HeartRateMirroringCoordinator.shared
    @State private var audioCoordinator = PhoneWorkoutAudioCoordinator.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var workoutMomentState: WorkoutMomentState {
        WorkoutMomentState(
            setCompletionSequence: engine.setCompletionSequence,
            liveWinSequence: engine.liveWinSequence,
            restSecondsRemaining: engine.restSecondsRemaining,
            phase: engine.phase
        )
    }

    var body: some View {
        RoutedTabStack(tab: .session) {
            Group {
                switch engine.phase {
                case .notStarted:
                    NotStartedView(engine: engine, selectedTab: $selectedTab)
                case .superset, .exercise, .rest, .timed:
                    SessionRailView(
                        engine: engine,
                        selectedTab: $selectedTab,
                        onEntrySheetPresentationChanged: entrySheetPresentationChanged
                    )
                case .complete:
                    SessionCompleteView(engine: engine, selectedTab: $selectedTab)
                        .navigationBarBackButtonHidden()
                }
            }
            // Starting from the Session tab's own Today card mutates
            // `engine.phase` without an actual tab switch — force each
            // phase to render as a genuinely distinct subtree instead of
            // relying on structural diffing to notice while mounted.
            .id(engine.phase)
            .transition(reduceMotion ? .identity : .opacity.combined(with: .move(edge: .bottom)))
            .appMotion(.workoutTransition, value: engine.phase)
            .safeAreaInset(edge: .bottom) {
                if engine.canUndoSkip {
                    HStack {
                        Text("Step skipped")
                            .font(.subheadline)
                            .foregroundStyle(Theme.dim)
                        Spacer()
                        Button("Undo skip") {
                            engine.undoSkip()
                        }
                        .font(.subheadline.weight(.semibold))
                        .accessibilityIdentifier("undo-skip")
                    }
                    .padding()
                    .background(Theme.bg)
                }
            }
            .navigationTitle("")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if engine.phase != .notStarted && engine.phase != .complete {
                    ToolbarItem(placement: .topBarLeading) {
                        Button("End", role: .destructive) {
                            showingQuitConfirm = true
                        }
                        .accessibilityIdentifier("end-session")
                    }
                    // Only with a coach: an empty item still draws its glass.
                    if CoachChat.shared.isAvailable {
                        ToolbarItem(placement: .topBarTrailing) {
                            CoachButton {
                                CoachContext.current(engine: engine, today: engine.plan)
                            } label: {
                                Image(systemName: "bubble.left")
                            }
                        }
                        // Its own control, apart from the clock.
                        if #available(iOS 26.0, *) {
                            ToolbarSpacer(.fixed, placement: .topBarTrailing)
                        }
                    }
                    ToolbarItem(placement: .topBarTrailing) {
                        HStack(spacing: 10) {
                            if let heartRate = displayedHeartRate {
                                Label {
                                    Text("\(Int(heartRate.rounded()))")
                                        .monospacedDigit()
                                        .contentTransition(.numericText())
                                        .appMotion(.numeric, value: Int(heartRate.rounded()))
                                } icon: {
                                    Image(systemName: "heart.fill")
                                }
                                .foregroundStyle(heartRateStatusColor)
                                .accessibilityLabel("Heart rate")
                                .accessibilityValue("\(Int(heartRate.rounded())) beats per minute")
                            }
                            Text(engine.elapsedSeconds.mmss)
                                .foregroundStyle(.secondary)
                                .monospacedDigit()
                                .contentTransition(.numericText(countsDown: false))
                                .appMotion(.numeric, value: engine.elapsedSeconds)
                        }
                        .font(.caption)
                    }
                    if let watchStatus = watchCoordinator.connectionState.label {
                        ToolbarItem(placement: .principal) {
                            Group {
                                if watchCoordinator.connectionState.canRetry {
                                    Button {
                                        watchCoordinator.retryWatchConnection(for: engine.plan)
                                    } label: {
                                        VStack(spacing: 1) {
                                            Label(watchStatus, systemImage: watchCoordinator.connectionState.systemImage)
                                                .foregroundStyle(watchStatusColor)
                                            Label("Reconnect", systemImage: "arrow.clockwise")
                                                .foregroundStyle(Theme.ink)
                                        }
                                    }
                                    .buttonStyle(.plain)
                                    .accessibilityHint("Retries the Apple Watch heart-rate connection")
                                } else {
                                    VStack(spacing: 1) {
                                        Label(watchStatus, systemImage: watchCoordinator.connectionState.systemImage)
                                            .foregroundStyle(watchStatusColor)
                                        Label(heartRateStatusText, systemImage: heartRateStatusImage)
                                            .foregroundStyle(heartRateStatusColor)
                                    }
                                }
                            }
                            .font(.caption2.weight(.semibold))
                            .lineLimit(1)
                            .accessibilityElement(children: .combine)
                        }
                    }
                }
            }
            .confirmationDialog(
                "End this workout?",
                isPresented: $showingQuitConfirm,
                titleVisibility: .visible
            ) {
                Button("Save Workout") {
                    _ = engine.finishPresentingSummary()
                }
                Button("Discard Workout", role: .destructive) {
                    if engine.discard() {
                        selectedTab = .home
                    }
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Save keeps timing and any logged work as a completed workout. Discard removes this workout's data.")
            }
            .alert(
                "Workout Save Failed",
                isPresented: Binding(
                    get: { engine.persistenceError != nil },
                    set: { if !$0 { engine.persistenceError = nil } }
                )
            ) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(engine.persistenceError ?? "Try again.")
            }
            .appRouteDestinations()
        }
        // A pushed system-styled screen must cascade dark like
        // Program/Progress do, not fall back to the system setting.
        .preferredColorScheme(.dark)
        .overlay(alignment: .top) {
            if engine.phase != .notStarted && engine.phase != .complete {
                VStack(spacing: 8) {
                    if let message = audioCoordinator.status.message {
                        HStack(spacing: 10) {
                            Image(systemName: "airpodspro")
                            Text(message)
                                .font(.caption.weight(.semibold))
                            Spacer()
                            Button("Resume") {
                                audioCoordinator.resumeOnAvailableRoute()
                            }
                            .font(.caption.bold())
                            .buttonStyle(.borderedProminent)
                        }
                        .padding(10)
                        .foregroundStyle(Theme.ink)
                        .background(Theme.cardHi, in: RoundedRectangle(cornerRadius: 10))
                    }
                    if let win = engine.liveWin {
                        LiveWinBanner(win: win, trigger: engine.liveWinSequence)
                            .transition(.move(edge: .top).combined(with: .opacity))
                    } else if showsSetCompletionPulse {
                        SetCompletionPulse(trigger: pulseSequence)
                            .transition(.opacity)
                    }
                }
                .padding(.top, 8)
                .appMotion(.stateChange, value: engine.liveWinSequence)
            }
        }
        .onChange(of: engine.setCompletionSequence) { _, sequence in
            if isEntrySheetPresented {
                pendingSetCompletionSequence = sequence
            } else {
                presentSetCompletionPulse(sequence: sequence)
            }
        }
        .task(id: engine.liveWinSequence) {
            guard engine.liveWin != nil else { return }
            try? await Task.sleep(for: .seconds(3))
            withAnimation(reduceMotion ? nil : AppMotion.animation(.stateChange)) {
                engine.dismissLiveWin()
            }
        }
        // One coordinated cue per state update. Haptics are reserved for
        // workout events; navigation and ordinary controls stay silent.
        .sensoryFeedback(trigger: workoutMomentState) { old, new in
            switch WorkoutMomentPolicy.moment(from: old, to: new) {
            case .setCompleted: .impact(weight: .light, intensity: 0.65)
            case .personalWin, .workoutCompleted: .success
            case .intervalCompleted: .warning
            case nil: nil
            }
        }
    }

    private var watchStatusColor: Color {
        switch watchCoordinator.connectionState {
        case .idle, .starting: .secondary
        case .connected: .green
        case .needsPermissions, .pausedWaitingForPhone: .orange
        case .failed: .red
        }
    }

    private var heartRateStatusText: String {
        switch watchCoordinator.heartRateFreshness {
        case .acquiring: "Acquiring HR…"
        case .recent:
            watchCoordinator.heartRateSampleAgeSeconds.map { "HR live • \($0)s" } ?? "HR live"
        case .delayed:
            watchCoordinator.heartRateSampleAgeSeconds.map { "HR delayed • \($0)s" } ?? "HR delayed"
        case .unavailable: "No current HR"
        }
    }

    /// Real Watch workouts use the coordinator's presentation value so a
    /// delayed sample can remain visible without entering session history.
    /// Synthetic/UI-test providers have no Watch connection and continue to
    /// render through the engine.
    private var displayedHeartRate: Double? {
        watchCoordinator.displayedHeartRate ?? engine.currentHeartRate
    }

    private var heartRateStatusImage: String {
        switch watchCoordinator.heartRateFreshness {
        case .acquiring: "heart"
        case .recent: "heart.fill"
        case .delayed: "clock.badge.exclamationmark"
        case .unavailable: "heart.slash"
        }
    }

    private var heartRateStatusColor: Color {
        switch watchCoordinator.heartRateFreshness {
        case .acquiring: .secondary
        case .recent: .green
        case .delayed: .orange
        case .unavailable: .red
        }
    }

    private func entrySheetPresentationChanged(_ isPresented: Bool) {
        isEntrySheetPresented = isPresented
        guard !isPresented, let sequence = pendingSetCompletionSequence else { return }
        pendingSetCompletionSequence = nil
        presentSetCompletionPulse(sequence: sequence)
    }

    private func presentSetCompletionPulse(sequence: Int) {
        pulseSequence = sequence
        withAnimation(reduceMotion ? nil : AppMotion.animation(.stateChange)) {
            showsSetCompletionPulse = true
        }
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(650))
            guard pulseSequence == sequence else { return }
            withAnimation(reduceMotion ? nil : AppMotion.animation(.stateChange)) {
                showsSetCompletionPulse = false
            }
        }
    }

}

#Preview("Not Started") {
    ActiveSessionView(engine: SessionEngine(), selectedTab: .constant(.session))
}
