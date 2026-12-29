import Foundation

/// The program file format — one JSON file per program: schedule,
/// narrative, and the seven-or-fewer day definitions with their rotating
/// exercise items. Decodes into the existing `DayPlan`/`PlanSlot`/`SlotRotation`
/// runtime types; encodes back out for the generator and equivalence
/// tests. Progression stays in the app engine — files carry parameters,
/// never expressions.
public struct ProgramFile: Codable, Equatable, Sendable {
    public var schemaVersion: Int
    public var kind: String
    public var id: String
    /// Dotted-number edition of this file ("1.1"); `nil` is "1". See
    /// `DefinitionVersion`.
    public var version: String?
    public var name: String
    public var subtitle: String?
    public var schedule: ScheduleDTO
    public var periodization: PeriodizationDTO?
    public var narrative: NarrativeDTO?
    public var trackedRotations: [TrackedRotationDTO]?
    public var days: [DayFileDTO]

    public static let expectedKind = "program"
    public static let supportedSchemaVersion = 1

    enum CodingKeys: String, CodingKey {
        case schemaVersion = "schema_version"
        case kind, id, version, name, subtitle
        case schedule, periodization, narrative, trackedRotations, days
    }

    public init(
        id: String,
        version: String? = nil,
        name: String,
        subtitle: String? = nil,
        schedule: ScheduleDTO,
        periodization: PeriodizationDTO? = nil,
        narrative: NarrativeDTO? = nil,
        trackedRotations: [TrackedRotationDTO]? = nil,
        days: [DayFileDTO]
    ) {
        self.schemaVersion = Self.supportedSchemaVersion
        self.kind = Self.expectedKind
        self.id = id
        self.version = version
        self.name = name
        self.subtitle = subtitle
        self.schedule = schedule
        self.periodization = periodization
        self.narrative = narrative
        self.trackedRotations = trackedRotations
        self.days = days
    }
}

/// A weekday's assignment: one day ID, or a list the calendar cycles
/// through week by week ("monday": ["torso", "legs"] alternates A/B
/// Mondays). Encodes back as a bare string when there's one entry.
public struct WeekdayAssignment: Codable, Equatable, Sendable {
    public var dayIDs: [String]

    public init(_ dayIDs: [String]) {
        self.dayIDs = dayIDs
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if let single = try? container.decode(String.self) {
            self.dayIDs = [single]
        } else {
            self.dayIDs = try container.decode([String].self)
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        if dayIDs.count == 1 {
            try container.encode(dayIDs[0])
        } else {
            try container.encode(dayIDs)
        }
    }
}

/// The weekly goal: `days` maps lowercase English weekday names to a day
/// ID (or week-cycled list of them) and must cover all seven. It drives
/// planned and upcoming views; it is never evidence that a day happened.
///
/// `visitOrder`, when present, says which strength day the app OFFERS on
/// a visit, by what has been performed this week rather than by weekday
/// (see `VisitOrder`). The weekday map stays the plan either way.
///
/// `dateOverrides`, when present, plans a different session for single
/// calendar dates (see `DateOverrideDTO`). Like the weekday map it is a
/// plan, never evidence.
public struct ScheduleDTO: Codable, Equatable, Sendable {
    public struct VisitOrderDTO: Codable, Equatable, Sendable {
        public var priority: String
        public var bonus: [String]

        public init(priority: String, bonus: [String]) {
            self.priority = priority
            self.bonus = bonus
        }
    }

    public var days: [String: WeekdayAssignment]
    public var visitOrder: VisitOrderDTO?
    /// Keyed by the athlete's local calendar date, "2026-11-11".
    public var dateOverrides: [String: DateOverrideDTO]?

    public init(
        days: [String: String],
        visitOrder: VisitOrderDTO? = nil,
        dateOverrides: [String: DateOverrideDTO]? = nil
    ) {
        self.days = days.mapValues { WeekdayAssignment([$0]) }
        self.visitOrder = visitOrder
        self.dateOverrides = dateOverrides
    }

