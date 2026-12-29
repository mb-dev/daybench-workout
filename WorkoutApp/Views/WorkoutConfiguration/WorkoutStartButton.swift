import SwiftUI
import WorkoutCore
import WorkoutFlow

struct WorkoutStartButton: View {
    let plan: SessionPlan
    var engine: SessionEngine
    @Binding var selectedTab: AppTab
    var title: String? = nil
    /// Some surfaces start a workout from a secondary-weight control
    /// (row actions, non-Today cards) — the start logic (including the
    /// active-session-replace confirmation) must be identical either
    /// way, so visual weight is a parameter, not a second
    /// near-duplicate view.
    var isProminent: Bool = true
    @State private var showingReplaceSessionConfirm = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        CTAButton(
            title: title ?? defaultTitle,
            icon: isProminent ? "play.fill" : nil,
            isProminent: isProminent
        ) { startWorkout() }
        .accessibilityIdentifier("start-workout")
        .confirmationDialog(
            "Start \(plan.name)?",
            isPresented: $showingReplaceSessionConfirm,
            titleVisibility: .visible
        ) {
            Button("Save Current and Start") {
                if engine.finish() {
                    startSelectedWorkout()
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This saves \(engine.workoutName) as a completed workout before starting \(plan.name).")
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
    }

    private var defaultTitle: String {
        guard plan.category == .cardio, let noun = plan.cardioNoun else { return "Start" }
        return "Start \(noun.capitalized)"
    }

    private func startWorkout() {
        guard !hasActiveSession else {
            showingReplaceSessionConfirm = true
            return
        }

        startSelectedWorkout()
    }

    private var hasActiveSession: Bool {
        engine.phase != .notStarted && engine.phase != .complete
    }

    private func startSelectedWorkout() {
        // Cardio has no separate start path — a ride is just a plan
        // whose items are timed exercises, walked by the same engine.
        withAnimation(reduceMotion ? nil : AppMotion.animation(.workoutTransition)) {
            if engine.start(plan: plan) {
                selectedTab = .session
            }
        }
    }
}
