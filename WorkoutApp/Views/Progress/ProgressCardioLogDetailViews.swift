import SwiftUI
import SwiftData
import Charts
import WorkoutCore
import WorkoutFlow

struct CardioSessionLogDetailView: View {
    @Bindable var log: CardioSessionLog
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @Environment(\.navigate) private var navigate
    @State private var showingMetadataEditor = false
    @State private var showingDeleteConfirm = false
    @State private var deleteError: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                ScreenHeader(title: log.workoutName)
                CardioSessionDetailCard(log: log)

                if let session = log.session {
                    Button {
                        navigate(.workoutSessionDetail(sessionID: session.id))
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: "list.bullet.rectangle")
                                .foregroundStyle(.orange)
                                .frame(width: 22)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Workout Session")
                                    .font(.subheadline)
                                    .fontWeight(.semibold)
                                Text(session.date.formatted(date: .abbreviated, time: .shortened))
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(.caption2)
                                .foregroundStyle(.tertiary)
                        }
                        .padding()
                        .background(Theme.card)
                        .overlay { RoundedRectangle(cornerRadius: 12).stroke(Theme.edge, lineWidth: 1) }
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding()
        }
        .background(Theme.bg)
        .preferredColorScheme(.dark)
        .navigationTitle("")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Menu {
                    Button {
                        showingMetadataEditor = true
                    } label: {
                        Label("Edit", systemImage: "pencil")
                    }
                    Button(role: .destructive) {
                        showingDeleteConfirm = true
                    } label: {
                        Label(deleteActionTitle, systemImage: "trash")
                    }
                } label: {
                    Label("Actions", systemImage: "ellipsis.circle")
                }
            }
        }
        .sheet(isPresented: $showingMetadataEditor) {
            RecordMetadataEditor(log: log)
                .presentationDragIndicator(.visible)
        }
        .confirmationDialog(
            deleteDialogTitle,
            isPresented: $showingDeleteConfirm,
            titleVisibility: .visible
        ) {
            Button(deleteActionTitle, role: .destructive, action: deleteCardio)
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(deleteDialogMessage)
        }
        .alert(
            "Could Not Delete Cardio",
            isPresented: Binding(
                get: { deleteError != nil },
                set: { if !$0 { deleteError = nil } }
            )
        ) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(deleteError ?? "")
        }
    }

    private var deletesLinkedWorkoutSession: Bool {
        log.session?.isCardioOnlySummary == true
    }

    private var deleteActionTitle: String {
        deletesLinkedWorkoutSession ? "Delete Workout" : "Delete Cardio"
    }

    private var deleteDialogTitle: String {
        deletesLinkedWorkoutSession ? "Delete this cardio workout?" : "Delete this cardio log?"
    }

    private var deleteDialogMessage: String {
        if deletesLinkedWorkoutSession {
            return "This permanently deletes the workout session and its linked cardio log."
        }
        return "This permanently deletes this cardio log. The parent workout session stays in your history."
    }

    private func deleteCardio() {
        if let session = log.session, session.isCardioOnlySummary {
            modelContext.delete(session)
        } else {
            modelContext.delete(log)
        }

        do {
            try modelContext.save()
            dismiss()
        } catch {
            modelContext.rollback()
            deleteError = error.localizedDescription
        }
    }
}

struct CardioSessionDetailCard: View {
    let log: CardioSessionLog
    var showsDisclosure = false
    private let targetHeartRate = 130.0

    private struct ZoneDuration: Identifiable {
        var id: Int { zoneNumber }
        var zoneNumber: Int
        var seconds: Int
    }

    private var sortedHeartRateSamples: [HeartRateSample] {
        log.heartRateSamples.sorted { $0.elapsedSeconds < $1.elapsedSeconds }
    }

    private var zoneDurations: [ZoneDuration] {
        log.latestZoneDurations.enumerated().compactMap { index, duration in
            let seconds = max(Int(duration.rounded()), 0)
            guard seconds > 0 else { return nil }
            return ZoneDuration(zoneNumber: index + 1, seconds: seconds)
        }
    }

    private var eventRows: [CardioSessionEvent] {
        Array(log.events.sorted { $0.elapsedSeconds < $1.elapsedSeconds }.prefix(6))
    }

