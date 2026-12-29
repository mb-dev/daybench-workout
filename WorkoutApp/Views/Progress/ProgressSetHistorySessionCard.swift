import SwiftUI
import WorkoutCore
import WorkoutFlow

/// Groups `LoggedSet`s by the `WorkoutSession` each set's `WorkoutRound`
/// belongs to: one card per session, one quiet row per set inside,
/// labeled by round — a bare row per set would read as though every
/// logged set were its own separate workout. Sets with no round/session
/// (shouldn't happen for anything this app itself logs, but not asserted
/// away) fall back to `orphaned`, rendered as bare rows — never silently
/// dropped.
struct LoggedSetSessionGroup: Identifiable {
    var id: String { session.id }
    var session: WorkoutSession
    var rounds: [LoggedSetRoundGroup]
}

struct LoggedSetRoundGroup: Identifiable {
    var id: Int { roundNumber }
    var roundNumber: Int
    var sets: [LoggedSet]
}

func groupLoggedSetsBySession(_ sets: [LoggedSet]) -> (groups: [LoggedSetSessionGroup], orphaned: [LoggedSet]) {
    let withSession = sets.filter { $0.round?.session != nil }
    let orphaned = sets.filter { $0.round?.session == nil }
    let bySessionID = Dictionary(grouping: withSession) { $0.round!.session!.id }
    let groups = bySessionID.values.compactMap { setsInSession -> LoggedSetSessionGroup? in
        guard let session = setsInSession.first?.round?.session else { return nil }
        let byRound = Dictionary(grouping: setsInSession) { $0.round!.roundNumber }
        let rounds = byRound.map { roundNumber, roundSets in
            LoggedSetRoundGroup(roundNumber: roundNumber, sets: roundSets.sorted { $0.date < $1.date })
        }.sorted { $0.roundNumber < $1.roundNumber }
        return LoggedSetSessionGroup(session: session, rounds: rounds)
    }
    .sorted { $0.session.date > $1.session.date }
    return (groups, orphaned)
}

/// "Jul 1 · Hinge Day · Zone A+B" — date · workout name, dim, one line,
/// truncation-safe. Shared by both session-card flavors below so the
/// pattern page and the per-exercise page never drift into two different
/// header grammars for the same underlying fact.
private func sessionCardHeaderText(for session: WorkoutSession) -> String {
    "\(session.date.formatted(.dateTime.month(.abbreviated).day())) · \(session.displayName)"
}

/// One card per workout session, on both the pattern page
/// (`PatternDetailView.historySection`) and the per-exercise page
/// (`ExerciseHistoryView.weightHistoryList`). Tapping a set row keeps its
/// existing behavior: it opens the same `WorkoutSessionDetailView` a bare
/// row used to.
struct SetHistoryCard: View {
    let group: LoggedSetSessionGroup
    let unit: WeightUnit

    @Environment(\.navigate) private var navigate

    var body: some View {
        Card(.tile) {
            VStack(alignment: .leading, spacing: 8) {
                Text(sessionCardHeaderText(for: group.session))
                    .font(.caption)
                    .foregroundStyle(Theme.dim)
                    .lineLimit(1)
                    .truncationMode(.tail)
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(group.rounds) { round in
                        ForEach(round.sets, id: \.id) { set in
                            Button {
                                navigate(.workoutSessionDetail(sessionID: group.session.id))
                            } label: {
                                row(round: round, set: set)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
        }
    }

    /// Only a workout done in rounds has them.
    private func setName(_ round: LoggedSetRoundGroup) -> String {
        group.session.countedRounds > 0
            ? RoundDisplay.setHistoryTag(roundNumber: round.roundNumber) : "Set \(round.roundNumber)"
    }

    private func row(round: LoggedSetRoundGroup, set: LoggedSet) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                WrapRow {
                    Text("\(setName(round)) · \(set.displayResultText(unit: unit, decimals: 0))")
                        .font(.subheadline)
                        .foregroundStyle(Theme.ink)
                    if let sideChip = set.techniqueSideChip {
                        Chip(text: sideChip, color: Theme.dim)
                    }
                    if let grip = set.grip {
                        Chip(text: grip.displayName, color: Theme.dim)
                    }
                    if let progression = set.progressionOptionLabel {
                        Chip(text: progression, color: Theme.dim)
                    }
                }
                TechniquePassDetails(pass: set)
            }
            Spacer()
            Image(systemName: "chevron.right")
                .font(.caption2)
                .foregroundStyle(Theme.faint)
        }
        .padding(.vertical, 6)
        .padding(.horizontal, 12)
        .background(Theme.card)
        .overlay { RoundedRectangle(cornerRadius: 10).stroke(Theme.edge, lineWidth: 1) }
        .clipShape(RoundedRectangle(cornerRadius: 10))
    }
}
