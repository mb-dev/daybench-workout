import Foundation

// Turning a `CoachWorkout` into the `SessionPlan` every surface already
// works from.

public extension CoachWorkout {
    /// A replacement as a session of `program`. It is stamped with the
    /// program so it is not mistaken for another program's visit, and
    /// `replaces` makes it count as that day in the visit order.
    func sessionPlan(
        program: ProgramDefinition,
        position: ProgramClock.Position,
        lookup: (String) -> Exercise? = { Catalog.exercise(id: $0) }
    ) -> SessionPlan {
        let roundStyle = style.flatMap(RoundStyle.init(rawValue:)) ?? .stations
        let compiled = compile(blocks ?? [], dayID: dayID, roundStyle: roundStyle, after: 0, lookup: lookup)
        var plan = SessionPlan(
            dayID: dayID,
            dayName: title ?? "Coach workout",
            category: category.flatMap(WorkoutCategory.init(fileValue:)) ?? .strength,
            wave: position.wave,
            isTestWeek: false,
            roundStyle: roundStyle,
            wavesPerCycle: position.wavesPerCycle,
            items: compiled.items
        )
        plan.programID = program.id
        plan.programContentVersion = program.contentHash
        plan.programVersion = program.version.description
        if let replaces, let replaced = program.day(id: replaces) {
            plan.standsInForDayID = replaced.id
            plan.standsInForDayName = replaced.name
        }
        plan.coachNotes = CoachNotes(slots: compiled.notes).nilIfEmpty
        return stamped(plan)
    }

    /// An adjustment applied to the program's resolved session. Day ID and
    /// slot IDs stay the program's, so exposures and rotation carry on.
    func apply(
        to plan: SessionPlan,
        lookup: (String) -> Exercise? = { Catalog.exercise(id: $0) }
    ) -> SessionPlan {
        var session = CoachSessionEditor(plan: plan, workoutID: id)
        var notes = plan.coachNotes ?? CoachNotes()
        var notices: [String] = []

        for (slotID, change) in (changes ?? [:]).sorted(by: { $0.key < $1.key }) {
            guard let original = session.items(inSlot: slotID).first else {
                notices.append("The program no longer has \"\(slotID)\", so that change was skipped.")
                continue
            }
            let was = Self.summary(of: session.items(inSlot: slotID))
            if change.remove == true {
                session.remove(slotID: slotID)
                notes.slots[slotID] = nil
                notices.append("Removed: \(original.exerciseName ?? slotID).")
                continue
            }
            var move: Exercise?
            if let id = change.move {
                guard let found = lookup(id) else {
                    notices.append("\"\(id)\" is not in this app, so that change was skipped.")
                    continue
                }
                move = found
            }
            let changesWork = change.move != nil || change.reps != nil || change.rounds != nil
                || change.load != nil || change.sets != nil || change.ramp != nil
            if let count = change.sets?.count ?? change.rounds {
                session.setCount(count, slotID: slotID)
            }
            let count = session.items(inSlot: slotID).count
            session.update(slotID: slotID) { item, index in
                let set = change.sets.flatMap { $0.indices.contains(index) ? $0[index] : $0.last }
                if let move {
                    if move.id != item.exerciseID {
                        item.grip = nil
                        item.loadOverride = nil
                        item.guidanceOverride = nil
                        item.loadFactor = nil
                        item.prescribedLoad = nil
                    }
                    item.exerciseID = move.id
                    item.exerciseName = move.name
                    if !item.swapPool.contains(move.id) { item.swapPool.append(move.id) }
                }
                let reps = (set?.reps ?? change.reps).flatMap { try? RangeText.parse($0) }
                if let move {
                    item.prescription = Self.prescription(
                        for: move,
                        reps: reps ?? item.prescription.effortRange,
                        roundStyle: plan.roundStyle,
                        note: nil
                    )
                } else if case .effort = item.prescription {
                    item = item.replacingRepRange(reps)
                } else if let reps {
                    item.prescription = .effort(reps: reps, note: nil)
                    item.guidanceOverride = nil
                }
                // The program's cue was written for its own sets and loads.
                if change.rounds != nil || change.load != nil || change.sets != nil || change.ramp != nil {
                    item.prescription = item.prescription.withoutNote
                    item.guidanceOverride = nil
                }
                if let load = set?.load ?? change.load {
                    item.prescribedLoad = load
                    item.loadFactor = nil
                    item.loadOverride = nil
                }
                let gate: ProgressionGate = change.ramp.map { $0 ? .topSet : .allSets } ?? item.progressionGate
                item.setProgression(gate: gate, setCount: count)
                if change.ramp == true { item.setNumber = index + 1 }
                if changesWork { item.coachChanged = "Program: \(was)" }
            }
            if let note = change.note {
                notes.slots[slotID] = note
            } else if change.move != nil {
                // The week's note was about the move that is gone.
                notes.slots[slotID] = nil
            }
        }

        if let between, !between.isEmpty {
            // Every move or none: half a list is not what the coach wrote.
            let unknown = between.compactMap(\.move).first { lookup($0) == nil }
            if let unknown {
                notices.append("\"\(unknown)\" is not in this app, so the change between rounds was skipped.")
            } else if !session.setBetween(Self.betweenItems(between, id: plan.dayID, round: 0, lookup: lookup)) {
                notices.append("No repeated rounds are left, so the change between rounds was skipped.")
            }
        }

        if let add, !add.isEmpty {
            let compiled = compile(add, dayID: plan.dayID, roundStyle: plan.roundStyle, after: 0, lookup: lookup)
            session.append(compiled.items.map { item in
                var item = item
                if item.role == .work { item.coachChanged = "Added to the program" }
                return item
            })
            notes.slots.merge(compiled.notes) { _, added in added }
        }

        var result = session.plan()
        // The day's note was written for the program's own stretch.
        if session.replacedBetween { result.notes = nil }
        result.coachNotes = notes.nilIfEmpty
        result.coachNotices = notices.isEmpty ? nil : notices
        return stamped(result)
    }

