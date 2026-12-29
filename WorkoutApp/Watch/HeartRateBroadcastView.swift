import SwiftUI
import WorkoutCore

/// The watch's entire UI. It holds no session state and logs nothing: the
/// live heart rate, elapsed time, and (while the phone has sets in front of the
/// athlete) a card of what to lift now, all sent by the phone, plus the Stop /
/// Reconnect controls. Session and cardio state live on the phone.
struct HeartRateBroadcastView: View {
    // The shared instance, not a fresh one — so a broadcast the phone
    // auto-launched (`WatchAppDelegate.handle(_:)`) already shows "Stop"
    // here instead of a stale "Start" the athlete would tap into a
    // `state == .broadcasting` no-op.
    @State private var viewModel = HeartRateBroadcastViewModel.shared

    var body: some View {
        ScrollView {
            VStack(spacing: 10) {
                if let card = viewModel.sessionCard, viewModel.isBroadcasting {
                    summaryLine
                    WatchSessionCardView(card: card)
                } else {
                    Text("Heart Rate")
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    Text(heartRateText)
                        .font(.system(size: 40, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(.red)

                    if viewModel.isBroadcasting {
                        Label(heartRateStatusText, systemImage: heartRateStatusImage)
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(heartRateStatusColor)

                        Label(viewModel.elapsedSeconds.mmss, systemImage: "timer")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                    }
                }

                if viewModel.isBroadcasting {
                    if viewModel.state == .pausedWaitingForPhone {
                        Label("Waiting for iPhone", systemImage: "wifi.slash")
                            .font(.caption2)
                            .foregroundStyle(.orange)
                        reconnectButton
                    }
                    Button("Stop") {
                        viewModel.stop()
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.red)
                } else if viewModel.state == .preparing {
                    ProgressView("Starting…")
                        .font(.caption)
                } else {
                    reconnectButton
                }

                if let errorMessage = viewModel.errorMessage {
                    Text(errorMessage)
                        .font(.caption2)
                        .foregroundStyle(.red)
                        .multilineTextAlignment(.center)
                }
            }
            .padding()
        }
    }

    /// Heart rate and elapsed time on one compact line.
    private var summaryLine: some View {
        HStack {
            Label(heartRateText, systemImage: heartRateStatusImage)
                .foregroundStyle(.red)
                .monospacedDigit()
            Spacer()
            Text(viewModel.elapsedSeconds.mmss)
                .foregroundStyle(.secondary)
                .monospacedDigit()
        }
        .font(.footnote.weight(.semibold))
    }

    private var reconnectButton: some View {
        Button {
            viewModel.requestReconnect()
        } label: {
            if viewModel.isReconnectRequested {
                Label("Requesting…", systemImage: "iphone.radiowaves.left.and.right")
            } else {
                Label("Reconnect", systemImage: "arrow.clockwise")
            }
        }
        .font(.caption)
        .disabled(viewModel.isReconnectRequested)
    }

    private var heartRateText: String {
        guard viewModel.heartRateFreshness != .unavailable else { return "--" }
        return viewModel.currentHeartRate.map { "\(Int($0))" } ?? "--"
    }

    private var heartRateStatusText: String {
        switch viewModel.heartRateFreshness {
        case .acquiring: "Acquiring heart rate…"
        case .recent:
            viewModel.heartRateSampleAgeSeconds.map { "Live • \($0)s ago" } ?? "Live"
        case .delayed:
            viewModel.heartRateSampleAgeSeconds.map { "Delayed • \($0)s ago" } ?? "Delayed"
        case .unavailable: "No current reading"
        }
    }

    private var heartRateStatusImage: String {
        switch viewModel.heartRateFreshness {
        case .acquiring: "heart"
        case .recent: "heart.fill"
        case .delayed: "clock.badge.exclamationmark"
        case .unavailable: "heart.slash"
        }
    }

    private var heartRateStatusColor: Color {
        switch viewModel.heartRateFreshness {
        case .acquiring: .secondary
        case .recent: .green
        case .delayed: .orange
        case .unavailable: .red
        }
    }

}

/// The sets in front of the athlete, exactly as the phone sent them. A dumb
/// renderer: it takes a card and holds no state, so it can be previewed and
/// rendered in tests without a workout running.
struct WatchSessionCardView: View {
    let card: WatchSessionCard

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(card.heading)
                .font(.headline)
            if let endsAt = card.countdownEndsAt, endsAt > .now {
                Text(timerInterval: Date.now...endsAt, countsDown: true)
                    .font(.system(.title3, design: .rounded).weight(.semibold))
                    .monospacedDigit()
                    .foregroundStyle(.orange)
            }
            ForEach(card.lines) { line in
                lineView(line)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func lineView(_ line: WatchSessionCard.Line) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                if line.isDone {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                }
                Text(line.variation.map { "\(line.name) (\($0))" } ?? line.name)
                    .font(.footnote.weight(.semibold))
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let target = line.target {
                Text(target)
                    // One line, always: a target that wraps mid-phrase cannot
                    // be read at a glance, so a long one shrinks instead.
                    .font(.system(size: 28, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
            }
            ForEach([line.scheme, line.plates, line.last].compactMap { $0 }, id: \.self) { detail in
                Text(detail)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
        .opacity(line.isDone ? 0.5 : 1)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

}

#Preview {
    HeartRateBroadcastView()
}

#Preview("Session card") {
    ScrollView {
        WatchSessionCardView(card: WatchSessionCard(
            heading: "Round 2 of 3",
            lines: [
                .init(id: "squat", name: "Barbell Back Squat", target: "125 lbs × 8",
                      scheme: "3 × 8–10 reps", plates: "35 + 5 per side", last: "Last: 125 lbs × 8", isDone: true),
                .init(id: "press", name: "Dumbbell Bench Press", target: "40 lbs × 9",
                      scheme: "3 × 8–12 reps", last: "Last: 40 lbs × 9"),
            ]
        ))
        .padding()
    }
}
