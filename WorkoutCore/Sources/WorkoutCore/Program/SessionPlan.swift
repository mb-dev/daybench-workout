import Foundation

/// What a planned item is FOR — the role drives rendering and logging
/// treatment, replacing the sentinel/flag inference (`.superset` markers,
/// `isRestPeriodStretch`, extra generated rows) the session pipeline used
/// to reverse-engineer structure from.
public enum PlanRole: String, Codable, Sendable {
    /// A working set/drill pass.
    case work
    /// A strength day's between-round limbering stretch — rest content.
    case restStretch
    /// A plain between-round rest.
    case rest
}

/// How a plan's numbered rounds run: `.stations` — every item in the
/// round is live at once, confirmed in any order (a strength giant set);
/// `.circuit` — items walk one at a time in order (a mobility circuit, a
/// ride).
public enum RoundStyle: String, Codable, Sendable, CaseIterable {
    case stations
    case circuit
}

/// How a day's work items are ordered: `.roundMajor` — round 1 visits
/// every station before round 2 (a giant set); `.slotMajor` — all of one
/// exercise's sets run back-to-back with rests, then the next exercise
/// (traditional straight sets).
public enum PlanOrdering: String, Codable, Sendable, CaseIterable {
    case roundMajor
    case slotMajor
}

/// What an item asks of the athlete.
public enum Prescription: Codable, Sendable, Equatable {
    /// Effort in a range, in the exercise's own unit ("4-6 reps",
    /// "30-40 sec"), with the scheme's optional authoring note.
    case effort(reps: ClosedRange<Int>, note: String?)
    /// One rest-pause EVENT: a first set to failure inside `firstSet`,
    /// then two 20-30 s mini-sets to failure at the same load — the
    /// logged effort is the TOTAL. Load progresses only when the first
    /// mini-set tops its range; otherwise the total is the logbook.
    case restPause(firstSet: ClosedRange<Int>, total: ClosedRange<Int>, note: String?)
    /// The exercise runs its own tempo sequence.
    case tempo
    /// A fixed-duration exercise. Duration, target ranges, and logged
    /// metrics live on the exercise.
    case timed
    case rest(seconds: Int)

    public var isRestPause: Bool {
        if case .restPause = self { return true }
        return false
    }

    /// Whether this item logs a plain effort entry (station-style pills
    /// + confirm) — effort and rest-pause both do.
    public var isLoggedEffortShaped: Bool {
        switch self {
        case .effort, .restPause: return true
        case .tempo, .timed, .rest: return false
        }
    }
}

/// One resolved, dated occurrence of one thing to do — the atom every
/// session surface walks. Authored round groups use continuous 1-based
/// numbers; top-level items outside a round group use `round == 0`.
public struct PlannedItem: Identifiable, Codable, Sendable, Equatable {
    public internal(set) var id: String
    public internal(set) var round: Int
    public internal(set) var role: PlanRole
    /// The rotation slot this item came from ("mon-a1") — swap/override
    /// identity. `nil` for rests and fixed exercise items.
    public internal(set) var slotID: String?
    public internal(set) var exerciseID: String?
    /// Cached display name so a plan snapshot stays renderable if the
    /// catalog no longer knows the ID.
    public internal(set) var exerciseName: String?
    /// Technique metadata that does not split the exercise's history.
    public internal(set) var grip: ExerciseGrip?
    public internal(set) var prescription: Prescription
    /// Exercise IDs this item can swap to (its slot's pool).
    public internal(set) var swapPool: [String]
    /// A `setRange` occurrence beyond its prescribed minimum — declining
    /// is neutral, never a skip.
    public internal(set) var optional: Bool
    /// Test week swaps an assisted station's load fields for one
    /// exposure; `nil` means the exercise's own fields.
    public internal(set) var loadOverride: [ExerciseLoadInput]?
    /// Full-text replacement for the derived scheme guidance (test-week
    /// prompts); `nil` means derive from the prescription.
    public internal(set) var guidanceOverride: String?
    /// A backoff set's load as a fraction of the slot's computed working
    /// target (~0.72 for a quad backoff); `nil` means full load.
    public internal(set) var loadFactor: Double?
    /// The coach's fixed weight: the target exactly as sent, ahead of the
    /// logbook. Never history. Gone once the exercise changes.
    public internal(set) var prescribedLoad: WeekPlan.SuggestedLoad?
    /// Which set of its exercise this is, where `round` does not say (a
    /// later block, or a round the coach added). Progression reads
    /// `progressionSet`.
    public internal(set) var setNumber: Int?
    /// Set on an item the coach changed in the program's session: what the
    /// program had.
    public internal(set) var coachChanged: String?
    public var progressionSet: Int { setNumber ?? round }
    /// Optional raw storage keeps plan snapshots from before progression
    /// gates decodable. Nil is the historical `.topSet` behavior.
    private var progressionGateRaw: ProgressionGate?
    private var progressionSetCountRaw: Int?

