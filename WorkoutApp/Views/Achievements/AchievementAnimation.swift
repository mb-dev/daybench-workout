import SwiftUI

/// Shared achievement motion adapted from Apple's phase and keyframe
/// animation sample. Motion is event-driven, finite, and automatically
/// becomes static when Reduce Motion is enabled.
struct AchievementPulse<Trigger: Equatable, Content: View>: View {
    let trigger: Trigger
    var isEnabled = true
    var playsOnAppear = true
    @ViewBuilder var content: () -> Content

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var playSequence = 0

    var body: some View {
        Group {
            if isEnabled && !reduceMotion {
                content()
                    .phaseAnimator(AchievementPulsePhase.allCases, trigger: playSequence) { view, phase in
                        view
                            .scaleEffect(phase.scale)
                            .offset(y: phase.verticalOffset)
                            .rotationEffect(.degrees(phase.rotation))
                    } animation: { phase in
                        phase.animation
                    }
            } else {
                content()
            }
        }
        .onAppear {
            if playsOnAppear { playSequence &+= 1 }
        }
        .onChange(of: trigger) {
            playSequence &+= 1
        }
    }
}

/// A compact, one-shot completion mark for Workout Wins. Separate keyframe
/// tracks let the ring and symbol resolve together without a looping effect.
struct AchievementFlourish<Trigger: Equatable>: View {
    let symbol: String
    let tint: Color
    let trigger: Trigger
    var isEnabled = true

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var playSequence = 0

    var body: some View {
        Group {
            if isEnabled && !reduceMotion {
                KeyframeAnimator(initialValue: AchievementFlourishValues(), trigger: playSequence) { values in
                    flourish(values: values)
                } keyframes: { _ in
                    KeyframeTrack(\.ringScale) {
                        CubicKeyframe(0.55, duration: 0.05)
                        CubicKeyframe(1.55, duration: 0.42)
                        CubicKeyframe(1.75, duration: 0.16)
                    }
                    KeyframeTrack(\.ringOpacity) {
                        LinearKeyframe(0, duration: 0.05)
                        LinearKeyframe(0.8, duration: 0.12)
                        LinearKeyframe(0, duration: 0.46)
                    }
                    KeyframeTrack(\.symbolScale) {
                        SpringKeyframe(1.24, duration: 0.28, spring: .bouncy)
                        SpringKeyframe(1, duration: 0.3, spring: .smooth)
                    }
                    KeyframeTrack(\.symbolRotation) {
                        CubicKeyframe(-8, duration: 0.1)
                        CubicKeyframe(7, duration: 0.16)
                        CubicKeyframe(0, duration: 0.28)
                    }
                }
            } else {
                flourish(values: AchievementFlourishValues())
            }
        }
        .onChange(of: trigger) {
            playSequence &+= 1
        }
        .accessibilityHidden(true)
    }

    private func flourish(values: AchievementFlourishValues) -> some View {
        ZStack {
            Circle()
                .stroke(tint.opacity(0.65), lineWidth: 1.5)
                .scaleEffect(values.ringScale)
                .opacity(values.ringOpacity)
            Image(systemName: symbol)
                .font(.caption.bold())
                .foregroundStyle(tint)
                .scaleEffect(values.symbolScale)
                .rotationEffect(.degrees(values.symbolRotation))
        }
        .frame(width: 28, height: 28)
    }
}

private enum AchievementPulsePhase: CaseIterable {
    case initial
    case anticipation
    case impact
    case settle

    var scale: Double {
        switch self {
        case .initial, .settle: 1
        case .anticipation: 0.88
        case .impact: 1.18
        }
    }

    var verticalOffset: Double {
        switch self {
        case .impact: -4
        case .initial, .anticipation, .settle: 0
        }
    }

    var rotation: Double {
        switch self {
        case .anticipation: -3
        case .impact: 3
        case .initial, .settle: 0
        }
    }

    var animation: Animation {
        switch self {
        case .initial: .linear(duration: 0)
        case .anticipation: .easeIn(duration: 0.08)
        case .impact: .spring(duration: 0.24, bounce: 0.55)
        case .settle: .spring(duration: 0.24, bounce: 0.18)
        }
    }
}

private struct AchievementFlourishValues {
    var ringScale = 0.55
    var ringOpacity = 0.0
    var symbolScale = 1.0
    var symbolRotation = 0.0
}
