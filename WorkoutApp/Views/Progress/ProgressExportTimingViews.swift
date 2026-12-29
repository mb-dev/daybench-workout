import SwiftData
import SwiftUI
import WorkoutCore
import WorkoutFlow

// MARK: - Computer and coach

/// Settings and manual trigger for `ProgressPublisher`. Publishing is off
/// until a URL is typed; sessions also publish on their own when they end.
struct ComputerSection: View {
    @Environment(\.modelContext) private var modelContext
    @State private var url: String
    @State private var token: String
    @State private var entersByHand = false
    private let publisher = ProgressPublisher.shared
    private let health = HealthDailyPublisher.shared

    init() {
        _url = State(initialValue: ProgressPublisher.shared.baseURLString)
        _token = State(initialValue: ProgressPublisher.shared.token)
    }

    private var isOff: Bool {
        url.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var statusLine: String {
        guard !isOff else { return "Nothing is sent until your computer is connected." }
        guard let result = publisher.lastResult, let at = publisher.lastAttemptAt else { return "Nothing sent yet." }
        return "\(at.formatted(date: .abbreviated, time: .shortened)): \(result.summary)"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            CardHeader(
                title: "Your computer",
                subtitle: "Keeps your program and your log, and runs your coach. Finished workouts, cardio and body weight go there by themselves."
            )
            PairingControls()
            DisclosureGroup("Enter by hand", isExpanded: $entersByHand) {
                VStack(spacing: 8) {
                    field(TextField("Address of your computer", text: $url).keyboardType(.URL))
                    field(SecureField("Password (optional)", text: $token))
                }
                .padding(.top, 8)
            }
            .sessionFont(15, weight: .semibold)
            .tint(Theme.ink)

            if !isOff {
                AdaptiveRow(spacing: 10) {
                    Button {
                        publish()
                    } label: {
                        if publisher.isPublishing {
                            SwiftUI.ProgressView()
                        } else {
                            Text("Send now")
                        }
                    }
                    .buttonStyle(.app(.second))

                    Button("Send everything again") {
                        publisher.forgetAcknowledgements()
                        publish(resendAll: true)
                    }
                    .buttonStyle(.app(.quiet))
                }
                .disabled(publisher.isPublishing)
            }

            Text(statusLine)
                .font(.caption)
                .foregroundStyle(Theme.dim)

            Toggle("Send Apple Health to my computer", isOn: Binding(
                get: { health.isEnabled && !isOff },
                set: { enabled in Task { await health.setEnabled(enabled) } }
            ))
            .font(.subheadline)
            .tint(Theme.beat)
            .disabled(isOff)

            Text(healthStatusLine)
                .font(.caption)
                .foregroundStyle(Theme.dim)

            PrivacyPolicyLink()
        }
        .onChange(of: LaptopPairing.shared.server) {
            url = publisher.baseURLString
        }
        .onChange(of: url) { _, value in publisher.baseURLString = value }
        .onChange(of: token) { _, value in publisher.token = value }
    }

    private func field<Field: View>(_ field: Field) -> some View {
        field
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .sessionMono(12)
            .padding(8)
            .background(Theme.card)
            .overlay { RoundedRectangle(cornerRadius: 8).stroke(Theme.edge, lineWidth: 1) }
            .clipShape(RoundedRectangle(cornerRadius: 8))
    }

    private var healthStatusLine: String {
        guard !isOff, health.isEnabled else {
            return isOff
                ? "Connect your computer first."
                : "Off. Sends one summary a day: sleep, resting heart rate, heart rate variability, steps, exercise minutes, active energy, VO2 max and body weight."
        }
        if let progress = health.progress {
            return "Sending: \(progress.done) of \(progress.total) months done."
        }
        if health.isRunning { return "Reading Apple Health." }
        guard let result = health.lastResult, let at = health.lastAttemptAt else { return "Nothing sent yet." }
        return "\(at.formatted(date: .abbreviated, time: .shortened)): \(result.summary)"
    }

    /// Workouts first; Apple Health follows on its own.
    private func publish(resendAll: Bool = false) {
        Task { await PhonePairing.send(context: modelContext, mayAsk: true, resendAll: resendAll) }
    }
}

// MARK: - Session timing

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
