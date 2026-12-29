import SwiftData
import Foundation
import WorkoutCore

@Model
public class WorkoutSession {
    @Attribute(.unique) public var id: String = UUID().uuidString
    public var date: Date
    public var planID: String = "legacy-session"
    public var workoutName: String
    public var workoutCategoryRawValue: String
    public var planVersion: Int = 1
    /// The resolved `SessionPlan` this session ran, encoded — the one
    /// self-describing snapshot.
    public var planData: Data? = nil
    public var durationSeconds: Int
    public var isComplete: Bool
    public var averageHeartRate: Double?
    /// Whole-workout telemetry, independent of cardio-specific logs. This
    /// lets strength and mobility sessions retain the same live samples
    /// without turning their elapsed time into conditioning minutes.
    public var heartRateSamples: [HeartRateSample] = []
    public var note: String?
    /// The program file this session's day came from. `planID` is the DAY
    /// id; two programs may reuse a day id, so history is only unambiguous
    /// with both. `nil` on sessions logged before schema V5.
    public var programID: String? = nil
    /// Content hash of the program definition active at session start.
    public var programContentVersion: String? = nil
    /// The weekly plan overlay applied when this session's plan was
    /// resolved, if any.
    public var weekPlanID: String? = nil
    /// True when the athlete ended the session (or it was reaped) with
    /// planned work still open. `isComplete` only says the session is
    /// closed; this says it was cut short.
    public var endedEarly: Bool = false
    @Relationship(deleteRule: .cascade, inverse: \WorkoutRound.session)
    public var rounds: [WorkoutRound] = []
    @Relationship(deleteRule: .cascade, inverse: \CardioSessionLog.session)
    public var cardioLogs: [CardioSessionLog] = []
    @Relationship(deleteRule: .cascade, inverse: \WorkoutActivityTiming.session)
    public var activityTimings: [WorkoutActivityTiming] = []

    public init(
        date: Date = .now,
        planID: String,
        workoutName: String,
        workoutCategory: WorkoutCategory,
        planVersion: Int
    ) {
        self.date = date
        self.planID = planID
        self.workoutName = workoutName
        self.workoutCategoryRawValue = workoutCategory.rawValue
        self.planVersion = planVersion
        self.durationSeconds = 0
        self.isComplete = false
        self.averageHeartRate = nil
        self.heartRateSamples = []
        self.note = nil
    }

    public convenience init(date: Date = .now, plan: SessionPlan) {
        self.init(
            date: date,
            planID: plan.dayID,
            workoutName: plan.name,
            workoutCategory: plan.category,
            planVersion: 1
        )
        self.plan = plan
        self.programID = plan.programID
        self.programContentVersion = plan.programContentVersion
        self.weekPlanID = plan.weekPlanID
    }

    public var plan: SessionPlan? {
        get {
            guard let planData else { return nil }
            if let cached = DecodedPlanCache.shared.plan(for: planData) { return cached }
            do {
                let plan = try JSONDecoder().decode(SessionPlan.self, from: planData)
                DecodedPlanCache.shared.store(plan, for: planData)
                return plan
            } catch {
                assertionFailure("Unmigrated SessionPlan snapshot for session \(id): \(error)")
                return nil
            }
        }
        set { planData = newValue.flatMap { try? JSONEncoder().encode($0) } }
    }

    /// The workout's name as screens show it.
    public var displayName: String { SessionPlan.displayName(ofStored: workoutName) }

    public var loggedSets: [LoggedSet] {
        rounds.flatMap(\.sets)
    }

    public var totalSets: Int { loggedSets.count }

    /// Rounds the athlete went round: only a workout done in rounds has
    /// them. Sets of one exercise after another are sets, not rounds.
    public var countedRounds: Int {
        guard plan?.ordering != .slotMajor else { return 0 }
        let count = Set(rounds.map(\.roundNumber)).count
        return count > 1 ? count : 0
    }

    public var hardSetCount: Int {
        loggedSets.filter(\.contributesToHardSetVolume).count
    }

    /// Distinct per-side technique passes logged in the merged ledger.
    public var mobilityExerciseCount: Int {
        loggedSets.filter(\.isTempoEntry).count
    }

    public var peakHeartRate: Double? {
        heartRateSamples.map(\.bpm).max()
    }

    public var sessionPurpose: String {
        plan?.purpose ?? SessionPlan.primaryPurpose
    }

    public var isPrimaryProgramSession: Bool {
        sessionPurpose == SessionPlan.primaryPurpose
    }

    /// The program file's own edition ("1.1") this session's plan was
    /// resolved from. Lives in the plan snapshot, like the rest of what the
    /// session ran, so it needs no store column.
    public var programVersion: String? { plan?.programVersion }

    /// The scheduled day this session stood in for when it was a planned
    /// date substitute (`planID` stays the day actually run); `nil` for an
    /// ordinary session. Also in the plan snapshot.
    public var standsInForDayID: String? { plan?.standsInForDayID }
    /// The gym the session ran at; `nil` for none set up, or an older session.
    public var gymID: String? { plan?.gymID }
}

