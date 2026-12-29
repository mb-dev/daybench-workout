// ActivityKit doesn't exist on Mac Catalyst. Nothing that could run under
// Catalyst renders a Live Activity, so the whole contract compiles out
// there rather than needing a parallel stub.
#if !targetEnvironment(macCatalyst)
import ActivityKit
import SwiftUI
import WorkoutCore

/// The ONE `ActivityAttributes` conformance,
/// compiled into BOTH the `WorkoutApp` target (which starts/updates/ends
/// it) and the `WorkoutWidgets` extension (which renders it) — listed
/// explicitly in both targets' `sources` in `project.yml` rather than
/// duplicated, so there is exactly one copy of this contract.
///
/// `ContentState` is `SessionLiveActivitySnapshot` directly, not a
/// separately-declared struct that happens to look the same —
/// `SessionLiveActivitySnapshot` lives in `WorkoutCore` (plain
/// `Codable`/`Hashable`, no `ActivityKit` import, since `WorkoutCore` also
/// ships to watchOS/macOS) and is exactly what `SessionEngine.
/// liveActivitySnapshot` already produces from its own live state, so
/// there is nothing to translate between "what the session is doing" and
/// "what the Live Activity shows."
struct SessionLiveActivityAttributes: ActivityAttributes {
    typealias ContentState = SessionLiveActivitySnapshot

    /// Fixed for the life of the activity — set once at `Activity.request`.
    var workoutName: String
}

// MARK: - Shared rendering (app + widget extension)
//
// `LockScreenLiveActivityView` and its helpers live here (not in
// `Widgets/SessionLiveActivityWidget.swift`) so the app target can also
// render them directly — a real `Activity`'s lock-screen presentation
// can't be driven/tapped by UI automation, so anything that needs to
// render this view outside the widget extension (a review harness, a
// preview) has to import the view itself rather than trigger it live.
// Only `ActivityConfiguration`/`DynamicIsland` (which need a real
// `Activity` context, not just these two plain values) stay
// widget-extension-only.

extension SessionLiveActivitySnapshot.Kind {
    var systemImage: String {
        switch self {
        case .rest: "pause.circle.fill"
        case .timed: "heart.fill"
        case .tempo: "metronome.fill"
        case .working: "figure.strengthtraining.traditional"
        }
    }

    var expandedLabel: String {
        switch self {
        case .rest: "Rest"
        case .timed: "Timed"
        case .tempo: "Tempo"
        case .working: "Working"
        }
    }
}

/// Lock-screen banner. Rest: countdown + "Next: <station>". Timed: exercise
/// name + remaining + live HR/zone when a sample exists. Working (any
/// other step): just the step name and progress, so the activity stays
/// present and correct across the whole session rather than only
/// existing for rest/timed stretches.
struct LockScreenLiveActivityView: View {
    let attributes: SessionLiveActivityAttributes
    let state: SessionLiveActivitySnapshot

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label(attributes.workoutName, systemImage: state.kind.systemImage)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Spacer()
                if let position = state.positionText {
                    Text(position)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            HStack(alignment: .firstTextBaseline) {
                Text(state.title)
                    .font(.title3.bold())
                    .foregroundStyle(.white)
                Spacer()
                CountdownText(state: state)
                    .font(.title.monospacedDigit().bold())
                    .foregroundStyle(.white)
            }

            switch state.kind {
            case .rest:
                if let next = state.nextStationName {
                    Text("Next: \(next)")
                        .font(.subheadline)
                        .foregroundStyle(.white.opacity(0.7))
                }
            case .timed:
                HStack(spacing: 12) {
                    if let liveHeartRate = state.liveHeartRate {
                        Label("\(liveHeartRate) bpm", systemImage: "heart.fill")
                            .font(.subheadline.bold())
                            .foregroundStyle(Theme.color(forZone: state.zoneState))
                    }
                    if let subtitle = state.subtitle {
                        Text(subtitle)
                            .font(.subheadline)
                            .foregroundStyle(.white.opacity(0.7))
                    }
                }
            case .tempo:
                if let subtitle = state.subtitle {
                    Text(subtitle)
                        .font(.subheadline)
                        .foregroundStyle(.white.opacity(0.7))
                }
            case .working:
                EmptyView()
            }
        }
        .padding(16)
    }
}

/// Uses WidgetKit's system-rendered timer whenever a running deadline is
/// available. It continues advancing while both the app and widget extension
/// are suspended; paused countdowns intentionally fall back to a fixed value.
struct CountdownText: View {
    let state: SessionLiveActivitySnapshot

    @ViewBuilder
    var body: some View {
        if let range = state.countdownRange {
            Text(timerInterval: range, pauseTime: nil, countsDown: true, showsHours: false)
        } else if let seconds = state.secondsRemaining {
            Text(seconds.mmss)
        }
    }
}
#endif