    var body: some View {
        Card {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: log.activityKind.systemImage)
                        .foregroundStyle(.orange)
                        .frame(width: 22)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(log.workoutName)
                            .font(.subheadline)
                            .fontWeight(.semibold)
                        HStack(spacing: 6) {
                            Chip(text: log.source.rawValue, color: Theme.dim)
                            Text(log.date.formatted(date: .abbreviated, time: .shortened))
                        }
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    }
                    Spacer()
                    HStack(spacing: 6) {
                        Text(log.totalDurationSeconds.durationText)
                            .font(.subheadline)
                            .fontWeight(.semibold)
                            .monospacedDigit()
                        if showsDisclosure {
                            Image(systemName: "chevron.right")
                                .font(.caption2)
                                .foregroundStyle(.tertiary)
                        }
                    }
                }

                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], alignment: .leading, spacing: 10) {
                    if let distanceMiles = log.distanceMiles {
                        MetricCell(label: "Distance", value: "\(distanceMiles.formatted(.number.precision(.fractionLength(1...2)))) mi")
                    }
                    if let pace = log.averagePaceSecondsPerMile {
                        MetricCell(label: "Avg Pace", value: "\(pace.paceText)/mi")
                    }
                    MetricCell(label: "Conditioning", value: log.conditioningDurationSeconds.minutesText)
                    MetricCell(label: "Zone 2", value: log.zoneTwoDurationSeconds.minutesText)
                    if let averageHeartRate = log.averageHeartRate {
                        MetricCell(label: "Avg HR", value: "\(averageHeartRate.formatted(.number.precision(.fractionLength(0...0)))) bpm")
                    }
                    if let peakHeartRate = log.peakHeartRate {
                        MetricCell(label: "Peak HR", value: "\(peakHeartRate.formatted(.number.precision(.fractionLength(0...0)))) bpm")
                    }
                    if let wattsAtTarget = log.wattsAtHeartRate(targetHeartRate) {
                        MetricCell(label: "W @ 130", value: wattsAtTarget.formatted(.number.precision(.fractionLength(0...0))))
                    }
                    if let averageWattage = log.averageWattage {
                        MetricCell(label: "Avg W", value: averageWattage.formatted(.number.precision(.fractionLength(0...0))))
                    }
                    if let energy = log.activeEnergyKilocalories {
                        MetricCell(label: "Active Energy", value: "\(energy.formatted(.number.precision(.fractionLength(0...0)))) kcal")
                    }
                }

                if !sortedHeartRateSamples.isEmpty {
                    Divider()
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Heart Rate")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Chart(Array(sortedHeartRateSamples.enumerated()), id: \.offset) { indexedSample in
                            let sample = indexedSample.element
                            LineMark(
                                x: .value("Minute", Double(sample.elapsedSeconds) / 60),
                                y: .value("BPM", sample.bpm)
                            )
                            .interpolationMethod(.catmullRom)
                        }
                        .chartYAxis { AxisMarks(position: .leading) }
                        .frame(height: 150)
                    }
                }

                if !zoneDurations.isEmpty {
                    Divider()
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Zone Time")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Chart(zoneDurations) { zone in
                            BarMark(
                                x: .value("Zone", "Z\(zone.zoneNumber)"),
                                y: .value("Minutes", Double(zone.seconds) / 60)
                            )
                            .foregroundStyle(zone.zoneNumber == 2 ? .green : .orange)
                        }
                        .chartYAxis { AxisMarks(position: .leading) }
                        .frame(height: 120)
                    }
                }

                if !eventRows.isEmpty {
                    Divider()
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Events")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        ForEach(Array(eventRows.enumerated()), id: \.offset) { indexedEvent in
                            let event = indexedEvent.element
                            HStack {
                                Text(event.elapsedSeconds.mmss)
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                    .monospacedDigit()
                                Text(event.kind.rawValue)
                                    .font(.caption2)
                                if let note = event.note {
                                    Text(note)
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }
                                Spacer()
                            }
                        }
                    }
                }
            }
        }
    }

}

private extension Double {
    var paceText: String {
        let seconds = max(Int(rounded()), 0)
        return "\(seconds / 60):\(String(format: "%02d", seconds % 60))"
    }
}

private extension Array where Element == Double {
    var average: Double? {
        guard !isEmpty else { return nil }
        return reduce(0, +) / Double(count)
    }
}
