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

    public func finish(at end: Date = .now, skipped: Bool = false) {
        endedAt = end
        durationSeconds = max(0, Int(end.timeIntervalSince(startedAt)))
        self.skipped = skipped
    }
}
