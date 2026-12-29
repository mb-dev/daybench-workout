import SwiftUI
import WorkoutCore

/// The Watch while no workout runs on it: today, as the phone last said it,
/// and Start. A dumb renderer, so tests and pictures can show every case.
struct WatchIdleView: View {
    enum Attempt: Equatable {
        case none, running, failed(String)
    }

    /// Today's entry; nil when the phone never said anything about today.
    let day: WatchToday.Day?
    /// A workout runs on the phone and this Watch is not part of it.
    let phoneIsTraining: Bool
    var start = Attempt.none
    var reconnect = Attempt.none
    var onStart: () -> Void = {}
    var onReconnect: () -> Void = {}

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            // While Start is under way the phone is already training.
            if phoneIsTraining, start != .running {
                text("Your workout runs on your iPhone, without this Watch.")
                button("Reconnect", busy: "Connecting…", attempt: reconnect, action: onReconnect)
            } else if let day {
                Text(day.title)
                    .font(.headline)
                    .foregroundStyle(Theme.ink)
                    .fixedSize(horizontal: false, vertical: true)
                if let detail = day.detail { text(detail) }
                if day.canStart {
                    button("Start", busy: "Starting…", attempt: start, action: onStart)
                }
                if !day.exercises.isEmpty {
                    Text(day.exercises.joined(separator: "\n"))
                        .font(.footnote)
                        .foregroundStyle(Theme.dim)
                        .fixedSize(horizontal: false, vertical: true)
                }
            } else {
                text("Open Daybench on your iPhone once.")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func text(_ text: String) -> some View {
        Text(text)
            .font(.footnote)
            .foregroundStyle(Theme.ink)
            .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder
    private func button(_ title: String, busy: String, attempt: Attempt, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(attempt == .running ? busy : title)
                .font(.headline)
                .foregroundStyle(Theme.frame)
                .frame(maxWidth: .infinity)
        }
        .buttonStyle(.borderedProminent)
        .tint(Theme.ink)
        .disabled(attempt == .running)
        if case .failed(let reason) = attempt { text(reason) }
    }
}
