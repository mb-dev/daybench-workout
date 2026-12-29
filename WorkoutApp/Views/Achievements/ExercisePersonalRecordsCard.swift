import SwiftUI
import WorkoutCore
import WorkoutFlow

struct ExercisePersonalRecordsCard: View {
    let records: ExercisePersonalRecordBook
    private let unit = WeightUnit.current

    var body: some View {
        Card(.tile) {
            VStack(alignment: .leading, spacing: 12) {
                CardHeader(title: "Your bests")
                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], alignment: .leading, spacing: 12) {
                    if let load = records.heaviestLoad {
                        MetricCell(label: "Heaviest", value: "\(Format.compact(load)) \(unit.label)")
                    }
                    if let strength = records.estimatedStrength {
                        MetricCell(label: "Estimated max", value: "\(Format.compact(strength)) \(unit.label)")
                    }
                    if let assistance = records.leastAssistance {
                        MetricCell(label: "Least help", value: "\(Format.compact(assistance)) \(unit.label)")
                    }
                    if let duration = records.bestControlledDuration {
                        MetricCell(label: "Longest slow set", value: "\(Format.compact(duration, decimals: 1)) sec")
                    }
                }
                if !records.repRangeLoads.isEmpty {
                    Divider()
                    Text("Best weight by reps")
                        .sessionFont(11, weight: .semibold)
                        .foregroundStyle(Theme.faint)
                    AdaptiveRow {
                        ForEach(records.repRangeLoads) { record in
                            recordPill("\(record.reps) reps", value: "\(Format.compact(record.load)) \(unit.label)")
                        }
                    }
                }
                if !records.repsAtLoads.isEmpty {
                    Divider()
                    Text("Most reps at a weight")
                        .sessionFont(11, weight: .semibold)
                        .foregroundStyle(Theme.faint)
                    ForEach(records.repsAtLoads) { record in
                        HStack {
                            Text("\(Format.compact(record.load)) \(unit.label)")
                                .sessionMono(11)
                                .foregroundStyle(Theme.dim)
                            Spacer()
                            Text("\(record.reps) reps")
                                .sessionMono(11, weight: .bold)
                                .foregroundStyle(Theme.ink)
                        }
                    }
                }
            }
        }
    }

    private func recordPill(_ label: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).sessionFont(11).foregroundStyle(Theme.faint)
            Text(value).sessionMono(11, weight: .bold).foregroundStyle(Theme.ink)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(8)
        .background(Theme.cardHi)
        .clipShape(RoundedRectangle(cornerRadius: 8))
    }
}
