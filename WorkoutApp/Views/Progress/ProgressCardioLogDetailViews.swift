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
                ScreenHeader(title: log.displayName)
                CardioSessionDetailCard(log: log)

                if let session = log.session {
                    Button {
                        navigate(.workoutSessionDetail(sessionID: session.id))
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: "list.bullet.rectangle")
                                .foregroundStyle(Theme.dim)
                                .frame(width: 22)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Workout")
                                    .font(.subheadline)
                                    .fontWeight(.semibold)
                                Text(session.date.formatted(date: .abbreviated, time: .shortened))
                                    .font(.caption2)
                                    .foregroundStyle(Theme.dim)
                            }
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(.caption2)
                                .foregroundStyle(Theme.faint)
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
        .screenBar(log.displayName)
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
            "Not deleted",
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
        deletesLinkedWorkoutSession ? "Delete workout" : "Delete cardio"
    }

    private var deleteDialogTitle: String {
        deletesLinkedWorkoutSession ? "Delete this workout?" : "Delete this cardio?"
    }

    private var deleteDialogMessage: String {
        if deletesLinkedWorkoutSession {
            return "The workout and its cardio are gone for good."
        }
        return "This cardio is gone for good. The workout stays in your history."
    }

    private func deleteCardio() {
        let deleted: (kind: ExportKind, id: String)
        if let session = log.session, session.isCardioOnlySummary {
            deleted = (.sessions, session.id)
            modelContext.delete(session)
        } else {
            deleted = (.cardio, log.id)
            modelContext.delete(log)
        }

        do {
            try modelContext.save()
            PhonePairing.deleted(deleted.kind, id: deleted.id, context: modelContext)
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
                        .foregroundStyle(Theme.dim)
                        .frame(width: 22)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(log.displayName)
                            .font(.subheadline)
                            .fontWeight(.semibold)
                        HStack(spacing: 6) {
                            Chip(text: log.source.rawValue, color: Theme.dim)
                            Text(log.date.formatted(date: .abbreviated, time: .shortened))
                        }
                        .font(.caption2)
                        .foregroundStyle(Theme.dim)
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
                                .foregroundStyle(Theme.faint)
                        }
                    }
                }

                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], alignment: .leading, spacing: 10) {
                    if let distanceMiles = log.distanceMiles {
                        MetricCell(label: "Distance", value: "\(distanceMiles.formatted(.number.precision(.fractionLength(1...2)))) mi")
                    }
                    if let pace = log.averagePaceSecondsPerMile {
                        MetricCell(label: "Average pace", value: "\(pace.paceText)/mi")
                    }
                    MetricCell(label: "Cardio time", value: log.conditioningDurationSeconds.minutesText)
                    MetricCell(label: "Easy minutes", value: log.zoneTwoDurationSeconds.minutesText)
                    if let averageHeartRate = log.averageHeartRate {
                        MetricCell(label: "Average heart rate", value: "\(averageHeartRate.formatted(.number.precision(.fractionLength(0...0)))) bpm")
                    }
                    if let peakHeartRate = log.peakHeartRate {
                        MetricCell(label: "Highest heart rate", value: "\(peakHeartRate.formatted(.number.precision(.fractionLength(0...0)))) bpm")
                    }
                    if let wattsAtTarget = log.wattsAtHeartRate(targetHeartRate) {
                        MetricCell(label: "Watts at 130 bpm", value: wattsAtTarget.formatted(.number.precision(.fractionLength(0...0))))
                    }
                    if let averageWattage = log.averageWattage {
                        MetricCell(label: "Average watts", value: averageWattage.formatted(.number.precision(.fractionLength(0...0))))
                    }
                    if let energy = log.activeEnergyKilocalories {
                        MetricCell(label: "Active energy", value: "\(energy.formatted(.number.precision(.fractionLength(0...0)))) kcal")
                    }
                }

                if !sortedHeartRateSamples.isEmpty {
                    Divider()
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Heart rate")
                            .font(.caption)
                            .foregroundStyle(Theme.dim)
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
                        Text("Time in each zone")
                            .font(.caption)
                            .foregroundStyle(Theme.dim)
                        Chart(zoneDurations) { zone in
                            BarMark(
                                x: .value("Zone", "Z\(zone.zoneNumber)"),
                                y: .value("Minutes", Double(zone.seconds) / 60)
                            )
                            .foregroundStyle(zone.zoneNumber == 2 ? Theme.beat : Theme.cardio)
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
                            .foregroundStyle(Theme.dim)
                        ForEach(Array(eventRows.enumerated()), id: \.offset) { indexedEvent in
                            let event = indexedEvent.element
                            HStack {
                                Text(event.elapsedSeconds.mmss)
                                    .font(.caption2)
                                    .foregroundStyle(Theme.dim)
                                    .monospacedDigit()
                                Text(event.kind.rawValue)
                                    .font(.caption2)
                                if let note = event.note {
                                    Text(note)
                                        .font(.caption2)
                                        .foregroundStyle(Theme.dim)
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
