import SwiftUI
import WorkoutCore

struct ExerciseInfoCard: View {
    let exercise: Exercise
    @State private var isVideoExpanded = false

    private var demoURL: URL? {
        exercise.demoURL.flatMap(URL.init(string:))
    }

    var body: some View {
        Card(.tile) {
            VStack(alignment: .leading, spacing: 12) {
                header

                if isVideoExpanded, let demoURL {
                    YouTubeInlinePreview(url: demoURL)
                        .frame(height: YouTubeInlinePreview.minimumPlayerHeight)
                        .clipShape(RoundedRectangle(cornerRadius: 10))
                }

                if let preferenceNote = exercise.localizedAuthorNote() {
                    Text(preferenceNote)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                VStack(alignment: .leading, spacing: 8) {
                    ExerciseInfoRow(icon: "star", title: "Usefulness", value: evidenceSummary)
                    ExerciseInfoRow(icon: "chart.line.uptrend.xyaxis", title: "Tracked As", value: trackingText)
                    ExerciseInfoRow(icon: "mappin.and.ellipse", title: "Station", value: exercise.evidence.stationID)
                    if let targetText {
                        ExerciseInfoRow(icon: "target", title: "Target", value: targetText)
                    }
                    if let loadInputText {
                        ExerciseInfoRow(icon: "scalemass", title: "Load Fields", value: loadInputText)
                    }
                    if !exercise.equipment.isEmpty {
                        ExerciseInfoRow(
                            icon: "dumbbell",
                            title: "Equipment",
                            value: exercise.equipment.map(\.displayName).joined(separator: ", ")
                        )
                    }
                    if let cue = exercise.localizedCue() {
                        ExerciseInfoRow(icon: "checklist", title: "Cue", value: cue)
                    }
                    if let measurementText {
                        ExerciseInfoRow(icon: "ruler", title: "Outcome", value: measurementText)
                    }
                    if let notePrompt = exercise.notePrompt {
                        ExerciseInfoRow(icon: "note.text", title: "Notes", value: notePrompt)
                    }
                    if let sideModeText {
                        ExerciseInfoRow(icon: "arrow.left.and.right", title: "Sides", value: sideModeText)
                    }
                    ExerciseInfoRow(icon: "book", title: "Sources", value: exercise.evidence.sourceText)
                    ExerciseInfoRow(icon: "scope", title: "Tracking Rule", value: exercise.evidence.trackingRule)
                }

                if let detailText = exercise.localizedHowTo() {
                    Text(detailText)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    // The exercise page's left-aligned nav header (see
    // `ExerciseHistoryView`) already carries `context.name` as the page
    // title, so this card must not repeat it. The chips
    // (category/pattern) are this card's whole job.
    private var header: some View {
        HStack(alignment: .top, spacing: 10) {
            HStack(spacing: 6) {
                Chip(text: exercise.category.rawValue, color: Theme.categoryColor(exercise.category))
                Chip(text: exercise.pattern)
            }

            Spacer()

            if demoURL != nil {
                Button {
                    isVideoExpanded.toggle()
                } label: {
                    Image(systemName: isVideoExpanded ? "play.rectangle.fill" : "play.rectangle")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .accessibilityLabel(isVideoExpanded ? "Hide demo video" : "Show demo video")
            }
        }
    }

    private var trackingText: String {
        if exercise.category == .mobility, exercise.tracksWeight, exercise.measurement != nil {
            return "Load history + mobility outcome"
        }
        if exercise.logsAsSet {
            return exercise.tracksWeight ? "Set history with load" : "Set history without load"
        }
        return "Mobility entries"
    }

    private var evidenceSummary: String {
        "\(exercise.evidence.scoreText) - \(exercise.evidence.functionalArea) - \(exercise.evidence.programRole)"
    }

    private var targetText: String? {
        [
            exercise.humanizedPrescriptionText,
            exercise.setRange.map { range in
                range.lowerBound == range.upperBound
                    ? "\(range.lowerBound) sets"
                    : "\(range.lowerBound)-\(range.upperBound) sets"
            },
        ]
        .compactMap { $0 }
        .joined(separator: "; ")
        .nilIfEmpty
    }

    private var loadInputText: String? {
        guard !exercise.load.isEmpty else { return nil }
        return exercise.load
            .map { input in
                input.contributesToTotalLoad ? input.label : "\(input.label) (not added)"
            }
            .joined(separator: ", ")
    }

    private var measurementText: String? {
        guard let measurement = exercise.measurement else { return nil }
        return "\(measurement.label): \(measurement.prompt) Unit: \(measurement.unit)"
    }

    private var sideModeText: String? {
        switch exercise.sides {
        case .bilateral:
            return nil
        case .alternating:
            return "Alternating left/right"
        case .blocked:
            return "One side, then switch"
        }
    }
}

private struct ExerciseInfoRow: View {
    let icon: String
    let title: String
    let value: String

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: icon)
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(width: 16)
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.caption2)
                    .fontWeight(.semibold)
                    .foregroundStyle(.secondary)
                Text(value)
                    .font(.caption)
                    .foregroundStyle(.primary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

private extension String {
    var nilIfEmpty: String? {
        isEmpty ? nil : self
    }
}