public extension WorkoutSession {
    var isCardioOnlySummary: Bool {
        let category = WorkoutCategory(rawValue: workoutCategoryRawValue)
        return category == .cardio || rounds.isEmpty
    }
}

/// Where a `BodyWeightEntry` came from — governs both display (the
/// Profile screen's provenance tag, and sync behavior (only
/// `.loggedHere` entries are ever candidates for HealthKit write-back;
/// `.health` entries came FROM HealthKit and are never written back to
/// it, which would otherwise loop).
public enum BodyWeightSource: String, Codable, Sendable {
    case loggedHere
    case health
}

@Model
public class BodyWeightEntry {
    @Attribute(.unique) public var id: String = UUID().uuidString
    public var date: Date
    public var weight: LoggedWeight
    public var note: String?
    /// The originating HealthKit sample's UUID, set only for entries
    /// imported via `HKAnchoredObjectQuery` — this is the dedup key that
    /// keeps a re-run of the anchored query (or a background-delivery
    /// callback covering an overlapping range) from ever inserting the
    /// same sample twice. `nil` for anything logged directly in this app.
    public var healthKitUUID: String?
    /// Backing storage for `source` — stored as a raw string so
    /// lightweight SwiftData migration (an existing store with no such
    /// column) can default every pre-existing row to `.loggedHere`
    /// without a custom migration plan.
    public var sourceRawValue: String = BodyWeightSource.loggedHere.rawValue
    /// True once a `.loggedHere` entry has been pushed to HealthKit as an
    /// `HKQuantitySample` — the write-back gate (`entriesPendingWriteBack`
    /// in `BodyWeightHealthSyncEngine`) so a locally-logged entry is ever
    /// written back exactly once, not on every sync pass.
    public var healthKitWriteBackComplete: Bool = false

    public var source: BodyWeightSource {
        get { BodyWeightSource(rawValue: sourceRawValue) ?? .loggedHere }
        set { sourceRawValue = newValue.rawValue }
    }

    public init(
        date: Date = .now,
        weight: LoggedWeight,
        note: String? = nil,
        source: BodyWeightSource = .loggedHere,
        healthKitUUID: String? = nil,
        healthKitWriteBackComplete: Bool = false
    ) {
        self.date = date
        self.weight = weight
        self.note = note
        self.healthKitUUID = healthKitUUID
        self.sourceRawValue = source.rawValue
        self.healthKitWriteBackComplete = healthKitWriteBackComplete
    }
}

@Model
public class WorkoutRound {
    @Attribute(.unique) public var id: String = UUID().uuidString
    public var roundNumber: Int
    public var startedAt: Date
    public var completedAt: Date?
    public var durationSeconds: Int
    public var session: WorkoutSession?
    @Relationship(deleteRule: .cascade, inverse: \LoggedSet.round)
    public var sets: [LoggedSet] = []

    public init(roundNumber: Int, startedAt: Date = .now) {
        self.roundNumber = roundNumber
        self.startedAt = startedAt
        self.completedAt = nil
        self.durationSeconds = 0
    }

    public func finish(at end: Date = .now) {
        completedAt = end
        durationSeconds = max(0, Int(end.timeIntervalSince(startedAt)))
    }
}

/// The SwiftData-persisted record of one logged set. All scoring math
/// (which progress track it counts toward, e1RM, load/assistance
/// arithmetic) lives in `LoggedSetScoring` (package, pure, unit-tested
/// without a `ModelContainer`) — this class just stores the fields and
/// forwards every computed property/method to a `LoggedSetScoring` built
/// from them.
@Model
public class LoggedSet {
    @Attribute(.unique) public var id: String = UUID().uuidString
    public var date: Date
    public var exerciseID: String
    public var exerciseName: String
    /// Stable identity of the resolved occurrence item that produced
    /// this row. Exercise ID is editable data; this join key is not.
    public var plannedItemID: String? = nil
    public var patternID: String
    public var pattern: String      // "Squat", "Hinge" — denormalized so Progress can group without traversing round→session
    public var fields: [LoggedSetField]
    /// Seconds actually used for each user-adjustable tempo phase this set
    /// had (e.g. a future tempo strength lift with a "press down" hold),
    /// in the order they were confirmed. Empty for exercises with no
    /// adjustable phases — every current one, until `tracksWeight: true`
    /// is paired with an adjustable `ExerciseTempo`.
    public var recordedDurations: [Int] = []
    /// Free-text per-set note — "left shoulder pinchy, dropped 2.5".
    /// Optional with a `nil` default so older rows read back as
    /// `note == nil`, not a crash/fetch failure.
    public var note: String? = nil
    /// Retired storage field used only by store migration to identify
    /// generated ramp rows from older builds.
    public var rampPassRawValue: String? = nil
    /// Technique/mobility columns for per-side tempo work. All
    /// optional-with-defaults; `nil` on every strength set.
    public var sideRawValue: String? = nil
    public var targetReps: Int? = nil
    public var measurementLabel: String? = nil
    public var measurementValue: Double? = nil
    public var measurementUnit: String? = nil
    /// Seconds actually spent under hold for this row, measured by the
    /// engine. `nil` when nothing was measured (strength sets, rows logged
    /// before schema V5, or a manual tick on a drill that never ran).
    public var heldSeconds: Int? = nil
    /// Body region the drill doses, copied from the exercise definition at
    /// log time so weekly minutes never depend on today's catalog.
    public var regionID: String? = nil
    public var round: WorkoutRound?