    public init(
        assignments: [String: [String]],
        visitOrder: VisitOrderDTO? = nil,
        dateOverrides: [String: DateOverrideDTO]? = nil
    ) {
        self.days = assignments.mapValues(WeekdayAssignment.init)
        self.visitOrder = visitOrder
        self.dateOverrides = dateOverrides
    }

    public static let weekdayNames = [
        "sunday", "monday", "tuesday", "wednesday", "thursday", "friday", "saturday",
    ]

    public static func weekdayIndex(for name: String) -> Int? {
        weekdayNames.firstIndex(of: name).map { $0 + 1 }
    }

    public static func weekdayName(for index: Int) -> String? {
        guard weekdayNames.indices.contains(index - 1) else { return nil }
        return weekdayNames[index - 1]
    }

    /// `Calendar.weekday` (1 = Sunday … 7 = Saturday) → week-cycled day
    /// IDs.
    public func weekdayMap() throws -> [Int: [String]] {
        var map: [Int: [String]] = [:]
        for (name, assignment) in days {
            guard let index = Self.weekdayIndex(for: name) else {
                throw ContentValidationError.unknownValue(field: "schedule.days", value: name, context: "schedule")
            }
            guard !assignment.dayIDs.isEmpty else {
                throw ContentValidationError.unknownValue(field: "schedule.days", value: "[]", context: name)
            }
            map[index] = assignment.dayIDs
        }
        return map
    }
}

/// One date's planned substitute: the program offers `day` on that date
/// instead of the weekly goal, as a stand-in for `replaces`. `day` is an
/// ordinary entry of the program's `days` that is NOT on the weekly
/// schedule or in the visit order (the way `break-hold` is off-schedule);
/// `replaces` is the scheduled day it counts as once the session is
/// logged. Nothing here says the date was trained.
public struct DateOverrideDTO: Codable, Equatable, Sendable {
    public var day: String
    public var replaces: String

    public init(day: String, replaces: String) {
        self.day = day
        self.replaces = replaces
    }
}

/// A validated date override on the runtime program.
public struct DateOverride: Equatable, Sendable {
    public let dayID: String
    public let replacesDayID: String

    public init(dayID: String, replacesDayID: String) {
        self.dayID = dayID
        self.replacesDayID = replacesDayID
    }

    /// Whether `key` is a real calendar date written "yyyy-MM-dd".
    /// Pure calendar arithmetic: the key names a day on the athlete's own
    /// wall calendar, so no time zone is involved.
    public static func isValidDateKey(_ key: String) -> Bool {
        let parts = key.split(separator: "-", omittingEmptySubsequences: false)
        guard parts.count == 3, parts[0].count == 4, parts[1].count == 2, parts[2].count == 2,
              parts.allSatisfy({ $0.allSatisfy { $0.isASCII && $0.isNumber } }),
              let year = Int(parts[0]), let month = Int(parts[1]), let day = Int(parts[2])
        else { return false }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC") ?? .gmt
        guard let date = calendar.date(from: DateComponents(year: year, month: month, day: day)) else { return false }
        let check = calendar.dateComponents([.year, .month, .day], from: date)
        return check.year == year && check.month == month && check.day == day
    }
}

/// The cycle shape; absent means the classic 3-week-wave / 12-week
/// macrocycle.
public struct PeriodizationDTO: Codable, Equatable, Sendable {
    public var weeksPerWave: Int
    public var wavesPerCycle: Int
    public var pivotWeeks: Int?
    public var deloadWeeks: [Int]?
    public var testWeeks: [Int]?

    public init(weeksPerWave: Int, wavesPerCycle: Int, pivotWeeks: Int? = nil, deloadWeeks: [Int]? = nil, testWeeks: [Int]? = nil) {
        self.weeksPerWave = weeksPerWave
        self.wavesPerCycle = wavesPerCycle
        self.pivotWeeks = pivotWeeks
        self.deloadWeeks = deloadWeeks
        self.testWeeks = testWeeks
    }

