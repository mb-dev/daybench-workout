import ActivityKit
import WidgetKit
import SwiftUI
import WorkoutCore

/// Lock-screen + Dynamic Island presentations for
/// `SessionLiveActivityAttributes`. Every value here comes straight off
/// `SessionLiveActivitySnapshot` — the same shape `SessionEngine`
/// already computes from its live rest/timed state — so there is no
/// separate "what should the widget show" logic to keep in sync with the
/// in-app rail rows. `LockScreenLiveActivityView`/`zoneColor`/the `Kind`
/// helpers live in `AppSupport/LiveActivity/SessionLiveActivityAttributes.swift`
/// (shared with the app target), since only the `ActivityConfiguration`/
/// `DynamicIsland` scaffolding here actually needs a real `Activity` context.
struct SessionLiveActivityWidget: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: SessionLiveActivityAttributes.self) { context in
            LockScreenLiveActivityView(attributes: context.attributes, state: context.state)
                .activityBackgroundTint(Color.black)
                .activitySystemActionForegroundColor(Color.white)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(context.state.kind.expandedLabel)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                        Text(context.state.title)
                            .font(.headline)
                            .lineLimit(1)
                    }
                }
                DynamicIslandExpandedRegion(.trailing) {
                    trailingValue(for: context.state)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    bottomDetail(for: context.state)
                }
            } compactLeading: {
                Image(systemName: context.state.kind.systemImage)
                    .foregroundStyle(context.state.kind == .timed ? Theme.color(forZone: context.state.zoneState) : .primary)
            } compactTrailing: {
                compactTrailingValue(for: context.state)
            } minimal: {
                Image(systemName: context.state.kind.systemImage)
                    .foregroundStyle(context.state.kind == .timed ? Theme.color(forZone: context.state.zoneState) : .primary)
            }
        }
    }

    @ViewBuilder
    private func trailingValue(for state: SessionLiveActivitySnapshot) -> some View {
        if state.countdownRange != nil || state.secondsRemaining != nil {
            CountdownText(state: state)
                .font(.title2.monospacedDigit().bold())
        } else if let heartRate = state.liveHeartRate {
            Text("\(heartRate)")
                .font(.title2.monospacedDigit().bold())
                .foregroundStyle(Theme.color(forZone: state.zoneState))
        }
    }

    @ViewBuilder
    private func compactTrailingValue(for state: SessionLiveActivitySnapshot) -> some View {
        if state.countdownRange != nil || state.secondsRemaining != nil {
            CountdownText(state: state).font(.caption.monospacedDigit())
        } else if let heartRate = state.liveHeartRate {
            Text("\(heartRate)").font(.caption.monospacedDigit()).foregroundStyle(Theme.color(forZone: state.zoneState))
        }
    }

    @ViewBuilder
    private func bottomDetail(for state: SessionLiveActivitySnapshot) -> some View {
        switch state.kind {
        case .rest:
            if let next = state.nextStationName {
                Text("Next: \(next)")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        case .timed:
            if let liveHeartRate = state.liveHeartRate {
                Label("\(liveHeartRate) bpm", systemImage: "heart.fill")
                    .font(.subheadline)
                    .foregroundStyle(Theme.color(forZone: state.zoneState))
            } else if let subtitle = state.subtitle {
                Text(subtitle).font(.subheadline).foregroundStyle(.secondary)
            }
        case .tempo:
            if let subtitle = state.subtitle {
                Text(subtitle).font(.subheadline).foregroundStyle(.secondary)
            }
        case .working:
            if let position = state.positionText {
                Text(position)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        }
    }
}
