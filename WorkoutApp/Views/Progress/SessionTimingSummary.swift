import SwiftUI
import WorkoutCore
import WorkoutFlow

struct SessionTimingSummary: View {
    let sessions: [WorkoutSession]

    @Environment(\.navigate) private var navigate

    private var timedSessions: [WorkoutSession] {
        sessions
            .filter { $0.durationSeconds > 0 }
            .sorted { $0.date > $1.date }
    }

    private var averageDurationSeconds: Int {
        guard !timedSessions.isEmpty else { return 0 }
        return timedSessions.reduce(0) { $0 + $1.durationSeconds } / timedSessions.count
    }

    private var averageRoundSeconds: Int? {
        let roundDurations = timedSessions
            .flatMap(\.rounds)
            .map(\.durationSeconds)
            .filter { $0 > 0 }
        guard !roundDurations.isEmpty else { return nil }
        return roundDurations.reduce(0, +) / roundDurations.count
    }

    var body: some View {
        Card(.tile) {
            VStack(alignment: .leading, spacing: 12) {
                CardHeader(
                    title: "Workout time",
                    subtitle: "How long you train and rest"
                )

                if timedSessions.isEmpty {
                    Text("Finish a workout to see where the time goes.")
                        .font(.caption)
                        .foregroundStyle(Theme.dim)
                        .frame(maxWidth: .infinity, minHeight: 120, alignment: .center)
                } else {
                    HStack(spacing: 18) {
                        MetricCell(label: "Average", value: averageDurationSeconds.durationText)
                        if let averageRoundSeconds {
                            MetricCell(label: "Round", value: averageRoundSeconds.mmss)
                        }
                        MetricCell(label: "Workouts", value: "\(timedSessions.count)")
                    }

                    Divider()

                    VStack(spacing: 10) {
                        ForEach(Array(timedSessions.prefix(5)), id: \.id) { session in
                            Button {
                                navigate(.workoutSessionDetail(sessionID: session.id))
                            } label: {
                                timingRow(for: session)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
        }
    }

    private func timingRow(for session: WorkoutSession) -> some View {
        let workSeconds = duration(in: session, matching: [.superset, .exercise])
        let restSeconds = duration(in: session, matching: [.rest])
        return HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 2) {
                Text(session.displayName)
                    .font(.subheadline)
                    .fontWeight(.semibold)
                    .lineLimit(1)
                Text(session.date.formatted(date: .abbreviated, time: .shortened))
                    .font(.caption2)
                    .foregroundStyle(Theme.dim)
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 2) {
                Text(session.durationSeconds.durationText)
                    .font(.subheadline)
                    .fontWeight(.semibold)
                    .monospacedDigit()
                if workSeconds > 0 || restSeconds > 0 {
                    Text("Sets \(workSeconds.durationText) · rest \(restSeconds.durationText)")
                        .font(.caption2)
                        .foregroundStyle(Theme.dim)
                        .monospacedDigit()
                }
            }
        }
        .padding(.vertical, 2)
    }

    private func duration(in session: WorkoutSession, matching kinds: [WorkoutActivityTimingKind]) -> Int {
        let rawValues = Set(kinds.map(\.rawValue))
        return session.activityTimings
            .filter { rawValues.contains($0.kindRawValue) }
            .reduce(0) { $0 + $1.durationSeconds }
    }
}