    public var progressionGate: ProgressionGate {
        progressionGateRaw ?? .topSet
    }

    public var progressionSetCount: Int {
        max(progressionSetCountRaw ?? 1, 1)
    }

    public init(
        id: String,
        round: Int,
        role: PlanRole,
        slotID: String? = nil,
        exerciseID: String? = nil,
        exerciseName: String? = nil,
        grip: ExerciseGrip? = nil,
        prescription: Prescription,
        swapPool: [String] = [],
        optional: Bool = false,
        loadOverride: [ExerciseLoadInput]? = nil,
        guidanceOverride: String? = nil,
        loadFactor: Double? = nil,
        progressionGate: ProgressionGate = .topSet,
        progressionSetCount: Int = 1,
        prescribedLoad: WeekPlan.SuggestedLoad? = nil,
        setNumber: Int? = nil,
        coachChanged: String? = nil
    ) {
        self.id = id
        self.round = round
        self.role = role
        self.slotID = slotID
        self.exerciseID = exerciseID
        self.exerciseName = exerciseName
        self.grip = grip
        self.prescription = prescription
        self.swapPool = swapPool
        self.optional = optional
        self.loadOverride = loadOverride
        self.guidanceOverride = guidanceOverride
        self.loadFactor = loadFactor
        self.progressionGateRaw = progressionGate == .topSet ? nil : progressionGate
        self.progressionSetCountRaw = progressionGate == .topSet ? nil : max(progressionSetCount, 1)
        self.prescribedLoad = prescribedLoad
        self.setNumber = setNumber
        self.coachChanged = coachChanged
    }

    mutating func setProgression(gate: ProgressionGate, setCount: Int) {
        progressionGateRaw = gate == .topSet ? nil : gate
        progressionSetCountRaw = gate == .topSet ? nil : max(setCount, 1)
    }
}

/// THE resolved session: one dated day's flat, ordered item list — what
/// the engine walks, what a session snapshot stores, what every surface
/// renders. Codable and self-describing (IDs plus cached names), so it
/// doubles as the crash-restore and history snapshot.
public struct SessionPlan: Identifiable, Codable, Sendable, Equatable {
    public static let primaryPurpose = DayPlan.primaryPurpose

    public let dayID: String
    /// The day's own name, without the wave stamp ("Squat Day · Zone A+B").
    public let dayName: String
    public let category: WorkoutCategory
    /// Stored as optional raw data so old session snapshots decode as
    /// primary. Non-primary purposes are display/grouping metadata.
    private var purposeRaw: String?
    public let wave: Int
    public let isTestWeek: Bool
    public let roundStyle: RoundStyle
    /// Stored as an optional raw string so plans snapshotted before the
    /// field existed (session history, crash restore) decode cleanly —
    /// absent means `.roundMajor`, the only ordering that existed then.
    private var orderingRaw: String?
    /// Cycle shape for display ("wave 2/4") — stored only when not the
    /// classic 4, so old snapshots decode.
    private var wavesPerCycleRaw: Int?
    public var items: [PlannedItem]
    /// Display-only session guidance (the rest-stretch prescription line).
    public var notes: String?
    /// The program this day was resolved from. `dayID` alone is not an
    /// identity: two programs may both have a "monday". Absent on plans
    /// snapshotted before the field existed and on plans built directly
    /// from a `DayPlan` outside `ProgramLibrary`.
    public var programID: String?
    /// Content hash of that program's file when the plan was resolved.
    public var programContentVersion: String?
    /// The gym this session runs at, when one is set up. A finished session
    /// keeps it in its plan snapshot.
    public var gymID: String?
    /// The program file's own edition ("1.1") when the plan was resolved —
    /// readable, unlike the content hash.
    public var programVersion: String?
    /// Set when this session is a planned date substitute: the scheduled
    /// day it stands in for ("wednesday"). `dayID` stays the day actually
    /// run. A logged session carrying this counts as that day in the visit
    /// order and the week; a plan that merely has it set proves nothing.
    public var standsInForDayID: String?
    /// The replaced day's own name, cached so a snapshot reads without the
    /// program ("Bonus C · Zone C").
    public var standsInForDayName: String?
    /// The weekly plan that set this occurrence's exercises and rep
    /// ranges, when one applied.
    public var weekPlanID: String?
    /// The coach's notes for this occurrence, from that week's plan and
    /// its workout.
    public var coachNotes: CoachNotes?
    /// The coach workout this plan came from, adjusted or replaced, and the
    /// hash of the content it was built from.
    public var workoutID: String?
    public var workoutHash: String?
    /// Why the coach changed this date, and where (display text).
    public var why: String?
    public var place: String?
    /// What the athlete should know about the coach's changes (a removed
    /// move, a change that no longer fits the program).
    public var coachNotices: [String]?

