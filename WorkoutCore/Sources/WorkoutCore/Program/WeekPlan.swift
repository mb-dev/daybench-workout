import Foundation
#if canImport(Observation)
import Observation
#endif

/// One week's plan, written by the weekly planner: for each day it names,
/// which exercise and rep range each slot uses that week.
///
/// A week plan is an overlay on the year plan, never a second program. It
/// can pick an exercise the slot's own pool already allows and a rep
/// range, leave coach notes (for the week, a day or one slot), and mark
/// dates of the week as days off; everything else — session structure, set counts, rest, loads —
/// stays with the program file and the target engine. It is applied after
/// the program's own resolution and before the athlete's dated override,
/// so a pick made on the configure screen still wins for that one day.
public struct WeekPlan: Codable, Equatable, Sendable, Identifiable {
    public static let kind = "week-plan"
    public static let currentSchemaVersion = 1

    /// A starting load the coach suggests for one slot. It is shown only
    /// when the app has no target of its own (a first exposure, or a lift
    /// away long enough that the layoff rule stops prescribing). The app's
    /// own target always wins, and a suggestion is never an input to
    /// progression: only logged sets are.
    public struct SuggestedLoad: Codable, Equatable, Sendable {
        /// The exercise pack spelling: "total", "added", "assistance",
        /// "air", "iron" or "band".
        public var field: String
        public var value: Double
        public var unit: WeightUnit

        public init(field: String, value: Double, unit: WeightUnit) {
            self.field = field
            self.value = value
            self.unit = unit
        }

        public var loadFieldID: String? {
            switch field {
            case "total", "added": LoggedSetField.totalLoadID
            case "iron": LoggedSetField.ironLoadID
            case "air": LoggedSetField.airLoadID
            case "band": LoggedSetField.bandLoadID
            case "assistance": LoggedSetField.assistanceLoadID
            default: nil
            }
        }
    }

    public struct SlotAssignment: Codable, Equatable, Sendable {
        /// Must be in the slot's pool. `nil` keeps the program's pick.
        public var exerciseID: String?
        /// Rep range text ("8-10", "5"). `nil` keeps the program's range.
        public var reps: String?
        /// The coach's note for this exercise this week ("start lighter
        /// than last time"). Shown next to the program's own cue, never
        /// in place of it.
        public var note: String?
        /// The coach's suggested starting load. Like a note it belongs to
        /// its own week and may be revised after the week begins.
        public var load: SuggestedLoad?

        public init(exerciseID: String? = nil, reps: String? = nil, note: String? = nil, load: SuggestedLoad? = nil) {
            self.exerciseID = exerciseID
            self.reps = reps
            self.note = note
            self.load = load
        }
    }

    public struct DayAssignment: Codable, Equatable, Sendable {
        public var slots: [String: SlotAssignment]
        /// Publishes this day as the loop's checkpoint (planner rule 15):
        /// the day resolves the way a test week does.
        public var checkpoint: Bool?
        /// The coach's note for the whole session this week.
        public var note: String?

        public init(slots: [String: SlotAssignment] = [:], checkpoint: Bool? = nil, note: String? = nil) {
            self.slots = slots
            self.checkpoint = checkpoint
            self.note = note
        }

