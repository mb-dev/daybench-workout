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

    private var isTraining: Bool { engine.phase != .notStarted && engine.phase != .complete }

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
            .overlay(alignment: .top) {
                if isTraining, showsSetCompletionPulse {
                    SetCompletionPulse(trigger: pulseSequence)
                        .padding(.top, 8)
                        .transition(.opacity)
                }
            }
            .safeAreaInset(edge: .top) {
                if isTraining, let message = audioCoordinator.status.message { audioNotice(message) }
            }
            .safeAreaInset(edge: .bottom) {
                if engine.canUndoRemoval {
                    UndoBar(text: "Set removed", button: "Undo remove", id: "undo-remove") { engine.undoRemoval() }
                } else if engine.canUndoSkip {
                    UndoBar(text: "Skipped", button: "Undo skip", id: "undo-skip") { engine.undoSkip() }
                }
            }
            // Nothing below the current set but the next ones.
            .toolbar(isTraining ? .hidden : .automatic, for: .tabBar)
            .navigationTitle("")
            .navigationBarTitleDisplayMode(.inline)
            // The sets scroll under End and the clock.
            .toolbarBackground(Theme.bg, for: .navigationBar)
            .toolbarBackground(isTraining ? .visible : .automatic, for: .navigationBar)
            .toolbar {
                if isTraining {
                    ToolbarItem(placement: .topBarLeading) {
                        Button("End") {
                            showingQuitConfirm = true
                        }
                        .tint(Theme.ink)
                        .accessibilityIdentifier("end-session")
                        // On the button itself, so the question points at it.
                        .confirmationDialog(
                            "End this workout?",
                            isPresented: $showingQuitConfirm,
                            titleVisibility: .visible
                        ) {
                            Button("Save and finish") {
                                _ = engine.finishPresentingSummary()
                            }
                            // Not a cancel role: iOS leaves that one out
                            // when the question is a bubble.
                            Button("Keep training") {}
                            Button("Discard", role: .destructive) {
                                if engine.discard() {
                                    selectedTab = .home
                                }
                            }
                        } message: {
                            Text("Discard removes everything logged in this workout.")
                        }
                    }
                    // Only with a coach: an empty item still draws its glass.
                    if CoachChat.shared.isAvailable {
                        ToolbarItem(placement: .topBarTrailing) {
                            CoachButton {
                                CoachContext.current(engine: engine, today: engine.plan)
                            } label: {
                                Image(systemName: "bubble.left")
                            }
                            .accessibilityLabel("Ask the coach")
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
                                // A bar shows only the symbol otherwise.
                                .labelStyle(.titleAndIcon)
                                .foregroundStyle(heartRateStatusColor)
                                .accessibilityLabel("Heart rate")
                                .accessibilityValue("\(Int(heartRate.rounded())) beats per minute")
                            }
                            Text(engine.elapsedSeconds.mmss)
                                .foregroundStyle(Theme.dim)
                                .monospacedDigit()
                                .contentTransition(.numericText(countsDown: false))
                                .appMotion(.numeric, value: engine.elapsedSeconds)
                        }
                        .sessionFont(13)
                        // The bar's round button is as wide as "9:59".
                        .fixedSize()
                    }
                    if let status = watchCoordinator.workoutStatus {
                        ToolbarItem(placement: .principal) { watchStatus(status) }
                    }
                }
            }
            .alert(
                "The workout was not saved",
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
        .onChange(of: engine.setCompletionSequence) { _, sequence in
            if isEntrySheetPresented {
                pendingSetCompletionSequence = sequence
            } else {
                presentSetCompletionPulse(sequence: sequence)
            }
        }
        .task(id: engine.liveWinSequence) {
            guard engine.liveWin != nil else { return }
            try? await Task.sleep(for: .seconds(2))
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

    /// In grey: a workout without a Watch is a normal one.
    @ViewBuilder
    private func watchStatus(_ status: WatchWorkoutStatus) -> some View {
        if status.canConnect {
            Button {
                watchCoordinator.retryWatchConnection(for: engine.plan)
            } label: {
                Label(status.text, systemImage: "applewatch")
                    .labelStyle(.titleAndIcon)
                    .frame(minHeight: 44)
            }
            .buttonStyle(.plain)
            .sessionFont(12, weight: .semibold)
            .foregroundStyle(Theme.dim)
            .accessibilityHint("Connects the Watch for heart rate")
        } else {
            Text(status.text)
                .sessionFont(12)
                .foregroundStyle(Theme.dim)
        }
    }

    private func audioNotice(_ message: String) -> some View {
        AdaptiveRow(spacing: 10) {
            Label(message, systemImage: "airpodspro")
                .sessionFont(13, weight: .semibold)
                .foregroundStyle(Theme.ink)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button("Resume") {
                audioCoordinator.resumeOnAvailableRoute()
            }
            .buttonStyle(.app(.second, isCompact: true, fillsWidth: false))
        }
        .padding(10)
        .background(Theme.cardHi, in: RoundedRectangle(cornerRadius: 10))
        .padding(.horizontal)
    }

    /// Real Watch workouts use the coordinator's presentation value so a
    /// delayed sample can remain visible without entering session history.
    /// Synthetic/UI-test providers have no Watch connection and continue to
    /// render through the engine.
    private var displayedHeartRate: Double? {
        watchCoordinator.displayedHeartRate ?? engine.currentHeartRate
    }

    private var heartRateStatusColor: Color {
        switch watchCoordinator.heartRateFreshness {
        case .recent: Theme.beat
        case .acquiring, .delayed, .unavailable: Theme.faint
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
