import Foundation
import SwiftData

public enum WorkoutActivityTimingKind: String, Codable, CaseIterable {
    case superset
    case exercise
    case rest
    case timed
}

@Model
public class WorkoutActivityTiming {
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

    public init(
        activityIndex: Int,
        kind: WorkoutActivityTimingKind,
        label: String,
        startedAt: Date = .now,
        scheduledDurationSeconds: Int? = nil
    ) {
        self.activityIndex = activityIndex
        self.kindRawValue = kind.rawValue
        self.label = label
        self.startedAt = startedAt
        self.endedAt = nil
        self.durationSeconds = 0
        self.scheduledDurationSeconds = scheduledDurationSeconds
        self.skipped = false
    }

    public var kind: WorkoutActivityTimingKind {
        get { WorkoutActivityTimingKind(rawValue: kindRawValue) ?? .exercise }
        set { kindRawValue = newValue.rawValue }
    }

    /// The label as people read it. A round of a circuit has always been
    /// stored as "Giant Set".
    public var displayLabel: String { kind == .superset && label == "Giant Set" ? "Circuit" : label }

    /// Whether an exercise was left out. A rest cut short is recorded with
    /// `skipped` too (the raw value stays in the saved format), but it is
    /// not work anybody missed, in old workouts as in new ones.
    public var isSkippedExercise: Bool { skipped && kind != .rest }

    public func finish(at end: Date = .now, skipped: Bool = false) {
        endedAt = end
        durationSeconds = max(0, Int(end.timeIntervalSince(startedAt)))
        self.skipped = skipped
    }
}

public extension WorkoutSession {
    /// The exercises left out, each named once however many of its sets
    /// were skipped. Rests never appear, nor does an exercise with at least
    /// one set done: a workout ended before its last set left nothing out.
    var skippedExerciseNames: [String] {
        var seen = Set(activityTimings.filter { !$0.skipped && $0.kind != .rest }.map(\.displayLabel))
        return activityTimings
            .filter(\.isSkippedExercise)
            .sorted { $0.activityIndex < $1.activityIndex }
            .map(\.displayLabel)
            .filter { seen.insert($0).inserted }
    }
}