        /// Decodes a day that carries only a note (no `slots` key).
        public init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            slots = try container.decodeIfPresent([String: SlotAssignment].self, forKey: .slots) ?? [:]
            checkpoint = try container.decodeIfPresent(Bool.self, forKey: .checkpoint)
            note = try container.decodeIfPresent(String.self, forKey: .note)
        }
    }

    public var kind: String
    public var schemaVersion: Int
    public var programID: String
    /// The Monday the plan starts on, `yyyy-MM-dd`.
    public var weekStart: String
    /// The planner's weekly note, shown on the Program tab.
    public var note: String?
    public var days: [String: DayAssignment]
    /// Dates of this week the athlete cannot train, `yyyy-MM-dd` to the
    /// reason in a word or two ("Flying"). A day off is a plan, not a
    /// record: it hides that date's offer and nothing else. Counters,
    /// history and the visit order read the log as always.
    public var daysOff: [String: String]?
    /// Sessions moved between dates of this week: `yyyy-MM-dd` to the
    /// program day that date offers instead of its weekday's own
    /// ("2026-12-17": "friday"). Like a day off it is a plan, not a
    /// record, belongs to this week only and may be revised after the
    /// week begins.
    public var schedule: [String: String]?

    public var id: String { "\(programID)/\(weekStart)" }

    public init(
        programID: String,
        weekStart: String,
        note: String? = nil,
        days: [String: DayAssignment],
        daysOff: [String: String]? = nil,
        schedule: [String: String]? = nil
    ) {
        self.kind = Self.kind
        self.schemaVersion = Self.currentSchemaVersion
        self.programID = programID
        self.weekStart = weekStart
        self.note = note
        self.days = days
        self.daysOff = daysOff
        self.schedule = schedule
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        kind = try container.decode(String.self, forKey: .kind)
        schemaVersion = try container.decode(Int.self, forKey: .schemaVersion)
        programID = try container.decode(String.self, forKey: .programID)
        weekStart = try container.decode(String.self, forKey: .weekStart)
        note = try container.decodeIfPresent(String.self, forKey: .note)
        days = try container.decodeIfPresent([String: DayAssignment].self, forKey: .days) ?? [:]
        daysOff = try container.decodeIfPresent([String: String].self, forKey: .daysOff)
        schedule = try container.decodeIfPresent([String: String].self, forKey: .schedule)
    }

    /// The reason `date` is a day off under this plan, or `nil`.
    public func dayOffReason(on date: Date, calendar: Calendar = .mondayFirst) -> String? {
        guard let daysOff else { return nil }
        let formatter = Self.dayFormatter.copy() as! DateFormatter
        formatter.timeZone = calendar.timeZone
        return daysOff[formatter.string(from: date)]
    }

    /// The same plan with every note and day off removed: what must not
    /// change once the week has begun.
    var picksOnly: WeekPlan {
        var copy = self
        copy.note = nil
        copy.daysOff = nil
        copy.schedule = nil
        copy.days = days.compactMapValues { day in
            let slots = day.slots.compactMapValues { slot -> SlotAssignment? in
                slot.exerciseID == nil && slot.reps == nil
                    ? nil
                    : SlotAssignment(exerciseID: slot.exerciseID, reps: slot.reps)
            }
            return slots.isEmpty && day.checkpoint == nil ? nil : DayAssignment(slots: slots, checkpoint: day.checkpoint)
        }
        return copy
    }

    // MARK: - Dates

    static let dayFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }()

    /// `yyyy-MM-dd` of the Monday starting the week that contains `date`.
    public static func weekStartText(containing date: Date, calendar: Calendar = .mondayFirst) -> String {
        let formatter = dayFormatter.copy() as! DateFormatter
        formatter.timeZone = calendar.timeZone
        return formatter.string(from: date.mondayWeekStart(using: calendar))
    }

    public func weekStartDate(calendar: Calendar = .mondayFirst) -> Date? {
        let formatter = Self.dayFormatter.copy() as! DateFormatter
        formatter.timeZone = calendar.timeZone
        return formatter.date(from: weekStart)
    }

    // MARK: - Validation

    public enum ValidationError: Error, Equatable, CustomStringConvertible {
        case wrongKind(String)
        case unsupportedSchemaVersion(Int)
        case unknownProgram(String)
        case weekStartNotAMonday(String)
        case unknownDay(String)
        case unknownSlot(day: String, slot: String)
        case exerciseNotInSlotPool(day: String, slot: String, exercise: String)
        case unknownExercise(day: String, slot: String, exercise: String)
        case malformedReps(day: String, slot: String, reps: String)
        case unknownLoadField(day: String, slot: String, field: String)
        case loadNotPositive(day: String, slot: String)
        case loadFieldNotOnExercise(day: String, slot: String, field: String)
        case dayOffOutsideWeek(String)
        case scheduleDateOutsideWeek(String)
        case scheduleDayNotInWeeklySchedule(date: String, day: String)

        public var description: String {
            switch self {
            case .wrongKind(let kind): "Not a week plan (kind \"\(kind)\")."
            case .unsupportedSchemaVersion(let version): "Week plan schema version \(version) is not supported."
            case .unknownProgram(let id): "Week plan is for program \"\(id)\", which is not installed."
            case .weekStartNotAMonday(let text): "weekStart \"\(text)\" is not a Monday in yyyy-MM-dd form."
            case .unknownDay(let day): "Day \"\(day)\" is not in the program."
            case .unknownSlot(let day, let slot): "Slot \"\(slot)\" is not in day \"\(day)\"."
            case .exerciseNotInSlotPool(let day, let slot, let exercise):
                "Exercise \"\(exercise)\" is not in the pool of slot \"\(slot)\" on day \"\(day)\"."
            case .unknownExercise(let day, let slot, let exercise):
                "Exercise \"\(exercise)\" (slot \"\(slot)\", day \"\(day)\") is not in the installed packs."
            case .malformedReps(let day, let slot, let reps):
                "Rep range \"\(reps)\" (slot \"\(slot)\", day \"\(day)\") is not a number or a low-high range."
            case .unknownLoadField(let day, let slot, let field):
                "Load field \"\(field)\" (slot \"\(slot)\", day \"\(day)\") is not total, added, assistance, air, iron or band."
            case .loadNotPositive(let day, let slot):
                "Suggested load (slot \"\(slot)\", day \"\(day)\") must be greater than zero."
            case .loadFieldNotOnExercise(let day, let slot, let field):
                "Load field \"\(field)\" does not belong to the exercise in slot \"\(slot)\" on day \"\(day)\"."
            case .dayOffOutsideWeek(let date):
                "Day off \"\(date)\" is not a yyyy-MM-dd date inside the plan's week."
            case .scheduleDateOutsideWeek(let date):
                "Schedule date \"\(date)\" is not a yyyy-MM-dd date inside the plan's week."
            case .scheduleDayNotInWeeklySchedule(let date, let day):
                "Schedule \"\(date)\": \"\(day)\" is not one of the program's weekly days."
            }
        }
    }

    /// All-or-nothing, like content import: the first problem rejects the
    /// whole plan, so a half-applicable plan can never reach a workout.
    public func validate(
        against program: ProgramDefinition?,
        calendar: Calendar = .mondayFirst,
        lookup: (String) -> Exercise? = { Catalog.exercise(id: $0) }
    ) throws {
        guard kind == Self.kind else { throw ValidationError.wrongKind(kind) }
        guard schemaVersion == Self.currentSchemaVersion else {
            throw ValidationError.unsupportedSchemaVersion(schemaVersion)
        }
        guard let program, program.id == programID else { throw ValidationError.unknownProgram(programID) }
        guard let start = weekStartDate(calendar: calendar),
              Self.weekStartText(containing: start, calendar: calendar) == weekStart
        else { throw ValidationError.weekStartNotAMonday(weekStart) }

        let formatter = Self.dayFormatter.copy() as! DateFormatter
        formatter.timeZone = calendar.timeZone
        for dateText in (daysOff ?? [:]).keys.sorted() {
            guard let date = formatter.date(from: dateText),
                  formatter.string(from: date) == dateText,
                  Self.weekStartText(containing: date, calendar: calendar) == weekStart
            else { throw ValidationError.dayOffOutsideWeek(dateText) }
        }

        let weeklyDayIDs = Set(program.weekdayDayIDs.values.flatMap { $0 })
        for (dateText, dayID) in (schedule ?? [:]).sorted(by: { $0.key < $1.key }) {
            guard let date = formatter.date(from: dateText),
                  formatter.string(from: date) == dateText,
                  Self.weekStartText(containing: date, calendar: calendar) == weekStart
            else { throw ValidationError.scheduleDateOutsideWeek(dateText) }
            guard weeklyDayIDs.contains(dayID), program.day(id: dayID) != nil else {
                throw ValidationError.scheduleDayNotInWeeklySchedule(date: dateText, day: dayID)
            }
        }

        for (dayID, assignment) in days.sorted(by: { $0.key < $1.key }) {
            guard let day = program.day(id: dayID) else { throw ValidationError.unknownDay(dayID) }
            for (slotID, slotAssignment) in assignment.slots.sorted(by: { $0.key < $1.key }) {
                guard let slot = day.slots.first(where: { $0.rotation.id == slotID }) else {
                    throw ValidationError.unknownSlot(day: dayID, slot: slotID)
                }
                if let exerciseID = slotAssignment.exerciseID {
                    guard slot.pool.contains(exerciseID) else {
                        throw ValidationError.exerciseNotInSlotPool(day: dayID, slot: slotID, exercise: exerciseID)
                    }
                    guard lookup(exerciseID) != nil else {
                        throw ValidationError.unknownExercise(day: dayID, slot: slotID, exercise: exerciseID)
                    }
                }
                if let reps = slotAssignment.reps, (try? RangeText.parse(reps)) == nil {
                    throw ValidationError.malformedReps(day: dayID, slot: slotID, reps: reps)
                }
                if let load = slotAssignment.load {
                    guard let fieldID = load.loadFieldID else {
                        throw ValidationError.unknownLoadField(day: dayID, slot: slotID, field: load.field)
                    }
                    guard load.value > 0, load.value.isFinite else {
                        throw ValidationError.loadNotPositive(day: dayID, slot: slotID)
                    }
                    // The named exercise, or any the slot can hold when the
                    // plan leaves the pick alone.
                    let candidates = slotAssignment.exerciseID.map { [$0] } ?? slot.pool
                    guard candidates.contains(where: { lookup($0)?.load.contains { $0.id == fieldID } == true }) else {
                        throw ValidationError.loadFieldNotOnExercise(day: dayID, slot: slotID, field: load.field)
                    }
                }
            }
        }
    }

    // MARK: - Application

    /// The planner's picks for `dayID` in the shape the existing
    /// occurrence-override machinery applies. Exercise first, then range:
    /// the range replaces whatever the chosen exercise's scheme said.
    func slotOverrides(forDay dayID: String) -> [String: SlotAssignment] {
        days[dayID]?.slots ?? [:]
    }

    public func isCheckpoint(dayID: String) -> Bool {
        days[dayID]?.checkpoint ?? false
    }
}