    public init(structure: PeriodizationStructure) {
        self.weeksPerWave = structure.weeksPerWave
        self.wavesPerCycle = structure.wavesPerCycle
        self.pivotWeeks = structure.pivotWeeks == 0 ? nil : structure.pivotWeeks
        self.deloadWeeks = structure.deloadWeeks.isEmpty ? nil : structure.deloadWeeks
        self.testWeeks = structure.testWeeks.isEmpty ? nil : structure.testWeeks
    }

    public func structure() -> PeriodizationStructure {
        PeriodizationStructure(
            weeksPerWave: weeksPerWave,
            wavesPerCycle: wavesPerCycle,
            pivotWeeks: pivotWeeks ?? 0,
            deloadWeeks: deloadWeeks ?? [],
            testWeeks: testWeeks ?? []
        )
    }
}

public struct NarrativeDTO: Codable, Equatable, Sendable {
    public var progression: ProgressionDTO?
    public var pillars: [PillarDTO]?

    public init(progression: ProgressionDTO? = nil, pillars: [PillarDTO]? = nil) {
        self.progression = progression
        self.pillars = pillars
    }
}

public struct ProgressionDTO: Codable, Equatable, Sendable {
    public var name: String
    public var summary: String
    public var rules: [String]

    public init(name: String, summary: String, rules: [String]) {
        self.name = name
        self.summary = summary
        self.rules = rules
    }
}

public struct PillarDTO: Codable, Equatable, Sendable {
    public var category: String
    public var name: String
    public var weeklyTarget: String
    public var focus: String
    public var dayIds: [String]

    public init(category: String, name: String, weeklyTarget: String, focus: String, dayIds: [String]) {
        self.category = category
        self.name = name
        self.weeklyTarget = weeklyTarget
        self.focus = focus
        self.dayIds = dayIds
    }
}

public struct TrackedRotationDTO: Codable, Equatable, Sendable {
    public var label: String
    public var dayId: String
    public var slotId: String

    public init(label: String, dayId: String, slotId: String) {
        self.label = label
        self.dayId = dayId
        self.slotId = slotId
    }
}

public struct DayFileDTO: Codable, Equatable, Sendable {
    public var id: String
    public var name: String
    public var category: String
    public var purpose: String?
    public var weekdays: [String]?
    public var roundStyle: String
    public var ordering: String?
    public var items: [DayItemDTO]?
    public var restSeconds: Int?
    /// The id of the gym this day is written for.
    public var gym: String?
}

public struct DayItemDTO: Codable, Equatable, Sendable {
    public var type: String?
    public var id: String?
    public var role: String?
    public var exerciseId: String?
    public var note: String?
    public var seconds: Int?
    public var count: Int?
    public var items: [DayItemDTO]?
    public var betweenRounds: [DayItemDTO]?
    public var betweenRoundsCadence: String?
    public var variants: [ProgramVariantDTO]?
    /// Swap pool; defaults to `variants`.
    public var pool: [String]?
    /// `"wave"` (default) or `"exposure"` — whether variants advance per
    /// wave or per scheduled occurrence of the day.
    public var rotates: String?
    public var cadenceWaves: Int?
    public var scheme: SchemeDTO?
    /// Keys are wave numbers as strings ("3") — JSON objects key by
    /// string.
    public var schemeByWave: [String: SchemeDTO]?
    public var schemeByVariant: [String: SchemeDTO]?
    public var deloadVariants: [String: String]?
}

public struct ProgramVariantDTO: Codable, Equatable, Sendable {
    public var exerciseId: String
    public var grip: String?

    public init(exerciseId: String, grip: String? = nil) {
        self.exerciseId = exerciseId
        self.grip = grip
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if let id = try? container.decode(String.self) {
            self.init(exerciseId: id)
        } else {
            let value = try container.decode(ObjectValue.self)
            self.init(exerciseId: value.exerciseId, grip: value.grip)
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        if grip == nil {
            try container.encode(exerciseId)
        } else {
            try container.encode(ObjectValue(exerciseId: exerciseId, grip: grip))
        }
    }

    private struct ObjectValue: Codable {
        var exerciseId: String
        var grip: String?
    }
}

public struct SchemeDTO: Codable, Equatable, Sendable {
    public var rounds: Int?
    public var reps: String
    public var note: String?
    /// Rest-pause: the FIRST mini-set's range; `reps` is then the TOTAL
    /// range and the slot runs one rest-pause event.
    public var restPause: String?
    /// Explicit per-set shapes (top set + backoff); overrides `rounds`.
    public var sets: [SetShapeDTO]?
    /// Omitted means the backward-compatible ramped top-set gate.
    public var progressionGate: String?

