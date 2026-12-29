import Foundation

public struct ProgramPillar: Identifiable, Sendable {
    public var id: WorkoutCategory { category }
    public var category: WorkoutCategory
    public var name: String
    public var weeklyTarget: String
    public var focus: String
    public var workoutIDs: [String]
}

public struct ProgramProgression: Sendable {
    public var name: String
    public var summary: String
    public var rules: [String]
}

public struct ScheduledWorkoutOccurrence: Identifiable, Sendable {
    public var date: Date
    public var plan: SessionPlan
    /// Set when the week's plan marks this date as a day off ("Flying").
    public var dayOffReason: String?

    public var id: String {
        "\(date.timeIntervalSince1970)-\(plan.dayID)"
    }
}

public struct TodayPlans: Sendable {
    public var primary: SessionPlan
    public var optionalByPurpose: [String: [SessionPlan]]

    public init(primary: SessionPlan, optionalByPurpose: [String: [SessionPlan]]) {
        self.primary = primary
        self.optionalByPurpose = optionalByPurpose
    }
}

/// The narrative wrapper the Program tab shows around the fixed weekly
/// plan — pillars and the strength-specific progression writeup. Actual
/// periodization (which wave/week "now" is) comes from `ProgramClock`,
/// not this type.
public struct Program: Sendable {
    public var name: String
    public var subtitle: String
    public var strengthProgramName: String
    public var strengthProgression: ProgramProgression
    public var pillars: [ProgramPillar]
}