/// What the coach wrote for one session of one week: a line for the week,
/// one for the day, and one per slot. Carried on the resolved plan, so a
/// session keeps the notes it started with.
public struct CoachNotes: Codable, Equatable, Sendable {
    /// A suggested load tied to the exercise the slot held when the plan
    /// was applied, so a swap made afterwards never inherits it.
    public struct SlotLoad: Codable, Equatable, Sendable {
        public var exerciseID: String
        public var load: WeekPlan.SuggestedLoad

        public init(exerciseID: String, load: WeekPlan.SuggestedLoad) {
            self.exerciseID = exerciseID
            self.load = load
        }
    }

    public var week: String?
    public var day: String?
    /// Slot ID to note.
    public var slots: [String: String]
    /// Slot ID to the coach's suggested load. Optional so sessions saved
    /// before the field existed still decode.
    public var loads: [String: SlotLoad]?

    public init(
        week: String? = nil,
        day: String? = nil,
        slots: [String: String] = [:],
        loads: [String: SlotLoad]? = nil
    ) {
        self.week = week
        self.day = day
        self.slots = slots
        self.loads = loads?.isEmpty == true ? nil : loads
    }

    var nilIfEmpty: CoachNotes? {
        week == nil && day == nil && slots.isEmpty && loads == nil ? nil : self
    }
}

