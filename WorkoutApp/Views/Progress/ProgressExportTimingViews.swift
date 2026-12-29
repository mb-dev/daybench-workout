import SwiftData
import SwiftUI
import WorkoutCore
import WorkoutFlow

// MARK: - Cloud export

struct CloudExportCard: View {
    let sessions: [WorkoutSession]
    let cardioLogs: [CardioSessionLog]
    let bodyWeightEntries: [BodyWeightEntry]
    @Environment(\.modelContext) private var modelContext
    @StateObject private var exporter = CloudKitWorkoutExporter()
    @State private var isExporting = false
    @State private var statusText: String?

    private var exportableSessions: [WorkoutSession] {
        sessions.filter(\.isComplete)
    }

    private var hasExportableData: Bool {
        !exportableSessions.isEmpty || !cardioLogs.filter({ $0.session == nil }).isEmpty || !bodyWeightEntries.isEmpty
    }

    var body: some View {
        Card(.tile) {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    CardHeader(
                        title: "iCloud Export",
                        subtitle: "\(exportableSessions.count) sessions · \(cardioLogs.filter { $0.session == nil }.count) standalone cardio · \(bodyWeightEntries.count) body weights"
                    )
                    Spacer()
                    Button {
                        export()
                    } label: {
                        if isExporting {
                            SwiftUI.ProgressView()
                        } else {
                            Label("Export", systemImage: "icloud.and.arrow.up")
                                .foregroundStyle(Theme.frame)
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(Theme.ink)
                    .disabled(isExporting || !hasExportableData)
                }

                if let statusText {
                    Text(statusText)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Divider()

                PublishToLaptopSection()
            }
        }
    }

    private func export() {
        isExporting = true
        statusText = nil
        Task {
            do {
                let result = try await exporter.export(context: modelContext)
                statusText = "Exported \(result.exportedSessions) sessions, \(result.exportedCardioLogs) standalone cardio logs, and \(result.exportedBodyWeights) body weights at \(result.exportedAt.formatted(date: .abbreviated, time: .shortened))."
            } catch {
                statusText = error.localizedDescription
            }
            isExporting = false
        }
    }
}

// MARK: - Publish to laptop

/// Settings and manual trigger for `ProgressPublisher`. Publishing is off
/// until a URL is typed; sessions also publish on their own when they end.
private struct PublishToLaptopSection: View {
    @Environment(\.modelContext) private var modelContext
    @State private var url: String
    @State private var token: String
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
        guard !isOff else { return "Off. Enter your laptop's address to publish logged sessions." }
        guard let result = publisher.lastResult, let at = publisher.lastAttemptAt else { return "Nothing published yet." }
        return "\(at.formatted(date: .abbreviated, time: .shortened)): \(result.summary)"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            CardHeader(
                title: "Publish to laptop",
                subtitle: "Sends logged sessions to your computer over Tailscale."
            )
            PairingControls()
            field(TextField("http://100.x.y.z:8787", text: $url).keyboardType(.URL))
            field(SecureField("Token (optional)", text: $token))

            HStack {
                Button {
                    publish()
                } label: {
                    if publisher.isPublishing {
                        SwiftUI.ProgressView()
                    } else {
                        Label("Publish now", systemImage: "laptopcomputer.and.iphone")
                            .foregroundStyle(Theme.frame)
                    }
                }
                .buttonStyle(.borderedProminent)
                .tint(Theme.ink)
                .disabled(isOff || publisher.isPublishing)

                Button("Resend all") {
                    publisher.forgetAcknowledgements()
                    publish(resendAll: true)
                }
                .buttonStyle(.borderless)
                .disabled(isOff || publisher.isPublishing)
            }

            Text(statusLine)
                .font(.caption)
                .foregroundStyle(.secondary)

            Toggle("Send Apple Health to this laptop", isOn: Binding(
                get: { health.isEnabled && !isOff },
                set: { enabled in Task { await health.setEnabled(enabled) } }
            ))
            .font(.subheadline)
            .disabled(isOff)

            Text(healthStatusLine)
                .font(.caption)
                .foregroundStyle(.secondary)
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
            return "Off. Sends one summary per day: sleep, resting heart rate, HRV, steps, exercise minutes, active energy, VO2 max and body weight."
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
        Task {
            await publisher.publishPending(context: modelContext)
            await health.run(mayAsk: true, resendAll: resendAll)
        }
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
                    title: "Workout Timing",
                    subtitle: "Actual session, giant-set, and rest time"
                )

                if timedSessions.isEmpty {
                    Text("Complete a workout to start learning where the time goes.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, minHeight: 120, alignment: .center)
                } else {
                    HStack(spacing: 18) {
                        MetricCell(label: "Avg", value: averageDurationSeconds.durationText)
                        if let averageRoundSeconds {
                            MetricCell(label: "Round", value: averageRoundSeconds.mmss)
                        }
                        MetricCell(label: "Sessions", value: "\(timedSessions.count)")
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
                Text(session.workoutName)
                    .font(.subheadline)
                    .fontWeight(.semibold)
                    .lineLimit(1)
                Text(session.date.formatted(date: .abbreviated, time: .shortened))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 2) {
                Text(session.durationSeconds.durationText)
                    .font(.subheadline)
                    .fontWeight(.semibold)
                    .monospacedDigit()
                if workSeconds > 0 || restSeconds > 0 {
                    Text("Work \(workSeconds.durationText) / Rest \(restSeconds.durationText)")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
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
