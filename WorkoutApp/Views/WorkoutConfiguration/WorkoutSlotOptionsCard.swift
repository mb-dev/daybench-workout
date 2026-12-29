import SwiftUI
import WorkoutCore

struct WorkoutSlotOptionsCard: View {
    @Binding var configuredPlan: SessionPlan
    let item: PlannedItem
    let slotNumber: Int
    var onSelect: (String, String) -> Void

    private var options: [Exercise] {
        Catalog.exerciseSelectionOptions(
            policy: .swapPool(item.swapPool),
            preferredID: item.exerciseID
        )
    }

    private var chosen: Exercise? {
        item.exerciseID.flatMap { Catalog.exercise(id: $0) }
    }

    /// What the gym in use cannot do is marked; away from home, what home
    /// could also do is marked too.
    private func gymNote(for option: Exercise) -> String? {
        let gym = GymStore.shared.gymInUse(configuredPlan)
        if !gym.canDo(option) { return "Not at \(gym.name)" }
        if gym.id != Gym.homeID, GymStore.shared.gym(id: Gym.homeID)?.canDo(option) == true {
            return "Also at home"
        }
        return nil
    }

    var body: some View {
        Card {
            VStack(alignment: .leading, spacing: 10) {
                header
                optionList
            }
        }
    }

    private var header: some View {
        HStack(spacing: 10) {
            Text("\(slotNumber)")
                .sessionMono(12, weight: .bold)
                .foregroundStyle(Theme.frame)
                .frame(width: 28, height: 28)
                .background(Theme.ink)
                .clipShape(Circle())
            VStack(alignment: .leading, spacing: 2) {
                Text(chosen?.pattern ?? "")
                    .sessionFont(15, weight: .semibold)
                    .foregroundStyle(Theme.ink)
                Text(chosen?.name ?? item.exerciseName ?? "")
                    .sessionFont(13)
                    .foregroundStyle(Theme.dim)
                if let target = configuredPlan.targetText(for: item, unit: chosen?.effortUnit ?? .reps) {
                    Label(target, systemImage: "target")
                        .sessionFont(13)
                        .foregroundStyle(Theme.dim)
                        .accessibilityIdentifier("slot-target-\(item.slotID ?? item.id)")
                }
            }
        }
    }

    private var optionList: some View {
        VStack(spacing: 8) {
            ForEach(options) { option in
                ExerciseOptionRow(
                    option: option,
                    isSelected: option.id == item.exerciseID,
                    // The catalog's notes place a move in the program's waves.
                    showsAuthorNote: !configuredPlan.isCoachReplacement,
                    gymNote: gymNote(for: option),
                    onSelect: {
                        guard let slotID = item.slotID else { return }
                        onSelect(option.id, slotID)
                    }
                )
            }
        }
    }
}

private struct ExerciseOptionRow: View {
    let option: Exercise
    let isSelected: Bool
    let showsAuthorNote: Bool
    let gymNote: String?
    let onSelect: () -> Void

    @Environment(\.openURL) private var openURL

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Button(action: onSelect) {
                    HStack(spacing: 10) {
                        Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                            .foregroundStyle(isSelected ? Theme.ink : Theme.faint)
                        VStack(alignment: .leading, spacing: 2) {
                            WrapRow {
                                Text(option.name)
                                    .sessionFont(15, weight: isSelected ? .semibold : .regular)
                                    .foregroundStyle(Theme.ink)
                                if let gymNote {
                                    Chip(text: gymNote, color: Theme.dim)
                                }
                            }
                            if showsAuthorNote, let note = option.localizedAuthorNote() {
                                Text(note)
                                    .sessionFont(13)
                                    .foregroundStyle(Theme.dim)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .buttonStyle(.plain)
            }
            if let video = option.videoURL {
                Button {
                    openURL(video)
                } label: {
                    Label("Watch how (YouTube)", systemImage: "play.rectangle")
                }
                .buttonStyle(.app(.quiet, isCompact: true, fillsWidth: false))
                .accessibilityLabel("Watch how to do \(option.name), on YouTube")
            }
        }
        .padding(10)
        .background(isSelected ? Theme.ink.opacity(0.12) : Theme.card)
        .overlay { RoundedRectangle(cornerRadius: 8).stroke(Theme.edge, lineWidth: isSelected ? 0 : 1) }
        .clipShape(RoundedRectangle(cornerRadius: 8))
    }
}