extension SessionPlan {
    /// The coach's note for `item` this week, if any.
    public func coachNote(for item: PlannedItem) -> String? {
        item.slotID.flatMap { coachNotes?.slots[$0] }
    }

    /// The coach's suggested load for `item`, if the slot still holds the
    /// exercise it was written for.
    public func coachLoad(for item: PlannedItem) -> WeekPlan.SuggestedLoad? {
        guard item.role == .work, let slotID = item.slotID,
              let suggestion = coachNotes?.loads?[slotID],
              suggestion.exerciseID == item.exerciseID else { return nil }
        return suggestion.load
    }

    /// Applies a week plan's picks for this plan's day. Slots the plan
    /// does not name, and picks that no longer fit the resolved day (an
    /// exercise the pool lost in a content update), are left as resolved.
    ///
    /// Picks carry forward to a later week that has no plan of its own;
    /// notes do not (`includingNotes`), since a note is about one week.
    func applying(
        _ weekPlan: WeekPlan,
        day: DayPlan?,
        includingNotes: Bool = true,
        lookup: (String) -> Exercise? = { Catalog.exercise(id: $0) }
    ) -> SessionPlan {
        var result = self
        let assignments = weekPlan.slotOverrides(forDay: dayID)
        if !assignments.isEmpty {
            let exerciseOverride = WorkoutOccurrenceOverride(slotOverrides: assignments.compactMapValues { assignment in
                assignment.exerciseID.map { WorkoutSlotOccurrenceOverride(exerciseID: $0) }
            })
            result = result.applying(exerciseOverride, day: day, lookup: lookup)
            result.items = result.items.map { item in
                guard let slotID = item.slotID, let assignment = assignments[slotID], item.role == .work else {
                    return item
                }
                return item.replacingRepRange(assignment.reps.flatMap { try? RangeText.parse($0) })
            }
        }
        var loads: [String: CoachNotes.SlotLoad] = [:]
        for (slotID, assignment) in assignments {
            guard let load = assignment.load,
                  let exerciseID = result.items.first(where: { $0.slotID == slotID && $0.role == .work })?.exerciseID
            else { continue }
            loads[slotID] = CoachNotes.SlotLoad(exerciseID: exerciseID, load: load)
        }
        result.coachNotes = includingNotes
            ? CoachNotes(
                week: weekPlan.note,
                day: weekPlan.days[dayID]?.note,
                slots: assignments.compactMapValues(\.note),
                loads: loads
            ).nilIfEmpty
            : nil
        result.weekPlanID = weekPlan.id
        return result
    }
}

