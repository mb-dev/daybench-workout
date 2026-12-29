import SwiftUI
import WorkoutCore

struct ExerciseInfoCard: View {
    let exercise: Exercise
    @Environment(\.openURL) private var openURL

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            WrapRow {
                Chip(text: exercise.category.rawValue, color: Theme.categoryColor(exercise.category))
                Chip(text: exercise.pattern)
            }
            Card(.tile) {
                VStack(alignment: .leading, spacing: 12) {
                    CardHeader(title: "How to do it")
                    if let detailText = exercise.localizedHowTo() ?? exercise.localizedCue() {
                        Text(detailText)
                            .font(.subheadline)
                            .foregroundStyle(Theme.ink)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if let cue = exercise.localizedCue(), exercise.localizedHowTo() != nil {
                        ExerciseInfoRow(title: "Think of", value: cue)
                    }
                    if let note = exercise.localizedAuthorNote() {
                        ExerciseInfoRow(title: "Note", value: note)
                    }
                    if let video = exercise.videoURL {
                        Button {
                            openURL(video)
                        } label: {
                            Label("Watch how (YouTube)", systemImage: "play.rectangle")
                        }
                        .buttonStyle(.app(.second))
                        .accessibilityIdentifier("open-video")
                    }
                }
            }
            if !facts.isEmpty {
                Card(.tile) {
                    VStack(alignment: .leading, spacing: 10) {
                        ForEach(facts, id: \.title) { fact in
                            ExerciseInfoRow(title: fact.title, value: fact.value)
                        }
                    }
                }
            }
        }
    }

    private var facts: [(title: String, value: String)] {
        var facts: [(title: String, value: String)] = []
        if let targetText { facts.append(("Sets and reps", targetText)) }
        if !exercise.equipment.isEmpty {
            facts.append(("You need", exercise.equipment.map(\.displayName).joined(separator: ", ")))
        }
        if let sideModeText { facts.append(("Sides", sideModeText)) }
        if let measurementText { facts.append(("Measured", measurementText)) }
        return facts
    }

    private var targetText: String? {
        let sets = exercise.setRange.map { range in
            range.lowerBound == range.upperBound
                ? "\(range.lowerBound) sets"
                : "\(range.lowerBound)–\(range.upperBound) sets"
        }
        let text = [exercise.humanizedPrescriptionText, sets].compactMap(\.self).joined(separator: ", ")
        return text.isEmpty ? nil : text
    }

    private var measurementText: String? {
        guard let measurement = exercise.measurement else { return nil }
        return "\(measurement.label), in \(measurement.unit). \(measurement.prompt)"
    }

    private var sideModeText: String? {
        switch exercise.sides {
        case .bilateral:
            return nil
        case .alternating:
            return "Left and right in turn"
        case .blocked:
            return "All reps on one side, then the other"
        }
    }
}

private struct ExerciseInfoRow: View {
    let title: String
    let value: String

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(title)
                .font(.caption)
                .foregroundStyle(Theme.dim)
            Text(value)
                .font(.subheadline)
                .foregroundStyle(Theme.ink)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}
