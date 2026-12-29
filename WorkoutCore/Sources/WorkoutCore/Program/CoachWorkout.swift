import Foundation

/// One dated change written by the coach: the layer above the program and
/// below the athlete's own picks. A file either adjusts part of the
/// program's session (`adjusts` with `changes`, `add` and/or `between`)
/// or replaces
/// it (`blocks`). It is a plan, never evidence: it is done only when a
/// completed session carries its id.
///
/// Both forms compile to the ordinary `SessionPlan`, so the player, the
/// logbook and the Watch card work from it as they do from the program.
public struct CoachWorkout: Codable, Equatable, Sendable, Identifiable {
    public static let kind = "workout"
    public static let currentSchemaVersion = 1
    /// A replacement's day ID is this prefix plus the workout ID.
    public static let dayIDPrefix = "coach-"

    public typealias Load = WeekPlan.SuggestedLoad

    /// One set of an item whose sets differ.
    public struct SetSpec: Codable, Equatable, Sendable {
        public var reps: String?
        public var load: Load?

        public init(reps: String? = nil, load: Load? = nil) {
            self.reps = reps
            self.load = load
        }
    }

    /// What an adjustment does to one of the program's slots. Anything
    /// left out stays as the program has it.
    public struct Change: Codable, Equatable, Sendable {
        public var move: String?
        public var reps: String?
        public var rounds: Int?
        public var load: Load?
        public var sets: [SetSpec]?
        public var ramp: Bool?
        public var note: String?
        public var remove: Bool?

        public init(
            move: String? = nil, reps: String? = nil, rounds: Int? = nil, load: Load? = nil,
            sets: [SetSpec]? = nil, ramp: Bool? = nil, note: String? = nil, remove: Bool? = nil
        ) {
            self.move = move
            self.reps = reps
            self.rounds = rounds
            self.load = load
            self.sets = sets
            self.ramp = ramp
            self.note = note
            self.remove = remove
        }
    }

    public struct Item: Codable, Equatable, Sendable {
        public var id: String
        public var move: String
        public var reps: String?
        public var load: Load?
        public var sets: [SetSpec]?
        public var ramp: Bool?
        public var note: String?
        public var swaps: [String]?

        public init(
            id: String, move: String, reps: String? = nil, load: Load? = nil, sets: [SetSpec]? = nil,
            ramp: Bool? = nil, note: String? = nil, swaps: [String]? = nil
        ) {
            self.id = id
            self.move = move
            self.reps = reps
            self.load = load
            self.sets = sets
            self.ramp = ramp
            self.note = note
            self.swaps = swaps
        }
    }

    /// A rest or a move held between rounds.
    public struct Between: Codable, Equatable, Sendable {
        public var type: String
        public var seconds: Int?
        public var move: String?

        public init(type: String, seconds: Int? = nil, move: String? = nil) {
            self.type = type
            self.seconds = seconds
            self.move = move
        }
    }

    /// `sets` (one item: straight sets; several: a superset), `move` (a
    /// move running its own tempo or duration) or `rest`.
    public struct Block: Codable, Equatable, Sendable {
        public var type: String
        public var id: String
        public var rounds: Int?
        public var items: [Item]?
        public var between: [Between]?
        public var seconds: Int?
        public var move: String?

        public init(
            type: String, id: String, rounds: Int? = nil, items: [Item]? = nil,
            between: [Between]? = nil, seconds: Int? = nil, move: String? = nil
        ) {
            self.type = type
            self.id = id
            self.rounds = rounds
            self.items = items
            self.between = between
            self.seconds = seconds
            self.move = move
        }
    }

    public var kind: String
    public var schemaVersion: Int
    public var id: String
    /// `yyyy-MM-dd` on the athlete's own calendar.
    public var date: String
    public var why: String?
    /// The gym this workout is written for, by id. Its moves and loads must
    /// be possible there.
    public var gym: String?

    // Adjust
    public var adjusts: String?
    public var changes: [String: Change]?
    public var add: [Block]?
    /// Takes the place of what the program runs between the rounds of its
    /// main block, the session's first that repeats.
    public var between: [Between]?

    // Replace
    public var title: String?
    public var place: String?
    public var category: String?
    public var style: String?
    public var replaces: String?
    public var blocks: [Block]?