extension PlannedItem {
    /// The same item with its rep range replaced. Only a plain effort
    /// prescription carries one; anything else is returned unchanged.
    func replacingRepRange(_ reps: ClosedRange<Int>?) -> PlannedItem {
        guard let reps, case .effort(_, let note) = prescription else { return self }
        var copy = self
        copy.prescription = .effort(reps: reps, note: note)
        return copy
    }
}

// MARK: - Store

/// Where installed week plans live between launches — same split as
/// `ProgramProgressBacking`.
public protocol WeekPlanBacking: AnyObject, Sendable {
    func load() -> [WeekPlan]
    func save(_ plans: [WeekPlan])
}

public final class UserDefaultsWeekPlanBacking: WeekPlanBacking, @unchecked Sendable {
    static let key = "weekPlans.v1"
    private let fixedDefaults: UserDefaults?
    private var defaults: UserDefaults { fixedDefaults ?? AppGroup.defaults }

    public init(defaults: UserDefaults? = nil) {
        fixedDefaults = defaults
    }

    public func load() -> [WeekPlan] {
        guard let data = defaults.data(forKey: Self.key) else { return [] }
        return (try? JSONDecoder().decode([WeekPlan].self, from: data)) ?? []
    }

    public func save(_ plans: [WeekPlan]) {
        defaults.set(try? JSONEncoder().encode(plans), forKey: Self.key)
    }
}

public final class InMemoryWeekPlanBacking: WeekPlanBacking, @unchecked Sendable {
    private var plans: [WeekPlan] = []
    public init() {}
    public func load() -> [WeekPlan] { plans }
    public func save(_ plans: [WeekPlan]) { self.plans = plans }
}

