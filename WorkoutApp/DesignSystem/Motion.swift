import SwiftUI
import WorkoutFlow

/// One motion vocabulary for meaningful state changes. Browsing and history
/// stay calm; these curves are reserved for workout progress and direct input.
enum AppMotion {
    enum Style {
        case press
        case numeric
        case stateChange
        case workoutTransition
        case emphasis
    }

    static func animation(_ style: Style) -> Animation {
        switch style {
        case .press: .easeOut(duration: 0.1)
        case .numeric: .smooth(duration: 0.18)
        case .stateChange: .easeInOut(duration: 0.24)
        case .workoutTransition: .spring(duration: 0.42, bounce: 0.12)
        case .emphasis: .spring(duration: 0.3, bounce: 0.32)
        }
    }
}

private struct AppMotionModifier<Value: Equatable>: ViewModifier {
    let style: AppMotion.Style
    let value: Value
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content.animation(reduceMotion ? nil : AppMotion.animation(style), value: value)
    }
}

extension View {
    /// Applies app motion while making Reduce Motion the default policy,
    /// rather than something every feature has to remember independently.
    func appMotion<Value: Equatable>(_ style: AppMotion.Style, value: Value) -> some View {
        modifier(AppMotionModifier(style: style, value: value))
    }
}

/// The only phone haptic vocabulary. It intentionally describes workout
/// events rather than controls, navigation, or generic success states.
enum WorkoutMoment: Equatable {
    case setCompleted
    case personalWin
    case intervalCompleted
    case workoutCompleted
}

struct WorkoutMomentState: Equatable {
    var setCompletionSequence: Int
    var liveWinSequence: Int
    var restSecondsRemaining: Int
    var phase: SessionPhase
}

enum WorkoutMomentPolicy {
    /// At most one cue wins an update. Higher-value events suppress the
    /// ordinary set cue, preventing the former double haptic on a PR.
    static func moment(from old: WorkoutMomentState, to new: WorkoutMomentState) -> WorkoutMoment? {
        if new.phase == .complete && old.phase != .complete { return .workoutCompleted }
        if new.liveWinSequence != old.liveWinSequence { return .personalWin }
        if old.restSecondsRemaining > 0 && new.restSecondsRemaining == 0 { return .intervalCompleted }
        if new.setCompletionSequence != old.setCompletionSequence { return .setCompleted }
        return nil
    }
}

struct WorkoutTimerText: View {
    enum Format {
        case minutesAndSeconds
        case seconds
        /// The bare number, for a count read from across the room.
        case count
    }

    let seconds: Int
    let format: Format
    let size: CGFloat
    var isPaused = false
    var urgencyThreshold = 5

    private var isUrgent: Bool {
        !isPaused && seconds > 0 && seconds <= urgencyThreshold
    }

    private var text: String {
        switch format {
        case .minutesAndSeconds: seconds.mmss
        case .seconds: seconds.holdText
        case .count: "\(seconds)"
        }
    }

    var body: some View {
        Text(text)
            .sessionMono(size, weight: .bold)
            .foregroundStyle(isPaused ? Theme.faint : Theme.ink)
            .monospacedDigit()
            .contentTransition(.numericText(countsDown: true))
            .scaleEffect(isUrgent ? 1.04 : 1)
            .appMotion(.numeric, value: seconds)
            .appMotion(.emphasis, value: isUrgent)
    }
}