    public var isReplacement: Bool { blocks != nil }
    public var dayID: String { Self.dayIDPrefix + id }

    public init(
        id: String, date: String, why: String? = nil, gym: String? = nil,
        adjusts: String? = nil, changes: [String: Change]? = nil, add: [Block]? = nil, between: [Between]? = nil,
        title: String? = nil, place: String? = nil, category: String? = nil,
        style: String? = nil, replaces: String? = nil, blocks: [Block]? = nil
    ) {
        self.kind = Self.kind
        self.schemaVersion = Self.currentSchemaVersion
        self.id = id
        self.date = date
        self.why = why
        self.gym = gym
        self.adjusts = adjusts
        self.changes = changes
        self.add = add
        self.between = between
        self.title = title
        self.place = place
        self.category = category
        self.style = style
        self.replaces = replaces
        self.blocks = blocks
    }

    /// Identifies this exact content, so a published session says which
    /// version of the file it ran.
    public var contentHash: String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return ContentHash.hex((try? encoder.encode(self)) ?? Data())
    }

    // MARK: - Dates

    public static func dateKey(for date: Date, calendar: Calendar = .mondayFirst) -> String {
        WorkoutOccurrenceOverrideStore.dateKey(for: date, calendar: calendar)
    }

    public func day(calendar: Calendar = .mondayFirst) -> Date? {
        let formatter = WeekPlan.dayFormatter.copy() as! DateFormatter
        formatter.timeZone = calendar.timeZone
        guard let parsed = formatter.date(from: date), formatter.string(from: parsed) == date else { return nil }
        return parsed
    }

    /// IDs name files and URL paths on the laptop.
    static func isValidID(_ id: String) -> Bool {
        !id.isEmpty && id.count <= 128 && !id.hasPrefix(".")
            && id.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || "._-".contains($0)) }
    }
}

// MARK: - Validation

public extension CoachWorkout {
    struct ValidationError: Error, Equatable, CustomStringConvertible {
        public enum Reason: Equatable, Sendable {
            case wrongKind, unsupportedSchemaVersion, badID, idDiffersFromFileName, badDate
            case unknownProgram, bothChangesAndBlocks, emptyWorkout, fieldNotAllowed, missingField
            case unknownDay, unknownSlot, unknownMove, unknownBlockType, unknownValue
            case unknownLoadField, loadFieldNotOnMove, loadNotPositive
            case badReps, duplicateID, setCountMismatch, badRounds, badRest, rampMisuse, moveHasNoClock
            case unknownGym, moveNotAtGym, loadNotAtGym
        }

        public var reason: Reason
        public var description: String

        public init(_ reason: Reason, _ description: String) {
            self.reason = reason
            self.description = description
        }
    }