/// The installed week plans. The app never needs the planner to be
/// reachable: whatever was installed last keeps applying.
@Observable
public final class WeekPlanStore: @unchecked Sendable {
    public static let shared = WeekPlanStore()

    public enum InstallError: Error, Equatable, CustomStringConvertible {
        /// Planner rule: a week's exercise and rep-range picks do not change
        /// once that week has begun. The first plan for a week may arrive
        /// late, and its notes and days off may be revised at any time; a
        /// second one may not change the picks.
        case weekAlreadyBegun(String)

        public var description: String {
            switch self {
            case .weekAlreadyBegun(let week):
                "The week of \(week) has already begun; its exercise and rep-range picks cannot change (notes and days off can)."
            }
        }
    }

    /// Weeks kept behind the newest one, for the Program tab's history.
    static let retainedWeeksPerProgram = 8

    private let backing: WeekPlanBacking
    private var revision = 0

    public init(backing: WeekPlanBacking = UserDefaultsWeekPlanBacking()) {
        self.backing = backing
    }

    public var all: [WeekPlan] {
        _ = revision
        return backing.load()
    }

    /// The plan governing the week that contains `date`: that week's own
    /// plan, or else the most recent earlier one — "if the planner has
    /// not run, the app keeps last week's plan".
    public func plan(for programID: String, on date: Date, calendar: Calendar = .mondayFirst) -> WeekPlan? {
        let week = WeekPlan.weekStartText(containing: date, calendar: calendar)
        return all
            .filter { $0.programID == programID && $0.weekStart <= week }
            .max { $0.weekStart < $1.weekStart }
    }

    /// Validates and installs; `true` when the stored plans changed.
    /// Throws without changing anything.
    @discardableResult
    public func install(
        _ plan: WeekPlan,
        program: ProgramDefinition?,
        now: Date,
        calendar: Calendar = .mondayFirst,
        lookup: (String) -> Exercise? = { Catalog.exercise(id: $0) }
    ) throws -> Bool {
        try plan.validate(against: program, calendar: calendar, lookup: lookup)
        var plans = backing.load()
        let currentWeek = WeekPlan.weekStartText(containing: now, calendar: calendar)
        if let existing = plans.first(where: { $0.id == plan.id }) {
            guard existing != plan else { return false }
            guard plan.weekStart > currentWeek || existing.picksOnly == plan.picksOnly else {
                throw InstallError.weekAlreadyBegun(plan.weekStart)
            }
        }
        plans.removeAll { $0.id == plan.id }
        plans.append(plan)
        let kept = plans
            .filter { $0.programID == plan.programID }
            .sorted { $0.weekStart > $1.weekStart }
            .prefix(Self.retainedWeeksPerProgram + 1)
        plans = plans.filter { $0.programID != plan.programID } + kept
        backing.save(plans.sorted { ($0.programID, $0.weekStart) < ($1.programID, $1.weekStart) })
        revision += 1
        return true
    }

    /// The reason `date` is a day off for `programID`, from the plan of
    /// that very week only: a day off never carries over to a later week.
    public func dayOffReason(for programID: String, on date: Date, calendar: Calendar = .mondayFirst) -> String? {
        let week = WeekPlan.weekStartText(containing: date, calendar: calendar)
        return all.first { $0.programID == programID && $0.weekStart == week }?
            .dayOffReason(on: date, calendar: calendar)
    }

    /// The day the plan of that very week moves onto `date`, if any. Like
    /// a day off, a moved session never carries over to a later week.
    public func scheduledDayID(for programID: String, on date: Date, calendar: Calendar = .mondayFirst) -> String? {
        let week = WeekPlan.weekStartText(containing: date, calendar: calendar)
        let formatter = WeekPlan.dayFormatter.copy() as! DateFormatter
        formatter.timeZone = calendar.timeZone
        return all.first { $0.programID == programID && $0.weekStart == week }?
            .schedule?[formatter.string(from: date)]
    }

    public func clear() {
        backing.save([])
        revision += 1
    }
}
