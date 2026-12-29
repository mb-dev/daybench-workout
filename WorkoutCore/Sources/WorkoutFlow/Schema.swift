import Foundation
import SwiftData
import WorkoutCore

// Schema rules
// ------------
// 1. The live `@Model` classes ARE the newest schema version and nothing
//    else. Every older version is a frozen nested copy in this file that
//    runtime code never touches.
// 2. Changing a stored property on a live model means, in the same change:
//    copy the current live models into a new frozen `WorkoutSchemaVn`,
//    bump the live schema to `Vn+1`, and add a migration stage.
//    `SchemaFreezeTests` fails if the live models drift from the recorded
//    shape without that.
// 3. Stores older than the oldest schema listed in the migration plan are
//    not supported; `openSharedModelContainer` reports them without
//    touching the file.

/// Frozen shape of the store shipped through November 2026. Migration
/// input only.
public enum WorkoutSchemaV4: VersionedSchema {
    public static let versionIdentifier = Schema.Version(4, 0, 0)

    public static var models: [any PersistentModel.Type] {
        [
            WorkoutSession.self,
            WorkoutRound.self,
            LoggedSet.self,
            CardioSessionLog.self,
            BodyWeightEntry.self,
            WorkoutActivityTiming.self,
            SessionTargetSnapshot.self,
        ]
    }