    /// All-or-nothing for one workout: the app's own check, used on sync
    /// and by `validate-program --workout`. `fileName` (without `.json`)
    /// is checked only where there is a file.
    func validate(
        program: ProgramDefinition?,
        fileName: String? = nil,
        calendar: Calendar = .mondayFirst,
        lookup: (String) -> Exercise? = { Catalog.exercise(id: $0) },
        gyms: (String) -> Gym? = { GymStore.shared.gym(id: $0) }
    ) throws {
        func refuse(_ reason: ValidationError.Reason, _ message: String) -> ValidationError {
            ValidationError(reason, message)
        }
        guard kind == Self.kind else { throw refuse(.wrongKind, "Not a workout (kind \"\(kind)\").") }
        guard schemaVersion == Self.currentSchemaVersion else {
            throw refuse(.unsupportedSchemaVersion, "Workout schema version \(schemaVersion) is not supported.")
        }
        guard Self.isValidID(id) else {
            throw refuse(.badID, "Id \"\(id)\" may use only letters, digits, \".\", \"_\" and \"-\".")
        }
        if let fileName, fileName != id {
            throw refuse(.idDiffersFromFileName, "Id \"\(id)\" differs from the file name \"\(fileName)\".")
        }
        guard day(calendar: calendar) != nil else {
            throw refuse(.badDate, "Date \"\(date)\" is not a yyyy-MM-dd date.")
        }
        guard let program else { throw refuse(.unknownProgram, "No program is installed to check against.") }
        if changes != nil, blocks != nil {
            throw refuse(.bothChangesAndBlocks, "A workout has either changes or blocks, not both.")
        }

        var named: Gym?
        if let id = gym {
            guard let found = gyms(id) else {
                throw refuse(.unknownGym, "Gym \"\(id)\" is not one of yours.")
            }
            named = found
        }
        let target = named

        var slotIDs = Set<String>()
        var blockIDs = Set<String>()

        func exercise(_ move: String, _ place: String) throws -> Exercise {
            guard let exercise = lookup(move) else {
                throw refuse(.unknownMove, "Unknown move \"\(move)\" (\(place)).")
            }
            if let target, !target.canDo(exercise) {
                throw refuse(.moveNotAtGym, "\(exercise.name) cannot be done at \(target.name) (\(place)).")
            }
            return exercise
        }
        func checkReps(_ reps: String?, _ place: String) throws {
            guard let reps else { return }
            guard let range = try? RangeText.parse(reps), range.lowerBound > 0 else {
                throw refuse(.badReps, "Rep range \"\(reps)\" (\(place)) is not a number or a low-high range.")
            }
        }
        /// `moves` is what the place may hold: the load must fit one.
        func checkLoad(_ load: Load?, on moves: [Exercise], _ place: String) throws {
            guard let load else { return }
            guard let fieldID = load.loadFieldID else {
                throw refuse(.unknownLoadField, "Load field \"\(load.field)\" (\(place)) is not total, added, assistance, air, iron or band.")
            }
            guard load.value > 0, load.value.isFinite else {
                throw refuse(.loadNotPositive, "Load (\(place)) must be greater than zero.")
            }
            guard moves.contains(where: { $0.loadFieldIDs.contains(fieldID) }) else {
                let names = moves.map(\.name).joined(separator: ", ")
                throw refuse(.loadFieldNotOnMove, "\(names) does not log a \"\(load.field)\" load (\(place)).")
            }
            if let target {
                let possible = moves.filter { $0.loadFieldIDs.contains(fieldID) && target.canDo($0) }
                let fits = possible.contains { move in
                    guard let options = target.loadOptions(for: move, fieldID: fieldID, unit: load.unit) else { return true }
                    return options.contains { abs($0 - load.value) < 0.01 }
                }
                if !fits {
                    let names = moves.map(\.name).joined(separator: ", ")
                    throw refuse(.loadNotAtGym, "\(target.name) cannot load \(Format.compact(load.value)) \(load.unit.label) for \(names) (\(place)).")
                }
            }
        }
        func checkRounds(_ rounds: Int?, _ place: String) throws {
            guard let rounds else { return }
            guard (1...20).contains(rounds) else {
                throw refuse(.badRounds, "Rounds (\(place)) must be between 1 and 20.")
            }
        }

        func checkBetween(_ entries: [Between], _ place: String) throws {
            for between in entries {
                switch between.type {
                case "rest":
                    guard let seconds = between.seconds, seconds > 0 else {
                        throw refuse(.badRest, "A rest needs seconds above zero (\(place)).")
                    }
                case "move":
                    guard let id = between.move else { throw refuse(.missingField, "A between move needs a move (\(place)).") }
                    let move = try exercise(id, place)
                    guard move.durationSeconds != nil || move.tempo != nil else {
                        throw refuse(.moveHasNoClock, "\(move.name) has no tempo or duration of its own (\(place)).")
                    }
                default:
                    throw refuse(.unknownBlockType, "\"\(between.type)\" is not rest or move (\(place)).")
                }
            }
        }

        func checkBlock(_ block: Block) throws {
            let place = "block \"\(block.id)\""
            guard Self.isValidID(block.id) else { throw refuse(.badID, "Block id \"\(block.id)\" is not usable.") }
            guard blockIDs.insert(block.id).inserted else {
                throw refuse(.duplicateID, "Block id \"\(block.id)\" is used twice.")
            }
            switch block.type {
            case "sets":
                guard let rounds = block.rounds else { throw refuse(.missingField, "A sets block needs rounds (\(place)).") }
                try checkRounds(rounds, place)
                guard let items = block.items, !items.isEmpty else {
                    throw refuse(.missingField, "A sets block needs items (\(place)).")
                }
                for item in items {
                    let slotID = "\(block.id)-\(item.id)"
                    let itemPlace = "item \"\(item.id)\" of \(place)"
                    guard Self.isValidID(item.id) else { throw refuse(.badID, "Item id \"\(item.id)\" is not usable.") }
                    guard slotIDs.insert(slotID).inserted else {
                        throw refuse(.duplicateID, "Item id \"\(slotID)\" is used twice.")
                    }
                    let move = try exercise(item.move, itemPlace)
                    for swap in item.swaps ?? [] { _ = try exercise(swap, "swaps of \(itemPlace)") }
                    if let sets = item.sets {
                        guard item.reps == nil, item.load == nil else {
                            throw refuse(.fieldNotAllowed, "\"sets\" replaces reps and load (\(itemPlace)).")
                        }
                        guard sets.count == rounds else {
                            throw refuse(.setCountMismatch, "\(sets.count) sets for \(rounds) rounds (\(itemPlace)).")
                        }
                    }
                    for set in item.sets ?? [SetSpec(reps: item.reps, load: item.load)] {
                        try checkReps(set.reps, itemPlace)
                        try checkLoad(set.load, on: [move], itemPlace)
                        if set.reps == nil, move.durationSeconds == nil, move.tempo == nil {
                            throw refuse(.badReps, "\(move.name) needs a rep range (\(itemPlace)).")
                        }
                    }
                    if item.ramp == true {
                        guard rounds == 3, item.load == nil, item.sets?.contains(where: { $0.load != nil }) != true else {
                            throw refuse(.rampMisuse, "A ramp needs exactly three rounds and no load (\(itemPlace)).")
                        }
                    }
                }
                try checkBetween(block.between ?? [], place)
            case "move":
                guard let id = block.move else { throw refuse(.missingField, "A move block needs a move (\(place)).") }
                let move = try exercise(id, place)
                guard move.durationSeconds != nil || move.tempo != nil else {
                    throw refuse(.moveHasNoClock, "\(move.name) has no tempo or duration of its own (\(place)).")
                }
            case "rest":
                guard let seconds = block.seconds, seconds > 0 else {
                    throw refuse(.badRest, "A rest needs seconds above zero (\(place)).")
                }
            default:
                throw refuse(.unknownBlockType, "Block type \"\(block.type)\" is not sets, move or rest.")
            }
        }

        if let blocks {
            guard adjusts == nil, add == nil else {
                throw refuse(.fieldNotAllowed, "A replacement (blocks) cannot also have adjusts or add.")
            }
            guard between == nil else {
                throw refuse(.fieldNotAllowed, "A replacement puts between on its sets block, not on the workout.")
            }
            guard !blocks.isEmpty else { throw refuse(.emptyWorkout, "A workout needs at least one block.") }
            guard title?.trimmingCharacters(in: .whitespaces).isEmpty == false else {
                throw refuse(.missingField, "A replacement needs a title.")
            }
            if let category, WorkoutCategory(fileValue: category) == nil {
                throw refuse(.unknownValue, "Category \"\(category)\" is not known.")
            }
            if let style, RoundStyle(rawValue: style) == nil {
                throw refuse(.unknownValue, "Style \"\(style)\" is not stations or circuit.")
            }
            if let replaces, program.day(id: replaces) == nil {
                throw refuse(.unknownDay, "replaces: day \"\(replaces)\" is not in the program.")
            }
            try blocks.forEach(checkBlock)
            return
        }

        if between?.isEmpty == true {
            throw refuse(.missingField, "\"between\" needs at least one move or rest.")
        }
        guard changes?.isEmpty == false || add?.isEmpty == false || between != nil else {
            throw refuse(.emptyWorkout, "A workout needs changes, added blocks, between or blocks.")
        }
        guard title == nil, place == nil, category == nil, style == nil, replaces == nil else {
            throw refuse(.fieldNotAllowed, "title, place, category, style and replaces belong to a replacement.")
        }
        guard let adjusts else { throw refuse(.missingField, "An adjustment needs \"adjusts\".") }
        guard let day = program.day(id: adjusts) else {
            throw refuse(.unknownDay, "adjusts: day \"\(adjusts)\" is not in the program.")
        }
        let slots = Dictionary(day.slots.map { ($0.rotation.id, $0) }, uniquingKeysWith: { first, _ in first })
        slotIDs.formUnion(slots.keys)

        for (slotID, change) in (changes ?? [:]).sorted(by: { $0.key < $1.key }) {
            let place = "slot \"\(slotID)\""
            guard let slot = slots[slotID] else {
                throw refuse(.unknownSlot, "Slot \"\(slotID)\" is not in day \"\(adjusts)\".")
            }
            if change.remove == true {
                guard change == Change(note: change.note, remove: true) else {
                    throw refuse(.fieldNotAllowed, "A removed slot takes no other change (\(place)).")
                }
                continue
            }
            let poolMoves = slot.pool.compactMap(lookup)
            let chosen = try change.move.map { try exercise($0, place) }
            let moves = chosen.map { [$0] } ?? poolMoves
            try checkRounds(change.rounds, place)
            try checkReps(change.reps, place)
            if let sets = change.sets {
                guard change.reps == nil, change.load == nil else {
                    throw refuse(.fieldNotAllowed, "\"sets\" replaces reps and load (\(place)).")
                }
                guard !sets.isEmpty, sets.count == change.rounds ?? sets.count else {
                    throw refuse(.setCountMismatch, "\(sets.count) sets for \(change.rounds ?? 0) rounds (\(place)).")
                }
                try checkRounds(sets.count, place)
                for set in sets {
                    try checkReps(set.reps, place)
                    try checkLoad(set.load, on: moves, place)
                }
            }
            try checkLoad(change.load, on: moves, place)
            // A move counted in another unit cannot keep the program's range.
            if let chosen, chosen.durationSeconds == nil, change.reps == nil,
               change.sets?.allSatisfy({ $0.reps != nil }) != true,
               !poolMoves.contains(where: { $0.effortUnit == chosen.effortUnit && $0.durationSeconds == nil }) {
                throw refuse(.badReps, "\(chosen.name) is counted differently from the program's move; send reps (\(place)).")
            }
            if change.ramp == true {
                let counts = change.sets.map { [$0.count] }
                    ?? change.rounds.map { [$0] }
                    ?? Self.roundCounts(of: slot, in: program)
                guard counts.allSatisfy({ $0 == 3 }), change.load == nil,
                      change.sets?.contains(where: { $0.load != nil }) != true else {
                    throw refuse(.rampMisuse, "A ramp needs exactly three rounds and no load (\(place)).")
                }
            }
        }
        try (add ?? []).forEach(checkBlock)
        if let between {
            try checkBetween(between, "between")
            guard let main = Self.mainRounds(of: day) else {
                throw refuse(.fieldNotAllowed, "Day \"\(adjusts)\" has no rounds that repeat, so there is no place for \"between\".")
            }
            let roundsLeft = main.slotIDs.map { slotID -> Int in
                let change = changes?[slotID]
                return change?.remove == true ? 0 : change?.sets?.count ?? change?.rounds ?? main.count
            }.max() ?? main.count
            guard roundsLeft > 1 else {
                throw refuse(.badRounds, "This file leaves the main block fewer than two rounds, so \"between\" would never run.")
            }
        }
    }