    public init(rounds: Int? = nil, reps: String, note: String? = nil, restPause: String? = nil, sets: [SetShapeDTO]? = nil, progressionGate: String? = nil) {
        self.rounds = rounds
        self.reps = reps
        self.note = note
        self.restPause = restPause
        self.sets = sets
        self.progressionGate = progressionGate
    }
}

public struct SetShapeDTO: Codable, Equatable, Sendable {
    public var reps: String
    public var loadFactor: Double?
    public var note: String?

    public init(reps: String, loadFactor: Double? = nil, note: String? = nil) {
        self.reps = reps
        self.loadFactor = loadFactor
        self.note = note
    }
}

// MARK: - DTO ⇄ runtime mapping

public extension DayItemDTO {
    init(slot: PlanSlot) {
        self.type = "slot"
        self.id = slot.rotation.id
        self.role = slot.rotation.role
        self.exerciseId = nil
        self.note = nil
        self.seconds = nil
        self.count = nil
        self.items = nil
        self.betweenRounds = nil
        self.betweenRoundsCadence = nil
        self.variants = slot.rotation.variants.indices.map { index in
            ProgramVariantDTO(
                exerciseId: slot.rotation.variants[index],
                grip: slot.rotation.variantGrips.indices.contains(index)
                    ? slot.rotation.variantGrips[index]?.rawValue
                    : nil
            )
        }
        self.pool = slot.pool == slot.rotation.variants ? nil : slot.pool
        self.rotates = slot.rotation.heldUntilPlanned ? "planner" : (slot.rotation.rotatesPerScheduledOccurrence ? "exposure" : nil)
        self.cadenceWaves = slot.rotation.cadenceWaves == 1 ? nil : slot.rotation.cadenceWaves
        self.scheme = SchemeDTO(scheme: slot.rotation.scheme)
        self.schemeByWave = slot.rotation.schemeByWave.isEmpty
            ? nil
            : Dictionary(uniqueKeysWithValues: slot.rotation.schemeByWave.map { ("\($0.key)", SchemeDTO(scheme: $0.value)) })
        self.schemeByVariant = slot.rotation.schemeByVariant.isEmpty
            ? nil
            : slot.rotation.schemeByVariant.mapValues(SchemeDTO.init(scheme:))
        self.deloadVariants = slot.deloadVariantByExerciseID.isEmpty ? nil : slot.deloadVariantByExerciseID
    }

    init(exercise: PlanExercise) {
        self.type = "exercise"
        self.id = exercise.id == exercise.exerciseID ? nil : exercise.id
        self.role = nil
        self.exerciseId = exercise.exerciseID
        self.note = exercise.note
        self.seconds = nil
        self.count = nil
        self.items = nil
        self.betweenRounds = nil
        self.betweenRoundsCadence = nil
        self.variants = nil
        self.pool = nil
        self.rotates = nil
        self.cadenceWaves = nil
        self.scheme = nil
        self.schemeByWave = nil
        self.schemeByVariant = nil
        self.deloadVariants = nil
    }

    init(rest: PlanRest) {
        self.type = "rest"
        self.id = nil
        self.role = nil
        self.exerciseId = nil
        self.note = nil
        self.seconds = rest.seconds
        self.count = nil
        self.items = nil
        self.betweenRounds = nil
        self.betweenRoundsCadence = nil
        self.variants = nil
        self.pool = nil
        self.rotates = nil
        self.cadenceWaves = nil
        self.scheme = nil
        self.schemeByWave = nil
        self.schemeByVariant = nil
        self.deloadVariants = nil
    }