    private func stamped(_ plan: SessionPlan) -> SessionPlan {
        var plan = plan
        plan.workoutID = id
        plan.workoutHash = contentHash
        plan.why = why
        plan.place = isReplacement ? place : nil
        if let gym { plan.gymID = gym }
        return plan
    }

    /// "Keiser Standing Shoulder Press · 3 × 8-12": what a slot held before
    /// the coach touched it.
    private static func summary(of items: [PlannedItem]) -> String {
        guard let first = items.first else { return "" }
        let name = first.exerciseName ?? first.exerciseID ?? "Exercise"
        guard let reps = first.prescription.effortRange else { return name }
        return "\(name) · \(items.count) × \(RangeText.text(reps))"
    }

    private static func prescription(
        for move: Exercise,
        reps: ClosedRange<Int>?,
        roundStyle: RoundStyle,
        note: String?
    ) -> Prescription {
        if move.durationSeconds != nil { return .timed }
        if move.tempo != nil, roundStyle == .circuit || reps == nil { return .tempo }
        return .effort(reps: reps ?? 8...12, note: note)
    }

    /// Blocks as planned items. Rounds run on across the sets blocks,
    /// because stations are grouped by round number; each block's own set
    /// count is in `setNumber`.
    private func compile(
        _ blocks: [Block],
        dayID: String,
        roundStyle: RoundStyle,
        after startRound: Int,
        lookup: (String) -> Exercise?
    ) -> (items: [PlannedItem], notes: [String: String]) {
        var items: [PlannedItem] = []
        var notes: [String: String] = [:]
        var round = startRound

        for block in blocks {
            switch block.type {
            case "move":
                guard let move = block.move.flatMap(lookup) else { continue }
                items.append(Self.held(move, id: "\(dayID)-\(block.id)", round: 0, role: .work))
            case "rest":
                guard let seconds = block.seconds else { continue }
                items.append(PlannedItem(id: "\(dayID)-\(block.id)", round: 0, role: .rest, prescription: .rest(seconds: seconds)))
            case "sets":
                let rounds = max(block.rounds ?? 1, 1)
                for set in 1...rounds {
                    round += 1
                    for item in block.items ?? [] {
                        guard let move = lookup(item.move) else { continue }
                        let slotID = "\(block.id)-\(item.id)"
                        let spec = item.sets.flatMap { $0.indices.contains(set - 1) ? $0[set - 1] : nil }
                            ?? SetSpec(reps: item.reps, load: item.load)
                        var pool = [move.id]
                        for swap in item.swaps ?? [] where !pool.contains(swap) { pool.append(swap) }
                        if let note = item.note { notes[slotID] = note }
                        items.append(PlannedItem(
                            id: "\(dayID)-r\(round)-\(slotID)",
                            round: round,
                            role: .work,
                            slotID: slotID,
                            exerciseID: move.id,
                            exerciseName: move.name,
                            prescription: Self.prescription(
                                for: move,
                                reps: spec.reps.flatMap { try? RangeText.parse($0) },
                                roundStyle: roundStyle,
                                note: nil
                            ),
                            swapPool: pool,
                            progressionGate: item.ramp == true ? .topSet : .allSets,
                            progressionSetCount: rounds,
                            prescribedLoad: spec.load,
                            setNumber: set
                        ))
                    }
                    guard set < rounds else { continue }
                    items += Self.betweenItems(block.between ?? [], id: "\(dayID)-r\(round)-\(block.id)", round: round, lookup: lookup)
                }
            default:
                continue
            }
        }
        return (items, notes)
    }