    /// The block an adjustment's `between` is for: the day's first that
    /// repeats. Straight sets have none.
    private static func mainRounds(of day: DayPlan) -> (count: Int, slotIDs: [String])? {
        guard day.ordering != .slotMajor else { return nil }
        for case .rounds(let group) in day.items where group.count > 1 {
            let slotIDs = group.items.compactMap { item -> String? in
                if case .slot(let slot) = item { slot.rotation.id } else { nil }
            }
            return (group.count, slotIDs)
        }
        return nil
    }

    /// Every round count the program's own schemes give a slot, over its
    /// waves and variants.
    private static func roundCounts(of slot: PlanSlot, in program: ProgramDefinition) -> Set<Int> {
        var counts = Set<Int>()
        for wave in 1...max(program.periodization.wavesPerCycle, 1) {
            for variant in slot.rotation.variants {
                let scheme = slot.rotation.scheme(forWave: wave, variantID: variant)
                counts.insert(scheme.restPauseFirstSet != nil ? 1 : scheme.setShapes?.count ?? scheme.rounds)
            }
        }
        return counts
    }
}

extension Exercise {
    /// Every load field the move can log, including ones that belong to a
    /// progression option.
    var loadFieldIDs: Set<String> {
        Set(load.map(\.id) + progressionOptions.compactMap { $0.load?.id })
    }
}
