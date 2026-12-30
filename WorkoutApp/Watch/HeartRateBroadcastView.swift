import SwiftUI
import WorkoutCore

/// The watch's entire UI. It holds no session state and logs nothing: the
/// live heart rate, elapsed time, and (while the phone has sets in front of the
/// athlete) a card of what to lift now, all sent by the phone. Without a
/// workout it shows today (`WatchIdleView`). Session and cardio state live on
/// the phone.
struct HeartRateBroadcastView: View {
    // The shared instance, not a fresh one — so a broadcast the phone
    // auto-launched (`WatchAppDelegate.handle(_:)`) already shows "Stop"
    // here instead of a stale "Start" the athlete would tap into a
    // `state == .broadcasting` no-op.
    @State private var viewModel = HeartRateBroadcastViewModel.shared

    var body: some View {
        ScrollView {
            VStack(spacing: 6) {
                if let card = viewModel.sessionCard, viewModel.isBroadcasting {
                    summaryLine
                    WatchSessionCardView(card: card)
                } else if viewModel.isBroadcasting {
                    Text(heartRateText)
                        .font(.system(size: 40, weight: .semibold, design: .rounded))
                        .monospacedDigit()

                    Label(heartRateStatusText, systemImage: heartRateStatusImage)
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(heartRateStatusColor)

                    Label(viewModel.elapsedSeconds.mmss, systemImage: "timer")
                        .font(.caption2)
                        .foregroundStyle(Theme.dim)
                        .monospacedDigit()
                } else {
                    idle
                }

                if viewModel.isBroadcasting {
                    if viewModel.state == .pausedWaitingForPhone {
                        Label("Waiting for iPhone", systemImage: "wifi.slash")
                            .font(.caption2)
                            .foregroundStyle(Theme.matched)
                        reconnectButton
                    }
                    // Lower than the system's own button: that one falls off
                    // the screen below a set with a weight and a last time.
                    Button(role: .destructive) {
                        viewModel.stop()
                    } label: {
                        Text("Stop")
                            .font(.body.weight(.semibold))
                            .foregroundStyle(Theme.missed)
                            .frame(maxWidth: .infinity, minHeight: 32)
                            .background(Theme.missed.opacity(0.25), in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint("Ends the heart rate on the Watch")
                }

                if let errorMessage = viewModel.errorMessage {
                    Text(errorMessage)
                        .font(.caption2)
                        .foregroundStyle(Theme.missed)
                        .multilineTextAlignment(.center)
                }
            }
            .padding(.horizontal)
        }
    }

    /// Redrawn by the minute: the day changes, and the phone falls silent.
    @ViewBuilder private var idle: some View {
        if viewModel.state == .preparing {
            ProgressView("Starting…")
                .font(.caption)
        } else {
            TimelineView(.everyMinute) { context in
                WatchIdleView(
                    day: viewModel.today?.day(on: context.date),
                    phoneIsTraining: viewModel.phoneIsTraining(now: context.date),
                    start: viewModel.startAttempt,
                    reconnect: viewModel.reconnectAttempt,
                    onStart: viewModel.startTodaysWorkout,
                    onReconnect: viewModel.requestReconnect
                )
            }
        }
    }

    /// Heart rate and elapsed time on one compact line.
    private var summaryLine: some View {
        HStack {
            Label(heartRateText, systemImage: heartRateStatusImage)
                .foregroundStyle(Theme.missed)
                .monospacedDigit()
            Spacer()
            Text(viewModel.elapsedSeconds.mmss)
                .foregroundStyle(Theme.dim)
                .monospacedDigit()
        }
        .font(.footnote.weight(.semibold))
    }

    private var reconnectButton: some View {
        Button {
            viewModel.requestReconnect()
        } label: {
            if viewModel.isReconnectRequested {
                Label("Connecting…", systemImage: "iphone.radiowaves.left.and.right")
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
        case .acquiring: "Looking for your heart rate"
        case .recent:
            viewModel.heartRateSampleAgeSeconds.map { "\($0) s ago" } ?? "Live"
        case .delayed:
            viewModel.heartRateSampleAgeSeconds.map { "Late, \($0) s ago" } ?? "Delayed"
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
        case .acquiring: Theme.dim
        case .recent: Theme.beat
        case .delayed: Theme.matched
        case .unavailable: Theme.missed
        }
    }

}

/// The sets in front of the athlete, exactly as the phone sent them. A dumb
/// renderer: it takes a card and holds no state, so it can be previewed and
/// rendered in tests without a workout running.
struct WatchSessionCardView: View {
    let card: WatchSessionCard

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            // One exercise after the other: its line below has the name.
            if card.lines.map(\.name) != [card.heading] {
                Text(card.heading)
                    .font(.headline)
            }
            if let endsAt = card.countdownEndsAt, endsAt > .now {
                Text(timerInterval: Date.now...endsAt, countsDown: true)
                    .font(.system(.title3, design: .rounded).weight(.semibold))
                    .monospacedDigit()
                    .foregroundStyle(Theme.matched)
            }
            ForEach(card.lines) { line in
                lineView(line)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func lineView(_ line: WatchSessionCard.Line) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                if line.isDone {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(Theme.beat)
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
                    .foregroundStyle(Theme.dim)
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
                .init(id: "squat", name: "Barbell Back Squat", target: "125 lb × 8",
                      scheme: "3 × 8–10 reps", plates: "35 + 5 per side", last: "Last: 125 lb × 8", isDone: true),
                .init(id: "press", name: "Dumbbell Bench Press", target: "40 lb each × 9",
                      scheme: "3 × 8–12 reps", last: "Last: 40 lb each × 9"),
            ]
        ))
        .padding()
    }
}