    /// A move running its own tempo or duration.
    private static func held(_ move: Exercise, id: String, round: Int, role: PlanRole) -> PlannedItem {
        PlannedItem(
            id: id,
            round: round,
            role: role,
            exerciseID: move.id,
            exerciseName: move.name,
            prescription: move.durationSeconds != nil ? .timed : .tempo
        )
    }

    /// What runs after one round: a `between` list as items.
    private static func betweenItems(
        _ between: [Between],
        id: String,
        round: Int,
        lookup: (String) -> Exercise?
    ) -> [PlannedItem] {
        between.enumerated().compactMap { index, entry in
            let id = "\(id)-between\(index + 1)"
            if entry.type == "rest", let seconds = entry.seconds {
                return PlannedItem(id: id, round: round, role: .rest, prescription: .rest(seconds: seconds))
            }
            return entry.move.flatMap(lookup).map { held($0, id: id, round: round, role: .restStretch) }
        }
    }
}

extension Prescription {
    var withoutNote: Prescription {
        switch self {
        case .effort(let reps, _): .effort(reps: reps, note: nil)
        case .restPause(let firstSet, let total, _): .restPause(firstSet: firstSet, total: total, note: nil)
        case .tempo, .timed, .rest: self
        }
    }

    var effortRange: ClosedRange<Int>? {
        switch self {
        case .effort(let reps, _): reps
        case .restPause(_, let total, _): total
        case .tempo, .timed, .rest: nil
        }
    }
}

/// A resolved session taken apart into its rounds, so sets can be dropped
/// and added without breaking the round numbering stations are grouped by.
private struct CoachSessionEditor {
    /// An item and where the program had it.
    private struct Entry {
        var item: PlannedItem
        /// Position in the program's session; `nil` for what the coach's
        /// changes put there.
        var origin: Int?
        /// Written by the coach (`add`, `between`), so never cleared away.
        var authored = false
    }

    /// One round of a block with what follows it, or a single item outside
    /// any round (`block == nil`).
    private struct Segment {
        var block: Int?
        /// The round in its own order, up to its last work item: a rest
        /// between two of its moves stays where the program has it.
        var body: [Entry]
        /// What runs between this round and the next.
        var after: [Entry] = []

        var hasWork: Bool { body.contains { $0.item.role == .work } }
    }

    private let original: SessionPlan
    private var segments: [Segment] = []
    /// Set when items were added or removed, so round numbers may have
    /// gaps or clashes.
    private var reshaped = false
    /// Set when work was taken out, which can strand the rests around it.
    private var removedWork = false
    /// The slots of the first block that repeats, the one `between` is for.
    private let mainSlots: Set<String>
    /// The `between` items, not yet placed in a round.
    private var between: [PlannedItem]?

    var replacedBetween: Bool { between != nil }