    init(rounds: PlanRoundGroup) {
        self.type = "rounds"
        self.id = rounds.id == "rounds" ? nil : rounds.id
        self.role = nil
        self.exerciseId = nil
        self.note = nil
        self.seconds = nil
        self.count = rounds.count
        self.items = rounds.items.map(DayItemDTO.init(item:))
        self.betweenRounds = rounds.betweenRounds.isEmpty ? nil : rounds.betweenRounds.map(DayItemDTO.init(item:))
        self.betweenRoundsCadence = rounds.betweenRoundsCadence == .all ? nil : rounds.betweenRoundsCadence.rawValue
        self.variants = nil
        self.pool = nil
        self.rotates = nil
        self.cadenceWaves = nil
        self.scheme = nil
        self.schemeByWave = nil
        self.schemeByVariant = nil
        self.deloadVariants = nil
    }

    init(item: DayPlanItem) {
        switch item {
        case .slot(let slot):
            self.init(slot: slot)
        case .exercise(let exercise):
            self.init(exercise: exercise)
        case .rest(let rest):
            self.init(rest: rest)
        case .rounds(let rounds):
            self.init(rounds: rounds)
        }
    }

    func planItem(context: String, defaultRounds: Int? = nil) throws -> DayPlanItem {
        let kind = type ?? inferredType
        switch kind {
        case "rounds":
            guard let count, count >= 1 else {
                throw ContentValidationError.unknownValue(field: "count", value: "\(count ?? 0)", context: context)
            }
            let groupID = id ?? "rounds"
            let cadence: BetweenRoundsCadence
            if let betweenRoundsCadence {
                guard let parsed = BetweenRoundsCadence(rawValue: betweenRoundsCadence) else {
                    throw ContentValidationError.unknownValue(
                        field: "betweenRoundsCadence",
                        value: betweenRoundsCadence,
                        context: "\(context).\(groupID)"
                    )
                }
                cadence = parsed
            } else {
                cadence = .all
            }
            return .rounds(PlanRoundGroup(
                id: groupID,
                count: count,
                items: try (items ?? []).map { try $0.planItem(context: "\(context).\(groupID)", defaultRounds: count) },
                betweenRounds: try (betweenRounds ?? []).map { try $0.planItem(context: "\(context).\(groupID).betweenRounds", defaultRounds: nil) },
                betweenRoundsCadence: cadence
            ))
        case "exercise":
            guard let exerciseId else {
                throw ContentValidationError.unknownValue(field: "exerciseId", value: "nil", context: context)
            }
            return .exercise(PlanExercise(id: id, exerciseID: exerciseId, note: note))
        case "rest":
            guard let seconds, seconds >= 0 else {
                throw ContentValidationError.unknownValue(field: "seconds", value: "\(seconds ?? -1)", context: context)
            }
            return .rest(PlanRest(seconds: seconds))
        case "slot":
            return try .slot(planSlot(context: context, defaultRounds: defaultRounds))
        default:
            throw ContentValidationError.unknownValue(field: "type", value: kind ?? "nil", context: context)
        }
    }

    private var inferredType: String? {
        if count != nil || items != nil || betweenRounds != nil || betweenRoundsCadence != nil { return "rounds" }
        if seconds != nil { return "rest" }
        if exerciseId != nil { return "exercise" }
        if variants != nil || scheme != nil { return "slot" }
        return nil
    }

