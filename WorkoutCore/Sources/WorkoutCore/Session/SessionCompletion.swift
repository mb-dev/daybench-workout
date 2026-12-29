import Foundation

public extension SessionPlan {
    /// Whether a fixed-duration item's served time is conditioning work.
    /// Only a cardio plan's own blocks are: a `.timed` stretch between
    /// strength rounds, or a rest-period stretch on any day, is held time
    /// and must never reach the cardio ledger.
    func timedCountsAsCardio(_ item: PlannedItem) -> Bool {
        category == .cardio && item.role == .work
    }
}

public extension SessionState {
    /// Cardio seconds the session has accumulated, including a cardio
    /// block that is still running. A running non-cardio timed item adds
    /// nothing.
    func cardioSeconds(now: Date) -> Int {
        var seconds = cardio.pendingDurationSeconds
        if case .single(let index)? = StepGroups.groups(for: plan)[safe: groupIndex],
           let item = plan.items[safe: index], plan.timedCountsAsCardio(item) {
            seconds += timed.servedSeconds(now: now)
        }
        return seconds
    }

    /// Whether the session is ending with planned work still open: any
    /// non-optional work item that has no logged set (`loggedItemIDs` is
    /// the set of `plannedItemID`s on the session's logged sets) and was
    /// not completed. Declined optional items never count, and neither
    /// does any other role (rests, rest stretches).
    ///
    /// A cardio block folded into the ledger leaves no logged set, so a
    /// block the walk already moved past without skipping it counts as
    /// completed.
    func endedEarly(loggedItemIDs: Set<String>) -> Bool {
        let groups = StepGroups.groups(for: plan)
        let firstOpenItemIndex = groups[safe: groupIndex]?.itemIndices.min() ?? plan.items.count
        return plan.items.enumerated().contains { index, item in
            guard item.role == .work, !item.optional else { return false }
            let status = self[entry: item.id].status
            if loggedItemIDs.contains(item.id) || status == .confirmed { return false }
            if plan.timedCountsAsCardio(item), index < firstOpenItemIndex, status != .skipped { return false }
            return true
        }
    }
}

/// A round's position within its block of rounds. Authored round numbers
/// are continuous across a whole day, so a 3-round main circuit followed
/// by a 2-round accessory circuit numbers its rounds 1...5; the athlete
/// should read "Round 1 of 2" for the accessory block's first round.
public struct RoundPosition: Equatable, Sendable {
    public let number: Int
    public let total: Int

    public var label: String { "Round \(number) of \(total)" }
}

public extension SessionPlan {
    /// Work rounds grouped into blocks: consecutive work rounds whose set
    /// of slot IDs is identical form one block. Derived purely from the
    /// plan's items, ascending round order.
    var roundBlocks: [[Int]] {
        var slotsByRound: [Int: Set<String>] = [:]
        for item in items where item.role == .work && item.round > 0 {
            slotsByRound[item.round, default: []].formUnion(item.slotID.map { [$0] } ?? [])
        }
        var blocks: [[Int]] = []
        var previousSlots: Set<String>?
        for round in slotsByRound.keys.sorted() {
            let slots = slotsByRound[round] ?? []
            // A coach change can leave a round with fewer or only some of
            // its block's slots; it is still that block's round.
            let continues = workoutID == nil
                ? slots == previousSlots
                : previousSlots.map { !$0.isDisjoint(with: slots) } ?? false
            if continues, !blocks.isEmpty {
                blocks[blocks.count - 1].append(round)
                previousSlots = workoutID == nil ? slots : slots.union(previousSlots ?? [])
            } else {
                blocks.append([round])
                previousSlots = slots
            }
        }
        return blocks
    }

    /// "Round N of M" for one authored round number. A day with a single
    /// block keeps the plan-wide numbering exactly (`totalRounds` counts
    /// every item); a day with several blocks counts within the round's own
    /// block.
    func roundPosition(ofRound round: Int) -> RoundPosition {
        let blocks = roundBlocks
        guard blocks.count > 1,
              let block = blocks.first(where: { $0.contains(round) }),
              let index = block.firstIndex(of: round) else {
            return RoundPosition(number: round, total: totalRounds)
        }
        return RoundPosition(number: index + 1, total: block.count)
    }
}