    /// A coach workout that stands in for the program's session: it has no
    /// wave, and only its own swaps.
    public var isCoachReplacement: Bool {
        workoutID.map { dayID == CoachWorkout.dayIDPrefix + $0 } ?? false
    }

    /// The program's scheme for an item's slot under another exercise, or
    /// `nil` where the coach's own range must stay: a replacement, or an
    /// item the coach changed.
    public func authoredScheme(for item: PlannedItem, exerciseID: String, day: DayPlan?) -> RepScheme? {
        guard !isCoachReplacement, item.coachChanged == nil, let slotID = item.slotID else { return nil }
        return day?.scheme(forSlotID: slotID, wave: wave, variantID: exerciseID)
    }
    public var id: String { dayID }

    /// The name a session is stored under ("Squat Day · Zone A+B · Wave 2").
    /// Screens show `dayName`, or `displayName(ofStored:)` for a stored one.
    public var name: String { isCoachReplacement ? dayName : "\(dayName) · Wave \(wave)" }

    /// A stored workout name without the position it was logged at.
    public static func displayName(ofStored name: String) -> String {
        guard let suffix = name.range(of: #" · Wave \d+$"#, options: .regularExpression) else { return name }
        return String(name[..<suffix.lowerBound])
    }

    /// "Squat Day" — the day's own title without zone/wave metadata.
    public var dayTitle: String {
        dayName.components(separatedBy: " · ").first ?? dayName
    }

    /// "Bonus C" — the title of the day this session stands in for, if it
    /// is a planned date substitute.
    public var standsInForTitle: String? {
        standsInForDayName.map { $0.components(separatedBy: " · ").first ?? $0 }
    }

    /// "Zone A+B" — the segments after the title, if any.
    public var dayMeta: String? {
        let parts = dayName.components(separatedBy: " · ").dropFirst()
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    /// Whether the configure screen has anything to offer for this day —
    /// any giant-set STATION with more than one pool exercise (circuit
    /// drills rotate on the program's own clock; they are not picker
    /// content).
    public var hasConfigurableChoices: Bool {
        stationLineup.contains { $0.swapPool.count > 1 }
    }

    /// The distinct exercise lineup, in first-appearance order — station
    /// names for a strength day, drills for a circuit, exercises for a ride.
    public var lineupNames: [String] {
        var seen = Set<String>()
        return items.compactMap { item in
            switch item.prescription {
            case .effort, .tempo, .restPause, .timed:
                guard item.role == .work, let id = item.exerciseID, seen.insert(id).inserted else { return nil }
                return item.exerciseName ?? id
            case .rest:
                return nil
            }
        }
    }

    /// The recovery preference: plain timed rests instead of the
    /// between-round limbering stretch, for a day the athlete wants
    /// zero extra positions.
    public func replacingRestStretchesWithRest(seconds: Int) -> SessionPlan {
        var items: [PlannedItem] = []
        // Whether the last item kept is a rest that was a stretch.
        var lastWasStretch = false
        for item in self.items {
            let isStretch = item.role == .restStretch
            let replaced = isStretch
                ? PlannedItem(id: item.id, round: item.round, role: .rest, prescription: .rest(seconds: seconds))
                : item
            // A coach's list can hold a rest beside a stretch; the two
            // become one rest, the longer.
            if case .rest(let next) = replaced.prescription, case .rest(let held) = items.last?.prescription,
               isStretch || lastWasStretch {
                if next > held { items[items.count - 1] = replaced }
                lastWasStretch = lastWasStretch || isStretch
                continue
            }
            items.append(replaced)
            lastWasStretch = isStretch
        }
        var plan = self
        plan.items = items
        return plan
    }

    /// No session: what resolves while the program has not arrived.
    public static var none: SessionPlan {
        SessionPlan(
            dayID: "", dayName: "", category: .strength, wave: 1, isTestWeek: false,
            roundStyle: .stations, items: []
        )
    }

    public init(
        dayID: String,
        dayName: String,
        category: WorkoutCategory,
        purpose: String = Self.primaryPurpose,
        wave: Int,
        isTestWeek: Bool,
        roundStyle: RoundStyle,
        ordering: PlanOrdering = .roundMajor,
        wavesPerCycle: Int = PeriodizationStructure.classic.wavesPerCycle,
        items: [PlannedItem],
        notes: String? = nil
    ) {
        self.dayID = dayID
        self.dayName = dayName
        self.category = category
        self.purposeRaw = purpose == Self.primaryPurpose ? nil : purpose
        self.wave = wave
        self.isTestWeek = isTestWeek
        self.roundStyle = roundStyle
        self.orderingRaw = ordering == .roundMajor ? nil : ordering.rawValue
        self.wavesPerCycleRaw = wavesPerCycle == PeriodizationStructure.classic.wavesPerCycle ? nil : wavesPerCycle
        self.items = items
        self.notes = notes
    }

    public var ordering: PlanOrdering {
        get { orderingRaw.flatMap(PlanOrdering.init(rawValue:)) ?? .roundMajor }
        set { orderingRaw = newValue == .roundMajor ? nil : newValue.rawValue }
    }

    public var wavesPerCycle: Int {
        wavesPerCycleRaw ?? PeriodizationStructure.classic.wavesPerCycle
    }

    public var purpose: String {
        get { purposeRaw ?? Self.primaryPurpose }
        set { purposeRaw = newValue == Self.primaryPurpose ? nil : newValue }
    }

    public var isPrimaryPurpose: Bool {
        purpose == Self.primaryPurpose
    }

    /// Distinct work-round numbers, ascending.
    public var workRounds: [Int] {
        Array(Set(items.filter { $0.role == .work && $0.round > 0 }.map(\.round))).sorted()
    }

    /// The highest numbered round in the plan — the "Round N of M" total.
    public var totalRounds: Int {
        items.map(\.round).max() ?? 0
    }

    /// The derived guidance text for an item ("4 sets of 4–6 · note"),
    /// honoring a test-week override.
    public func guidanceText(for item: PlannedItem, displayUnit: WeightUnit = .current) -> String? {
        if let override = item.guidanceOverride {
            return WeightUnit.localizedAuthoredText(override, displayUnit: displayUnit)
        }
        if case .restPause(let firstSet, let total, let note) = item.prescription {
            var text = "\(RangeText.display(total)) in total, with short rests · first set \(RangeText.display(firstSet))"
            if let note { text += " · \(note)" }
            return WeightUnit.localizedAuthoredText(text, displayUnit: displayUnit)
        }
        guard case .effort(let reps, let note) = item.prescription, let slotID = item.slotID else { return nil }
        let roundsForSlot = items.filter { $0.role == .work && $0.slotID == slotID }.count
        let text = RepScheme(rounds: roundsForSlot, reps: reps, note: note)
            .repGuidanceText(unit: item.exerciseID.flatMap(Catalog.exercise(id:))?.effortUnit ?? .reps)
        return WeightUnit.localizedAuthoredText(text, displayUnit: displayUnit)
    }

    /// The slot's target in plain words ("3 sets of 8–12 reps", "2 sets
    /// of 30–40 sec"): rounds and range from this plan, the unit from the
    /// exercise. The one place a rep range is read from; exercises carry
    /// none of their own.
    public func targetText(for item: PlannedItem, unit: ExerciseEffortUnit) -> String? {
        guard case .effort(let reps, _) = item.prescription, let slotID = item.slotID else { return nil }
        let rounds = items.filter { $0.role == .work && $0.slotID == slotID }.count
        return "\(rounds) set\(rounds == 1 ? "" : "s") of \(RangeText.display(reps)) \(unit.displaySuffix)"
    }
}

public extension SessionPlan {
    /// Rebuilds an item's prescription when its slot changes exercise.
    /// This is essential for mixed-unit pools: changing a 30–40 second
    /// carry to a Pallof press must also change the target to 10–15 reps.
    func replacingExercise(
        for item: PlannedItem,
        with exercise: Exercise,
        scheme: RepScheme?,
        loadOverride: [ExerciseLoadInput]? = nil,
        guidanceOverride: String? = nil
    ) -> PlannedItem {
        var prescription = item.prescription
        var loadFactor = item.loadFactor

        if let scheme {
            let workItems = items.filter { $0.role == .work && $0.slotID == item.slotID }
            let setIndex = (workItems.firstIndex { $0.id == item.id } ?? 0) + 1
            let shape: SetShape
            if let setShapes = scheme.setShapes, setShapes.indices.contains(setIndex - 1) {
                shape = setShapes[setIndex - 1]
            } else {
                shape = SetShape(reps: scheme.reps, note: scheme.note)
            }

            if exercise.durationSeconds != nil {
                prescription = .timed
                loadFactor = nil
            } else if roundStyle == .circuit {
                prescription = .tempo
                loadFactor = shape.loadFactor
            } else if let firstSet = scheme.restPauseFirstSet {
                prescription = .restPause(firstSet: firstSet, total: scheme.reps, note: scheme.note)
                loadFactor = nil
            } else {
                prescription = .effort(reps: shape.reps, note: shape.note ?? scheme.note)
                loadFactor = shape.loadFactor
            }
        }

        var copy = item
        copy.exerciseID = exercise.id
        copy.exerciseName = exercise.name
        copy.grip = exercise.id == item.exerciseID ? item.grip : nil
        copy.prescription = prescription
        copy.loadOverride = loadOverride
        copy.guidanceOverride = guidanceOverride
        copy.loadFactor = loadFactor
        // A fixed weight was written for one move.
        if exercise.id != item.exerciseID { copy.prescribedLoad = nil }
        copy.setProgression(
            gate: scheme?.progressionGate ?? item.progressionGate,
            setCount: scheme.map { $0.setShapes?.count ?? $0.rounds } ?? item.progressionSetCount
        )
        return copy
    }

    /// Applies one dated occurrence override on top of the recurring
    /// program's resolution. Runtime identity is exclusively the stable
    /// slot ID; unavailable selections are skipped silently.
    func applying(
        _ occurrence: WorkoutOccurrenceOverride,
        day: DayPlan? = nil,
        lookup: (String) -> Exercise? = { Catalog.exercise(id: $0) }
    ) -> SessionPlan {
        guard !occurrence.isEmpty else { return self }
        var result = self
        if let gymID = occurrence.gymID { result.gymID = gymID }
        for (slotID, slotOverride) in occurrence.slotOverrides {
            guard result.stationLineup.contains(where: { $0.slotID == slotID }) else { continue }
            if let exerciseID = slotOverride.exerciseID, let chosen = lookup(exerciseID) {
                let planBeforeReplacement = result
                result.items = result.items.map { item in
                    guard item.slotID == slotID, item.swapPool.contains(exerciseID) else { return item }
                    return planBeforeReplacement.replacingExercise(
                        for: item,
                        with: chosen,
                        scheme: planBeforeReplacement.authoredScheme(for: item, exerciseID: exerciseID, day: day),
                        loadOverride: item.loadOverride,
                        guidanceOverride: item.guidanceOverride
                    )
                }
            }
            if let prescription = slotOverride.prescription {
                result.items = result.items.map { item in
                    guard item.slotID == slotID else { return item }
                    var copy = item
                    copy.prescription = prescription
                    return copy
                }
            }
        }
        if let seconds = occurrence.regularRestSeconds {
            result = result.replacingRestStretchesWithRest(seconds: seconds)
        }
        return result
    }
}

public extension SessionPlan {
    /// HealthKit workout classification for the cardio portion of this
    /// concrete plan. The plan snapshot carries stable IDs and names, so
    /// this remains correct even if catalog content changes later.
    var cardioActivityKind: CardioActivityKind {
        let terms: [String] = items.compactMap { item -> String? in
            guard item.prescription == .timed else { return nil }
            return [item.exerciseID, item.exerciseName].compactMap { $0 }.joined(separator: " ").lowercased()
        }
        if terms.contains(where: { $0.contains("run") }) { return .running }
        if terms.contains(where: { $0.contains("stair") || $0.contains("stepmill") }) { return .stairClimbing }
        if terms.contains(where: { $0.contains("ride") || $0.contains("bike") || $0.contains("cycle") }) { return .cycling }
        return category == .cardio ? .other : .other
    }

    /// What to call a cardio day in "Start Walk" and "20 min walk", or `nil`
    /// where its exercises do not say.
    var cardioNoun: String? {
        switch cardioActivityKind {
        case .running: "run"
        case .stairClimbing: "climb"
        case .cycling: "ride"
        case .other:
            timedExerciseIDs.lazy.compactMap { Catalog.exercise(id: $0)?.pattern }.compactMap {
                ["Bike": "ride", "Walk": "walk"][$0]
            }.first
        }
    }

    /// The day's slot lineup: one item per station slot, in first-
    /// appearance order. A day with several round blocks (a main circuit
    /// then an accessory circuit) contributes every block's slots, not
    /// just the first block's.
    var stationLineup: [PlannedItem] {
        guard roundStyle == .stations else { return [] }
        var seen = Set<String>()
        return items.filter { item in
            guard item.role == .work, let slotID = item.slotID else { return false }
            return seen.insert(slotID).inserted
        }
    }

    /// Distinct fixed-duration exercise IDs, plan order.
    var timedExerciseIDs: [String] {
        var seen = Set<String>()
        return items.compactMap { item in
            guard item.prescription == .timed, let id = item.exerciseID, seen.insert(id).inserted else { return nil }
            return id
        }
    }

    /// Distinct circuit drills (a mobility day's roster), plan order.
    var circuitDrillIDs: [String] {
        guard roundStyle == .circuit else { return [] }
        var seen = Set<String>()
        return items.compactMap { item in
            guard item.role == .work, let id = item.exerciseID, seen.insert(id).inserted else { return nil }
            return id
        }
    }

    /// The between-round limbering stretch's exercise ID, if the day has
    /// one.
    var restStretchID: String? {
        items.first { $0.role == .restStretch }?.exerciseID
    }

    /// Rewrites one slot's pick everywhere it appears — the configure
    /// picker's select action. Ignores an exercise the slot doesn't
    /// offer.
    func selecting(
        exerciseID: String,
        forSlot slotID: String,
        day: DayPlan? = nil,
        lookup: (String) -> Exercise? = { Catalog.exercise(id: $0) }
    ) -> SessionPlan {
        guard let chosen = lookup(exerciseID) else { return self }
        var plan = self
        let sourcePlan = self
        plan.items = plan.items.map { item in
            guard item.slotID == slotID, item.swapPool.contains(exerciseID) else { return item }
            let scheme = sourcePlan.authoredScheme(for: item, exerciseID: exerciseID, day: day)
            guard ExerciseReplacementCompatibility.canReplacePlannedItem(
                item,
                from: item.exerciseID.flatMap(lookup),
                to: chosen,
                hasAuthoredScheme: scheme != nil
            ) else { return item }
            return sourcePlan.replacingExercise(
                for: item,
                with: chosen,
                scheme: scheme,
                loadOverride: item.loadOverride,
                guidanceOverride: item.guidanceOverride
            )
        }
        return plan
    }

    /// The station slots whose pick cannot be done at `gym`.
    func slotsNotPossible(
        at gym: Gym,
        lookup: (String) -> Exercise? = { Catalog.exercise(id: $0) }
    ) -> [PlannedItem] {
        stationLineup.filter { item in
            item.exerciseID.flatMap(lookup).map { !gym.canDo($0) } ?? false
        }
    }

    /// The plan run at `gym`. Where the gym limits the session (it cannot
    /// do some option of some slot), every slot takes the first option it
    /// can do, pool order being the program's preference; a gym that limits
    /// nothing keeps the program's picks. A slot with no possible option
    /// stays as it is.
    func adapted(
        to gym: Gym,
        day: DayPlan? = nil,
        lookup: (String) -> Exercise? = { Catalog.exercise(id: $0) }
    ) -> SessionPlan {
        var plan = self
        plan.gymID = gym.isStandard ? nil : gym.id
        guard stationLineup.contains(where: { !$0.swapPool.compactMap(lookup).allSatisfy(gym.canDo) }) else { return plan }
        for item in stationLineup {
            guard let slotID = item.slotID,
                  let choice = item.swapPool.compactMap(lookup).first(where: gym.canDo) else { continue }
            plan = plan.selecting(exerciseID: choice.id, forSlot: slotID, day: day, lookup: lookup)
        }
        return plan
    }
}