    private func planSlot(context: String, defaultRounds: Int?) throws -> PlanSlot {
        guard let id, let role, let variants, let scheme else {
            throw ContentValidationError.unknownValue(field: "items", value: "missing slot fields", context: context)
        }
        var byWave: [Int: RepScheme] = [:]
        for (waveText, scheme) in schemeByWave ?? [:] {
            guard let wave = Int(waveText) else {
                throw ContentValidationError.unknownValue(field: "schemeByWave", value: waveText, context: "\(context).\(id)")
            }
            byWave[wave] = try scheme.repScheme(defaultRounds: defaultRounds)
        }
        var byVariant: [String: RepScheme] = [:]
        for (exerciseID, scheme) in schemeByVariant ?? [:] {
            byVariant[exerciseID] = try scheme.repScheme(defaultRounds: defaultRounds)
        }
        let rotatesPerScheduledOccurrence: Bool
        switch rotates {
        case nil, "wave": rotatesPerScheduledOccurrence = false
        case "exposure": rotatesPerScheduledOccurrence = true
        case "planner": rotatesPerScheduledOccurrence = false
        default:
            throw ContentValidationError.unknownValue(field: "rotates", value: rotates ?? "", context: "\(context).\(id)")
        }
        return PlanSlot(
            rotation: SlotRotation(
                id: id,
                role: role,
                variants: variants.map(\.exerciseId),
                variantGrips: try variants.map { variant in
                    guard let raw = variant.grip else { return nil }
                    guard let grip = ExerciseGrip(rawValue: raw) else {
                        throw ContentValidationError.unknownValue(field: "grip", value: raw, context: "\(context).\(id)")
                    }
                    return grip
                },
                cadenceWaves: cadenceWaves ?? 1,
                rotatesPerScheduledOccurrence: rotatesPerScheduledOccurrence,
                heldUntilPlanned: rotates == "planner",
                scheme: try scheme.repScheme(defaultRounds: defaultRounds),
                schemeByWave: byWave,
                schemeByVariant: byVariant
            ),
            pool: pool ?? stableUnique(variants.map(\.exerciseId)),
            deloadVariantByExerciseID: deloadVariants ?? [:]
        )
    }

    private func stableUnique(_ values: [String]) -> [String] {
        var seen = Set<String>()
        return values.filter { seen.insert($0).inserted }
    }
}

public extension SchemeDTO {
    init(scheme: RepScheme) {
        self.rounds = scheme.rounds
        self.reps = RangeText.text(scheme.reps)
        self.note = scheme.note
        self.restPause = scheme.restPauseFirstSet.map(RangeText.text)
        self.sets = scheme.setShapes?.map { SetShapeDTO(reps: RangeText.text($0.reps), loadFactor: $0.loadFactor, note: $0.note) }
        self.progressionGate = scheme.progressionGate == .topSet ? nil : scheme.progressionGate.rawValue
    }

    func repScheme(defaultRounds: Int? = nil) throws -> RepScheme {
        guard let rounds = rounds ?? defaultRounds else {
            throw ContentValidationError.unknownValue(field: "rounds", value: "nil", context: "scheme")
        }
        let gate: ProgressionGate
        if let progressionGate {
            guard let parsed = ProgressionGate(rawValue: progressionGate) else {
                throw ContentValidationError.unknownValue(field: "progressionGate", value: progressionGate, context: "scheme")
            }
            gate = parsed
        } else {
            gate = .topSet
        }
        return RepScheme(
            rounds: rounds,
            reps: try RangeText.parse(reps),
            note: note,
            restPauseFirstSet: try restPause.map(RangeText.parse),
            setShapes: try sets?.map { SetShape(reps: try RangeText.parse($0.reps), loadFactor: $0.loadFactor, note: $0.note) },
            progressionGate: gate
        )
    }
}

public extension DayFileDTO {
    init(day: DayPlan) {
        self.id = day.id
        self.name = day.name
        self.category = day.category.fileValue
        self.purpose = day.purpose == DayPlan.primaryPurpose ? nil : day.purpose
        self.weekdays = day.availableWeekdays?.compactMap(ScheduleDTO.weekdayName(for:))
        self.roundStyle = day.roundStyle.rawValue
        self.ordering = day.ordering == .roundMajor ? nil : day.ordering.rawValue
        self.items = day.items.isEmpty ? nil : day.items.map(DayItemDTO.init(item:))
        self.restSeconds = day.ordering == .slotMajor ? day.restBetweenRoundsSeconds : nil
        self.gym = day.gymID
    }