    init(plan: SessionPlan, workoutID: String) {
        original = plan
        // A coach's session groups rounds that share any slot.
        var grouped = plan
        grouped.workoutID = workoutID
        let main = plan.ordering == .slotMajor ? nil : grouped.roundBlocks.first { $0.count > 1 }
        mainSlots = Set(plan.items.filter { $0.role == .work && main?.contains($0.round) == true }.compactMap(\.slotID))

        let blocks = plan.roundBlocks
        var lastRound: Int?
        var rounds: [(block: Int?, entries: [Entry])] = []
        for (origin, item) in plan.items.enumerated() {
            let entry = Entry(item: item, origin: origin)
            if item.round == 0 {
                rounds.append((nil, [entry]))
                lastRound = nil
                continue
            }
            // Straight sets repeat round numbers per exercise, so there
            // every set is a segment of its own.
            let startsSegment = plan.ordering == .slotMajor ? item.role == .work : item.round != lastRound
            if startsSegment || rounds.isEmpty {
                rounds.append((blocks.firstIndex { $0.contains(item.round) }, []))
            }
            rounds[rounds.count - 1].entries.append(entry)
            lastRound = item.round
        }
        segments = rounds.map { Self.segment(block: $0.block, $0.entries) }
    }

    private static func segment(block: Int?, _ entries: [Entry]) -> Segment {
        let end = entries.lastIndex { $0.item.role == .work }.map { $0 + 1 } ?? 0
        return Segment(block: block, body: Array(entries[..<end]), after: Array(entries[end...]))
    }

    func items(inSlot slotID: String) -> [PlannedItem] {
        segments.flatMap(\.body).map(\.item).filter { $0.slotID == slotID && $0.role == .work }
    }

    /// `change` gets each of the slot's sets with its 0-based set index.
    mutating func update(slotID: String, _ change: (inout PlannedItem, Int) -> Void) {
        var index = 0
        for segment in segments.indices {
            for entry in segments[segment].body.indices where segments[segment].body[entry].item.slotID == slotID {
                change(&segments[segment].body[entry].item, index)
                index += 1
            }
        }
    }

    mutating func remove(slotID: String) {
        reshaped = true
        removedWork = true
        for index in segments.indices {
            segments[index].body.removeAll { $0.item.slotID == slotID }
        }
    }

    /// Fewer sets drop the slot from the last rounds; more add rounds with
    /// only the added slots at the end of its block.
    mutating func setCount(_ count: Int, slotID: String) {
        let current = items(inSlot: slotID)
        guard count != current.count, var last = current.last else { return }
        reshaped = true
        if count < current.count {
            removedWork = true
            var excess = current.count - count
            for index in segments.indices.reversed() where excess > 0 {
                if let found = segments[index].body.lastIndex(where: { $0.item.slotID == slotID }) {
                    segments[index].body.remove(at: found)
                    excess -= 1
                }
            }
            return
        }
        let slotMajor = original.ordering == .slotMajor
        guard let home = segments.lastIndex(where: { $0.body.contains { $0.item.slotID == slotID } }) else { return }
        let block = segments[home].block
        // New rounds go after the block's own (straight sets: after the
        // exercise's), before rounds another slot has already added.
        var position = slotMajor
            ? home
            : segments.lastIndex { $0.block == block && $0.body.first.map { $0.item.round != 0 } == true } ?? home
        for _ in current.count..<count {
            var item = last
            item.setNumber = last.progressionSet + 1
            item.round = 0
            last = item
            position += 1
            if !slotMajor, position < segments.count, segments[position].block == block {
                segments[position].body.append(Entry(item: item))
            } else {
                segments.insert(Segment(block: block, body: [Entry(item: item)]), at: position)
            }
        }
    }

    /// Puts `items` between the main rounds, in place of whatever the
    /// program has there. `false` when no two are left.
    mutating func setBetween(_ items: [PlannedItem]) -> Bool {
        guard segments.filter(isMain).count > 1 else { return false }
        between = items
        reshaped = true
        return true
    }

    private func isMain(_ segment: Segment) -> Bool {
        segment.block != nil && segment.body.contains { entry in
            entry.item.role == .work && entry.item.slotID.map(mainSlots.contains) == true
        }
    }

    /// Added blocks run after the program's own, numbered from 1; `plan()`
    /// numbers them on.
    mutating func append(_ items: [PlannedItem]) {
        reshaped = true
        var block = segments.compactMap(\.block).max() ?? -1
        var lastSet = 0
        var lastRound: Int?
        var rounds: [(block: Int?, entries: [Entry])] = []
        for item in items {
            let entry = Entry(item: item, authored: true)
            if item.round == 0 {
                rounds.append((nil, [entry]))
                lastRound = nil
                continue
            }
            if item.round != lastRound {
                if (item.setNumber ?? 1) <= lastSet || lastRound == nil { block += 1 }
                rounds.append((block, []))
                lastSet = item.setNumber ?? lastSet
            }
            rounds[rounds.count - 1].entries.append(entry)
            lastRound = item.round
        }
        segments += rounds.map { Self.segment(block: $0.block, $0.entries) }
    }

