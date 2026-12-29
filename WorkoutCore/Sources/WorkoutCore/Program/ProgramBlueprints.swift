import Foundation

/// Previews, design fixtures and tests ask the default program for a day by
/// weekday. The authored source is the content file, loaded through
/// `ContentRegistry`; this type carries no Swift copy of any program.
public enum ProgramBlueprints {
    public static var monday: DayPlan { day(2) }
    public static var tuesday: DayPlan { day(3) }
    public static var wednesday: DayPlan { day(4) }
    public static var thursday: DayPlan { day(5) }
    public static var friday: DayPlan { day(6) }
    public static var saturday: DayPlan { day(7) }
    public static var sunday: DayPlan { day(1) }

    public static var all: [DayPlan] {
        program.days
    }

    private static var program: ProgramDefinition {
        guard let program = ContentRegistry.shared.snapshot.program(id: ProgramLibrary.planID) else {
            preconditionFailure("the default program is missing from the content")
        }
        return program
    }

    private static func day(_ weekday: Int) -> DayPlan {
        guard let day = program.day(forWeekday: weekday, weekIndex: 0) else {
            preconditionFailure("the default program has no day for weekday \(weekday)")
        }
        return day
    }
}