    func dayPlan() throws -> DayPlan {
        guard let workoutCategory = WorkoutCategory(fileValue: category) else {
            throw ContentValidationError.unknownValue(field: "category", value: category, context: id)
        }
        guard let style = RoundStyle(rawValue: roundStyle) else {
            throw ContentValidationError.unknownValue(field: "roundStyle", value: roundStyle, context: id)
        }
        let planOrdering: PlanOrdering
        if let ordering {
            guard let parsed = PlanOrdering(rawValue: ordering) else {
                throw ContentValidationError.unknownValue(field: "ordering", value: ordering, context: id)
            }
            planOrdering = parsed
        } else {
            planOrdering = .roundMajor
        }
        return DayPlan(
            id: id,
            name: name,
            category: workoutCategory,
            purpose: purpose ?? DayPlan.primaryPurpose,
            availableWeekdays: try weekdays.map { names in
                try names.map { name in
                    guard let index = ScheduleDTO.weekdayIndex(for: name) else {
                        throw ContentValidationError.unknownValue(field: "weekdays", value: name, context: id)
                    }
                    return index
                }
            },
            roundStyle: style,
            ordering: planOrdering,
            items: try (items ?? []).map { try $0.planItem(context: id) },
            restBetweenRoundsSeconds: restSeconds,
            restStretchID: nil,
            restStretchNote: nil,
            gymID: gym
        )
    }
}

// MARK: - The decoded runtime shape

/// A whole decoded program — what the registry hands to
/// `ProgramLibrary`.
public struct ProgramDefinition: Identifiable, Sendable, Equatable {
    public var id: String
    /// The file's own edition ("1" when it declares none).
    public var version: DefinitionVersion
    public var name: String
    public var subtitle: String?
    /// `Calendar.weekday` (1 = Sunday … 7 = Saturday) → week-cycled day
    /// IDs (a one-element list is a fixed assignment).
    public var weekdayDayIDs: [Int: [String]]
    /// Present when the program offers its strength days by visit order.
    public var visitOrder: VisitOrder?
    /// Planned one-date substitutes, keyed "yyyy-MM-dd" on the athlete's
    /// own calendar.
    public var dateOverrides: [String: DateOverride]
    /// The cycle this program runs on. A file that gives none keeps the
    /// classic twelve weeks when its content depends on them, and is
    /// `steady` when nothing in it ever changes (`hasCycle`).
    public var periodization: PeriodizationStructure
    /// Whether the program has a length and changes of its own: it gives
    /// its cycle, or it has rotations, easier-week moves or test-week
    /// measurements that follow the classic one.
    public let hasCycle: Bool
    public var days: [DayPlan]
    public var progression: ProgressionDTO?
    public var pillars: [PillarDTO]
    public var trackedRotations: [TrackedRotationDTO]
    /// Hash of the program file's own bytes, set at import. Stamped on
    /// every session so history records exactly which definition it ran.
    public var contentHash: String?

    public init(file: ProgramFile) throws {
        self.id = file.id
        self.version = try DefinitionVersion.declared(file.version, context: "program \(file.id)")
        self.name = file.name
        self.subtitle = file.subtitle
        self.weekdayDayIDs = try file.schedule.weekdayMap()
        self.visitOrder = file.schedule.visitOrder.map {
            VisitOrder(priorityDayID: $0.priority, bonusDayIDs: $0.bonus)
        }
        self.dateOverrides = try (file.schedule.dateOverrides ?? [:]).reduce(into: [:]) { result, entry in
            guard DateOverride.isValidDateKey(entry.key) else {
                throw ContentValidationError.unknownValue(
                    field: "schedule.dateOverrides",
                    value: entry.key,
                    context: "program \(file.id): date must be a real calendar date written yyyy-MM-dd"
                )
            }
            result[entry.key] = DateOverride(dayID: entry.value.day, replacesDayID: entry.value.replaces)
        }
        let days = try file.days.map { try $0.dayPlan() }
        self.days = days
        let followsClassic = !(file.trackedRotations ?? []).isEmpty || days.contains(where: \.changesWithTheCycle)
        self.hasCycle = file.periodization != nil || followsClassic
        self.periodization = file.periodization?.structure() ?? (followsClassic ? .classic : .steady)
        self.progression = file.narrative?.progression
        self.pillars = file.narrative?.pillars ?? []
        self.trackedRotations = file.trackedRotations ?? []
    }

    public func day(id dayID: String) -> DayPlan? {
        days.first { $0.id == dayID }
    }