    func plan() -> SessionPlan {
        var result = original
        guard reshaped else {
            result.items = segments.flatMap { $0.body + $0.after }.map(\.item)
            return result
        }
        // A round whose work is all gone takes its breaks with it.
        var segments = segments.filter { $0.hasWork || ($0.block == nil && !($0.body + $0.after).isEmpty) }

        // Breaks sit between rounds of a block, never after its last one.
        if original.ordering != .slotMajor {
            for index in segments.indices {
                guard let block = segments[index].block else { continue }
                let isLast = index + 1 >= segments.count || segments[index + 1].block != block
                if isLast {
                    segments[index].after = []
                } else if segments[index].after.isEmpty {
                    let earlier = segments[..<index].last { $0.block == block && !$0.after.isEmpty }?.after ?? []
                    segments[index].after = earlier.map { Entry(item: $0.item, authored: $0.authored) }
                }
            }
        }

        let lastMain = segments.lastIndex(where: isMain)
        var round = 0
        var entries: [Entry] = []
        for (index, segment) in segments.enumerated() {
            guard segment.block != nil else {
                entries += segment.body + segment.after
                continue
            }
            round += 1
            let replaced = between != nil && isMain(segment)
            for var entry in segment.body + (replaced ? [] : segment.after) {
                let number = original.ordering == .slotMajor
                    ? (entry.item.role == .work ? entry.item.progressionSet : entries.last?.item.round ?? 1)
                    : round
                if entry.item.round != number {
                    // Progression keeps counting the program's own set.
                    if entry.item.role == .work, entry.item.setNumber == nil, entry.item.round > 0 {
                        entry.item.setNumber = entry.item.round
                    }
                    entry.item.round = number
                    entry.item.id = Self.id(for: entry.item, dayID: original.dayID)
                }
                entries.append(entry)
            }
            if let between, replaced, index != lastMain {
                let was = Self.name(of: segments.filter(isMain).flatMap(\.after).first?.item)
                entries += between.enumerated().map { position, item in
                    var item = item
                    item.round = round
                    item.id = "\(original.dayID)-r\(round)-between\(position + 1)"
                    if item.role == .restStretch { item.coachChanged = was.map { "Program: \($0)" } ?? "Added to the program" }
                    return Entry(item: item, authored: true)
                }
            }
        }
        if removedWork { entries = clearingStrandedRests(entries) }
        result.items = entries.map(\.item)
        return result
    }

    /// Drops the rests that taking work out left with nothing to separate:
    /// at the start, at the end, or against another rest (the longer one
    /// stays). Where the program, or the coach's own list, has them so,
    /// they stay.
    private func clearingStrandedRests(_ entries: [Entry]) -> [Entry] {
        var kept: [Entry] = []
        for entry in entries {
            if let seconds = entry.item.restSeconds {
                if !entry.authored, entry.origin != 0, !kept.contains(where: { $0.item.role != .rest }) { continue }
                if let previous = kept.last, let held = previous.item.restSeconds,
                   !(previous.authored && entry.authored),
                   !(previous.origin.map { $0 + 1 == entry.origin } ?? false) {
                    if seconds > held { kept[kept.count - 1] = entry }
                    continue
                }
            }
            kept.append(entry)
        }
        while let last = kept.last, last.item.restSeconds != nil, !last.authored,
              last.origin != original.items.count - 1 {
            kept.removeLast()
        }
        return kept
    }

    private static func name(of between: PlannedItem?) -> String? {
        guard let between else { return nil }
        if let seconds = between.restSeconds { return "\(seconds)s rest" }
        return between.exerciseName ?? between.exerciseID
    }

    private static func id(for item: PlannedItem, dayID: String) -> String {
        if let seconds = item.restSeconds { return "\(dayID)-r\(item.round)-rest-\(seconds)" }
        return "\(dayID)-r\(item.round)-\(item.slotID ?? item.exerciseID ?? item.id)"
    }
}

private extension PlannedItem {
    var restSeconds: Int? {
        if case .rest(let seconds) = prescription { seconds } else { nil }
    }
}
