import Foundation
import WorkoutCore

/// One closed workout session as a self-contained document: the resolved
/// plan it ran, every set that was logged against it, and the targets that
/// were frozen when it started. A reader needs nothing else (no catalog, no
/// program file) to say what was prescribed and what happened.
///
/// Facts only. Nothing here is inferred from the schedule: a planned item
/// with no set joined to it simply has no sets.
public struct SessionExport: Codable, Equatable, Sendable {
    public var schemaVersion: Int
    public var id: String
    public var date: Date
    public var programID: String?
    public var programContentVersion: String?
    /// The program file's own edition when the plan was resolved ("1.1");
    /// `nil` on sessions logged before editions existed.
    public var programVersion: String?
    public var weekPlanID: String?
    /// The coach workout this session ran, and the hash of the content it
    /// was built from.
    public var workoutID: String?
    public var workoutHash: String?
    /// The day within the program (stored on the session as `planID`).
    public var dayID: String
    /// Set when this session was a planned date substitute: the scheduled
    /// day it counts as (`dayID` stays the day actually run).
    public var standsInForDayID: String?
    public var gymID: String?
    public var dayName: String
    public var category: String
    /// `nil` for a session that carries no plan snapshot.
    public var purpose: String?
    public var isComplete: Bool
    public var endedEarly: Bool
    public var durationSeconds: Int
    public var heartRate: HeartRateSummary?
    /// How the Watch heart-rate link behaved; `nil` when the session never
    /// tried to use the Watch (or predates the log).
    public var watchConnection: WatchConnectionLog?
    public var note: String?
    /// The resolved plan. `nil` for a session with no plan snapshot, in
    /// which case every set's `slotID` is `nil` too.
    public var planItems: [PlanItemExport]?
    public var sets: [LoggedSetExport]
    public var targets: [TargetExport]
    public var activityTimings: [ActivityTimingExport]
    public var cardioLogs: [CardioLogExport]

    public struct HeartRateSummary: Codable, Equatable, Sendable {
        public var average: Double?
        public var peak: Double?
        public var sampleCount: Int
    }

    public struct PlanItemExport: Codable, Equatable, Sendable {
        public var id: String
        public var round: Int
        public var role: PlanRole
        public var slotID: String?
        public var exerciseID: String?
        public var exerciseName: String?
        public var prescription: Prescription
        public var optional: Bool
        public var loadFactor: Double?
    }

    public struct LoggedSetExport: Codable, Equatable, Sendable {
        public var id: String
        public var date: Date
        public var round: Int?
        /// The plan item that produced this row; `nil` on rows logged
        /// before items had stable ids.
        public var plannedItemID: String?
        /// The rotation slot of `plannedItemID`, resolved against this
        /// session's plan at export time; `nil` when it cannot be joined.
        public var slotID: String?
        public var exerciseID: String
        public var exerciseName: String
        public var side: String?
        public var fields: [LoggedSetField]
        public var reps: Int
        public var totalLoadKg: Double
        public var estimated1RMKg: Double?
        public var targetReps: Int?
        public var heldSeconds: Int?
        public var regionID: String?
        public var measurementLabel: String?
        public var measurementValue: Double?
        public var measurementUnit: String?
        public var note: String?
    }

    public struct TargetExport: Codable, Equatable, Sendable {
        public var plannedItemID: String
        public var slotID: String?
        public var exerciseID: String
        public var loadValue: Double?
        public var effortValue: Double?
        public var loadFieldID: String?
        public var loadUnit: String
        public var effortUnit: String
        public var source: String
        public var calculationVersion: Int
        public var isBackfilled: Bool
    }

    public struct ActivityTimingExport: Codable, Equatable, Sendable {
        public var activityIndex: Int
        public var kind: String
        public var label: String
        public var startedAt: Date
        public var endedAt: Date?
        public var durationSeconds: Int
        public var scheduledDurationSeconds: Int?
        public var skipped: Bool
    }

