import Foundation
import WorkoutCore
import WorkoutFlow

struct BodyWeightEntryDraft: Equatable {
    var date: Date
    var weightText: String
    var unit: WeightUnit
    var note: String

    init(date: Date = .now, weight: LoggedWeight = LoggedWeight(value: 0, unit: .current), note: String = "") {
        self.date = date
        self.weightText = Self.formattedNumber(weight.value)
        self.unit = weight.unit
        self.note = note
    }

    init(entry: BodyWeightEntry) {
        self.init(date: entry.date, weight: entry.weight, note: entry.note ?? "")
    }

    var trimmedWeightText: String {
        weightText.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var trimmedNote: String {
        note.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var parsedWeight: Double? {
        let text = trimmedWeightText.replacingOccurrences(of: ",", with: "")
        guard !text.isEmpty else { return nil }
        return Double(text)
    }

    var weightIsValid: Bool {
        guard let parsedWeight else { return false }
        return parsedWeight > 0 && parsedWeight <= 1_000
    }

    var canSave: Bool {
        weightIsValid
    }

    func apply(to entry: BodyWeightEntry) {
        guard let parsedWeight, weightIsValid else { return }
        entry.date = date
        entry.weight = LoggedWeight(value: parsedWeight, unit: unit)
        entry.note = trimmedNote.isEmpty ? nil : trimmedNote
    }

    private static func formattedNumber(_ value: Double) -> String {
        guard value > 0 else { return "" }
        if value.truncatingRemainder(dividingBy: 1) == 0 {
            return String(format: "%.0f", value)
        }
        return String(format: "%.1f", value)
    }
}