    /// The visit-order offer for a visit on a weekday whose goal is
    /// `scheduled`; `nil` unless `scheduled` is one of the visit-order days
    /// (a mobility day or the ride has no offer to make). Only sessions
    /// stamped with this program count as visits.
    ///
    /// On a date with a planned substitute (`dateOverrides`) the offer is
    /// the substitute alone: an override is the plan for that date, not a
    /// choice. It exists even when `scheduled` is not a visit-order day.
    public func visitOffer(
        scheduled: DayPlan,
        ledger: ExposureLedger,
        asOf date: Date,
        calendar: Calendar = .mondayFirst
    ) -> VisitOffer? {
        let isStrengthVisit: (SessionPlan) -> Bool = { plan in
            plan.category == .strength && plan.purpose == SessionPlan.primaryPurpose
        }
        let regular = visitOrder.flatMap { visitOrder -> VisitOffer? in
            guard ([visitOrder.priorityDayID] + visitOrder.bonusDayIDs).contains(scheduled.id) else { return nil }
            return visitOrder.offer(ledger: ledger, asOf: date, programID: id, isStrength: isStrengthVisit)
        }
        guard let override = dateOverride(on: date, calendar: calendar) else { return regular }
        return VisitOffer.substituting(
            dayID: override.dayID,
            replacing: override.replacesDayID,
            performedThisWeek: ledger.performedSessions(inWeekOf: date, programID: id, where: isStrengthVisit)
        )
    }

    /// The day to offer when `scheduled` is the weekday's goal: the
    /// visit-order pick if `scheduled` is one of the visit-order days (or
    /// the date's planned substitute), otherwise `scheduled` itself.
    public func offeredDay(
        scheduled: DayPlan,
        ledger: ExposureLedger,
        asOf date: Date,
        calendar: Calendar = .mondayFirst
    ) -> DayPlan {
        visitOffer(scheduled: scheduled, ledger: ledger, asOf: date, calendar: calendar)
            .flatMap { day(id: $0.offeredDayID) } ?? scheduled
    }

    /// The substitute planned for `date`'s calendar day on the athlete's
    /// own `calendar`, if any. A plan only: nothing is inferred from it.
    public func dateOverride(on date: Date, calendar: Calendar = .mondayFirst) -> DateOverride? {
        dateOverrides[WorkoutOccurrenceOverrideStore.dateKey(for: date, calendar: calendar)]
    }

    /// The catalog assigned to this program, derived from authored
    /// references rather than from every installed content pack.
    public var referencedExerciseIDs: Set<String> {
        days.reduce(into: Set<String>()) { result, day in
            result.formUnion(day.referencedExerciseIDs)
        }
    }

    /// The day scheduled for `weekday` on the `weekIndex`-th week since
    /// the program anchor — a multi-entry assignment cycles week by week.
    public func day(forWeekday weekday: Int, weekIndex: Int = 0) -> DayPlan? {
        guard let ids = weekdayDayIDs[weekday], !ids.isEmpty else { return nil }
        return day(id: ids[((weekIndex % ids.count) + ids.count) % ids.count])
    }

    /// Every scheduled occurrence of `dayID` advances exposure-rotating
    /// slots — the count of occurrences STRICTLY BEFORE the given week
    /// and weekday, walked from the anchor. Date-pure, like wave math.
    public func scheduledOccurrenceIndex(ofDay dayID: String, beforeWeek weekIndex: Int, weekday: Int) -> Int {
        guard weekIndex >= 0 else { return 0 }
        let optionalDay = day(id: dayID).flatMap { day in
            day.purpose == DayPlan.primaryPurpose ? nil : day
        }
        var count = 0
        for week in 0...weekIndex {
            for day in 1...7 {
                if week == weekIndex, day >= weekday { break }
                if let optionalDay {
                    if optionalDay.availableWeekdays?.contains(day) ?? true {
                        count += 1
                    }
                } else if let ids = weekdayDayIDs[day], !ids.isEmpty,
                          ids[((week % ids.count) + ids.count) % ids.count] == dayID {
                    count += 1
                }
            }
        }
        return count
    }
}
