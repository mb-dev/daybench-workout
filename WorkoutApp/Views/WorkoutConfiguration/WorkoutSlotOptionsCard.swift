import SwiftUI
import WorkoutCore

struct WorkoutSlotOptionsCard: View {
    @Binding var configuredPlan: SessionPlan
    let item: PlannedItem
    let slotNumber: Int
    @Binding var expandedVideoOptionID: String?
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
    private func gymNote(for option: Exercise) -> (text: String, color: Color)? {
        let gym = GymStore.shared.gymInUse(configuredPlan)
        if !gym.canDo(option) { return ("not at \(gym.name)", Theme.missed) }
        if gym.id != Gym.homeID, GymStore.shared.gym(id: Gym.homeID)?.canDo(option) == true {
            return ("home", Theme.matched)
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
            Text("A\(slotNumber)")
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
                    .sessionFont(11)
                    .foregroundStyle(Theme.dim)
                if let target = configuredPlan.targetText(for: item, unit: chosen?.effortUnit ?? .reps) {
                    Label(target, systemImage: "target")
                        .sessionFont(11)
                        .foregroundStyle(Theme.dim)
                        .accessibilityIdentifier("slot-target-\(item.slotID ?? item.id)")
                }
            }
            Spacer()
            Chip(text: "\(options.count) options")
        }
    }

    private var optionList: some View {
        VStack(spacing: 8) {
            ForEach(Array(options.enumerated()), id: \.element.id) { index, option in
                ExerciseOptionRow(
                    option: option,
                    rank: index + 1,
                    isSelected: option.id == item.exerciseID,
                    isVideoExpanded: expandedVideoOptionID == option.id,
                    // The catalog's notes place a move in the program's waves.
                    showsAuthorNote: !configuredPlan.isCoachReplacement,
                    gymNote: gymNote(for: option),
                    onSelect: {
                        guard let slotID = item.slotID else { return }
                        onSelect(option.id, slotID)
                    },
                    onToggleVideo: {
                        expandedVideoOptionID = expandedVideoOptionID == option.id ? nil : option.id
                    }
                )
            }
        }
    }
}

private struct ExerciseOptionRow: View {
    let option: Exercise
    let rank: Int
    let isSelected: Bool
    let isVideoExpanded: Bool
    let showsAuthorNote: Bool
    let gymNote: (text: String, color: Color)?
    let onSelect: () -> Void
    let onToggleVideo: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Button(action: onSelect) {
                    HStack(spacing: 10) {
                        Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                            .foregroundStyle(isSelected ? Theme.ink : Theme.faint)
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 4) {
                                Text("\(rank). \(option.name)")
                                    .sessionFont(13, weight: isSelected ? .semibold : .regular)
                                    .foregroundStyle(Theme.ink)
                                if let gymNote {
                                    Chip(text: gymNote.text, color: gymNote.color)
                                }
                            }
                            if showsAuthorNote {
                                Text(option.localizedAuthorNote() ?? "")
                                    .sessionFont(10)
                                    .foregroundStyle(Theme.dim)
                                    .lineLimit(2)
                            }
                            Label(
                                "Score \(option.evidence.scoreText) - \(option.evidence.functionalArea) - \(option.evidence.stationID)",
                                systemImage: "star"
                            )
                            .sessionFont(10)
                            .foregroundStyle(Theme.dim)
                            .lineLimit(2)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .buttonStyle(.plain)

                if option.demoURL.flatMap(URL.init(string:)) != nil {
                    Button(action: onToggleVideo) {
                        Image(systemName: "play.rectangle")
                            .sessionFont(15)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .tint(Theme.ink)
                    .accessibilityLabel("Show video for \(option.name)")
                }
            }

            if isVideoExpanded,
               let demoURL = option.demoURL,
               let url = URL(string: demoURL) {
                YouTubeInlinePreview(url: url)
                    .frame(height: YouTubeInlinePreview.minimumPlayerHeight)
                    .clipShape(RoundedRectangle(cornerRadius: 8))
            }
        }
        .padding(10)
        .background(isSelected ? Theme.ink.opacity(0.12) : Theme.card)
        .overlay { RoundedRectangle(cornerRadius: 8).stroke(Theme.edge, lineWidth: isSelected ? 0 : 1) }
        .clipShape(RoundedRectangle(cornerRadius: 8))
    }
}