    public init(
        date: Date = .now,
        exerciseID: String,
        exerciseName: String,
        plannedItemID: String? = nil,
        patternID: String,
        pattern: String,
        fields: [LoggedSetField],
        recordedDurations: [Int] = [],
        note: String? = nil,
        side: ExerciseSide? = nil,
        targetReps: Int? = nil,
        measurementLabel: String? = nil,
        measurementValue: Double? = nil,
        measurementUnit: String? = nil,
        heldSeconds: Int? = nil,
        regionID: String? = nil
    ) {
        self.date = date
        self.exerciseID = exerciseID
        self.exerciseName = exerciseName
        self.plannedItemID = plannedItemID
        self.patternID = patternID
        self.pattern = pattern
        self.fields = fields
        self.recordedDurations = recordedDurations
        self.note = note
        self.sideRawValue = side?.rawValue
        self.targetReps = targetReps
        self.measurementLabel = measurementLabel
        self.measurementValue = measurementValue
        self.measurementUnit = measurementUnit
        self.heldSeconds = heldSeconds
        self.regionID = regionID
    }

    public var side: ExerciseSide? {
        get { sideRawValue.flatMap(ExerciseSide.init(rawValue:)) }
        set { sideRawValue = newValue?.rawValue }
    }

    public var sideLabel: String {
        side?.label ?? "Both"
    }

    public var measurementDisplay: String? {
        guard let measurementValue, let measurementUnit else { return nil }
        let value = measurementValue.formatted(.number.precision(.fractionLength(0...1)))
        return "\(value) \(measurementUnit)"
    }

    public var averageRecordedDuration: Double? {
        guard !recordedDurations.isEmpty else { return nil }
        return Double(recordedDurations.reduce(0, +)) / Double(recordedDurations.count)
    }

    /// A merged-ledger tempo occurrence: a mobility drill pass or a
    /// loaded tempo exercise's side. `targetReps` is only ever written
    /// for these rows.
    public var isTempoEntry: Bool { targetReps != nil }

    private var scoring: LoggedSetScoring {
        LoggedSetScoring(exerciseID: exerciseID, fields: fields)
    }

    public var reps: Int { scoring.reps }
    public var effortLabel: String { scoring.effortLabel }
    public var effortDisplay: String { scoring.effortDisplay }
    public var isRepetitionBased: Bool { scoring.isRepetitionBased }
    public var isDurationBased: Bool { scoring.isDurationBased }
    public var contributesToStrengthProgress: Bool { !isTempoEntry && scoring.contributesToStrengthProgress }
    public var contributesToRelativeStrengthProgress: Bool { !isTempoEntry && scoring.contributesToRelativeStrengthProgress }
    public var contributesToLoadedDurationProgress: Bool { !isTempoEntry && scoring.contributesToLoadedDurationProgress }
    public var contributesToHardSetVolume: Bool { !isTempoEntry && scoring.contributesToHardSetVolume }
    public var estimated1RM: Double { scoring.estimated1RM }
    public var loadDurationScoreKgSeconds: Double { scoring.loadDurationScoreKgSeconds }
    public var tonnageKg: Double { scoring.tonnageKg }
    public var requiresBodyWeightForStrengthProgress: Bool { scoring.requiresBodyWeightForStrengthProgress }
    public var isAssistedBodyweightMovement: Bool { scoring.isAssistedBodyweightMovement }
    public var isBodyweightPlusLoadMovement: Bool { scoring.isBodyweightPlusLoadMovement }

    public func totalLoad(in unit: WeightUnit) -> Double { scoring.totalLoad(in: unit) }
    public func assistanceLoad(in unit: WeightUnit) -> Double { scoring.assistanceLoad(in: unit) }
    public func estimatedProgress1RM(bodyWeight: LoggedWeight?) -> Double? {
        guard !isTempoEntry else { return nil }
        return scoring.estimatedProgress1RM(bodyWeight: bodyWeight)
    }
    public func relativeStrengthLoad(in unit: WeightUnit, bodyWeight: LoggedWeight?) -> Double? { scoring.relativeStrengthLoad(in: unit, bodyWeight: bodyWeight) }
    public func percentOfBodyweightSingle(bodyWeight: LoggedWeight?) -> Double? { scoring.percentOfBodyweightSingle(bodyWeight: bodyWeight) }
    public func loadDisplay(unit: WeightUnit, decimals: Int = 0) -> String { scoring.loadDisplay(unit: unit, decimals: decimals) }
    public func resultDisplay(unit: WeightUnit, decimals: Int = 0) -> String { scoring.resultDisplay(unit: unit, decimals: decimals) }
    public func splitLoadDisplay() -> String? { scoring.splitLoadDisplay() }
}