    @Model
    public final class WorkoutSession {
        @Attribute(.unique) public var id: String = UUID().uuidString
        public var date: Date
        public var planID: String = "legacy-session"
        public var workoutName: String
        public var workoutCategoryRawValue: String
        public var planVersion: Int = 1
        public var planData: Data? = nil
        public var durationSeconds: Int
        public var isComplete: Bool
        public var averageHeartRate: Double?
        public var heartRateSamples: [HeartRateSample] = []
        public var note: String?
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
            workoutCategoryRawValue: String,
            planVersion: Int = 1,
            planData: Data? = nil
        ) {
            self.date = date
            self.planID = planID
            self.workoutName = workoutName
            self.workoutCategoryRawValue = workoutCategoryRawValue
            self.planVersion = planVersion
            self.planData = planData
            self.durationSeconds = 0
            self.isComplete = false
        }
    }

    @Model
    public final class WorkoutRound {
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
            self.durationSeconds = 0
        }
    }

    @Model
    public final class LoggedSet {
        @Attribute(.unique) public var id: String = UUID().uuidString
        public var date: Date
        public var exerciseID: String
        public var exerciseName: String
        public var plannedItemID: String? = nil
        public var patternID: String
        public var pattern: String
        public var fields: [LoggedSetField]
        public var recordedDurations: [Int] = []
        public var note: String? = nil
        public var rampPassRawValue: String? = nil
        public var sideRawValue: String? = nil
        public var targetReps: Int? = nil
        public var measurementLabel: String? = nil
        public var measurementValue: Double? = nil
        public var measurementUnit: String? = nil
        public var round: WorkoutRound?

        public init(
            date: Date = .now,
            exerciseID: String,
            exerciseName: String,
            patternID: String,
            pattern: String,
            fields: [LoggedSetField]
        ) {
            self.date = date
            self.exerciseID = exerciseID
            self.exerciseName = exerciseName
            self.patternID = patternID
            self.pattern = pattern
            self.fields = fields
        }
    }

    @Model
    public final class CardioSessionLog {
        @Attribute(.unique) public var id: String = UUID().uuidString
        public var date: Date
        public var planID: String = "standalone-cardio"
        public var workoutName: String
        public var totalDurationSeconds: Int
        public var pausedDurationSeconds: Int
        public var mainPhaseDurationSeconds: Int
        public var averageHeartRate: Double?
        public var activityKindRawValue: String = CardioActivityKind.cycling.rawValue
        public var distanceMeters: Double?
        public var activeEnergyKilocalories: Double?
        public var sourceRawValue: String = CardioLogSource.iphone.rawValue
        public var externalIdentifier: String?
        public var note: String?
        public var readings: [CardioMetricReading] = []
        public var heartRateSamples: [HeartRateSample] = []
        public var zoneSamples: [HeartRateZoneSample] = []
        public var events: [CardioSessionEvent] = []
        public var session: WorkoutSession?

        public init(date: Date = .now, planID: String, workoutName: String) {
            self.date = date
            self.planID = planID
            self.workoutName = workoutName
            self.totalDurationSeconds = 0
            self.pausedDurationSeconds = 0
            self.mainPhaseDurationSeconds = 0
        }
    }

    @Model
    public final class BodyWeightEntry {
        @Attribute(.unique) public var id: String = UUID().uuidString
        public var date: Date
        public var weight: LoggedWeight
        public var note: String?
        public var healthKitUUID: String?
        public var sourceRawValue: String = BodyWeightSource.loggedHere.rawValue
        public var healthKitWriteBackComplete: Bool = false

        public init(date: Date = .now, weight: LoggedWeight) {
            self.date = date
            self.weight = weight
        }
    }

    @Model
    public final class WorkoutActivityTiming {
        @Attribute(.unique) public var id: String = UUID().uuidString
        public var activityIndex: Int
        public var kindRawValue: String
        public var label: String
        public var startedAt: Date
        public var endedAt: Date?
        public var durationSeconds: Int
        public var scheduledDurationSeconds: Int?
        public var skipped: Bool
        public var session: WorkoutSession?

        public init(activityIndex: Int, kindRawValue: String, label: String, startedAt: Date = .now) {
            self.activityIndex = activityIndex
            self.kindRawValue = kindRawValue
            self.label = label
            self.startedAt = startedAt
            self.durationSeconds = 0
            self.skipped = false
        }
    }

    @Model
    public final class SessionTargetSnapshot {
        @Attribute(.unique) public var id: String
        public var sessionID: String
        public var plannedItemID: String
        public var exerciseID: String
        public var loadValue: Double?
        public var effortValue: Double?
        public var loadFieldID: String?
        public var loadUnitRawValue: String
        public var loadUnitLabel: String
        public var effortUnitLabel: String
        public var sourceRawValue: String
        public var calculationVersion: Int
        public var isBackfilled: Bool

        public init(sessionID: String, plannedItemID: String, exerciseID: String) {
            self.id = "\(sessionID)|\(plannedItemID)"
            self.sessionID = sessionID
            self.plannedItemID = plannedItemID
            self.exerciseID = exerciseID
            self.loadUnitRawValue = WeightUnit.lbs.rawValue
            self.loadUnitLabel = WeightUnit.lbs.rawValue
            self.effortUnitLabel = "reps"
            self.sourceRawValue = "empty"
            self.calculationVersion = 1
            self.isBackfilled = false
        }
    }
}

/// Current runtime schema: the live model classes.
///
/// V5 adds, all optional or defaulted so the V4→V5 stage is lightweight:
/// - `WorkoutSession.programID`, `programContentVersion`, `weekPlanID`,
///   `endedEarly`
/// - `LoggedSet.heldSeconds`, `regionID`
public enum WorkoutSchemaV5: VersionedSchema {
    public static let versionIdentifier = Schema.Version(5, 0, 0)

    public static var models: [any PersistentModel.Type] {
        [
            WorkoutSession.self,
            WorkoutRound.self,
            LoggedSet.self,
            CardioSessionLog.self,
            BodyWeightEntry.self,
            WorkoutActivityTiming.self,
            SessionTargetSnapshot.self,
        ]
    }
}

public enum WorkoutSchemaMigrationPlan: SchemaMigrationPlan {
    public static var schemas: [any VersionedSchema.Type] {
        [WorkoutSchemaV4.self, WorkoutSchemaV5.self]
    }

    public static var stages: [MigrationStage] {
        [
            .lightweight(fromVersion: WorkoutSchemaV4.self, toVersion: WorkoutSchemaV5.self),
        ]
    }
}