    /// Pure builder. `targets` may contain other sessions' snapshots; only
    /// those for `session` are used.
    public static func make(
        session: WorkoutSession,
        targets: [SessionTargetSnapshot],
        connectionLogs: WatchConnectionLogStore = .shared
    ) -> SessionExport {
        let plan = session.plan
        let slotByItem = Dictionary(
            (plan?.items ?? []).compactMap { item in item.slotID.map { (item.id, $0) } },
            uniquingKeysWith: { first, _ in first }
        )

        let sets = session.rounds
            .sorted { ($0.roundNumber, $0.id) < ($1.roundNumber, $1.id) }
            .flatMap { round in
                round.sets
                    .sorted { ($0.date, $0.id) < ($1.date, $1.id) }
                    .map { loggedSet in
                        LoggedSetExport(
                            id: loggedSet.id,
                            date: loggedSet.date,
                            round: round.roundNumber,
                            plannedItemID: loggedSet.plannedItemID,
                            slotID: loggedSet.plannedItemID.flatMap { slotByItem[$0] },
                            exerciseID: loggedSet.exerciseID,
                            exerciseName: loggedSet.exerciseName,
                            side: loggedSet.sideRawValue,
                            fields: loggedSet.fields,
                            reps: loggedSet.reps,
                            totalLoadKg: loggedSet.totalLoad(in: .kg),
                            estimated1RMKg: loggedSet.contributesToStrengthProgress ? loggedSet.estimated1RM : nil,
                            targetReps: loggedSet.targetReps,
                            heldSeconds: loggedSet.heldSeconds,
                            regionID: loggedSet.regionID,
                            measurementLabel: loggedSet.measurementLabel,
                            measurementValue: loggedSet.measurementValue,
                            measurementUnit: loggedSet.measurementUnit,
                            note: loggedSet.note
                        )
                    }
            }

        return SessionExport(
            schemaVersion: ExportCoding.schemaVersion,
            id: session.id,
            date: session.date,
            programID: session.programID,
            programContentVersion: session.programContentVersion,
            programVersion: session.programVersion,
            weekPlanID: session.weekPlanID,
            workoutID: plan?.workoutID,
            workoutHash: plan?.workoutHash,
            dayID: session.planID,
            standsInForDayID: session.standsInForDayID,
            gymID: session.gymID,
            dayName: plan?.dayName ?? session.workoutName,
            category: session.workoutCategoryRawValue,
            purpose: plan?.purpose,
            isComplete: session.isComplete,
            endedEarly: session.endedEarly,
            durationSeconds: session.durationSeconds,
            heartRate: heartRateSummary(of: session),
            watchConnection: connectionLogs.log(for: session.id),
            note: session.note,
            planItems: plan?.items.map { item in
                PlanItemExport(
                    id: item.id,
                    round: item.round,
                    role: item.role,
                    slotID: item.slotID,
                    exerciseID: item.exerciseID,
                    exerciseName: item.exerciseName,
                    prescription: item.prescription,
                    optional: item.optional,
                    loadFactor: item.loadFactor
                )
            },
            sets: sets,
            targets: targets
                .filter { $0.sessionID == session.id }
                .sorted { $0.plannedItemID < $1.plannedItemID }
                .map { target in
                    TargetExport(
                        plannedItemID: target.plannedItemID,
                        slotID: slotByItem[target.plannedItemID],
                        exerciseID: target.exerciseID,
                        loadValue: target.loadValue,
                        effortValue: target.effortValue,
                        loadFieldID: target.loadFieldID,
                        loadUnit: target.loadUnitRawValue,
                        effortUnit: target.effortUnitLabel,
                        source: target.sourceRawValue,
                        calculationVersion: target.calculationVersion,
                        isBackfilled: target.isBackfilled
                    )
                },
            activityTimings: session.activityTimings
                .sorted { ($0.activityIndex, $0.id) < ($1.activityIndex, $1.id) }
                .map { timing in
                    ActivityTimingExport(
                        activityIndex: timing.activityIndex,
                        kind: timing.kindRawValue,
                        label: timing.label,
                        startedAt: timing.startedAt,
                        endedAt: timing.endedAt,
                        durationSeconds: timing.durationSeconds,
                        scheduledDurationSeconds: timing.scheduledDurationSeconds,
                        skipped: timing.skipped
                    )
                },
            cardioLogs: session.cardioLogs
                .sorted { ($0.date, $0.id) < ($1.date, $1.id) }
                .map(CardioLogExport.init)
        )
    }

    private static func heartRateSummary(of session: WorkoutSession) -> HeartRateSummary? {
        guard session.averageHeartRate != nil || !session.heartRateSamples.isEmpty else { return nil }
        return HeartRateSummary(
            average: session.averageHeartRate,
            peak: session.peakHeartRate,
            sampleCount: session.heartRateSamples.count
        )
    }
}
