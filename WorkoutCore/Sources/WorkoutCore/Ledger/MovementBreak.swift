import Foundation

/// The two-minute break (v3 "Breaks"): one passive hold, chosen each time
/// from what the log says. It offers the region with the fewest logged
/// seconds this week, so the choice is a function of the log and the date
/// and nothing else.
public struct MovementBreakChoice: Sendable, Equatable {
    public let region: BodyRegion
    /// The two-minute hold definition for the region.
    public let exerciseID: String

    public init(region: BodyRegion, exerciseID: String) {
        self.region = region
        self.exerciseID = exerciseID
    }
}

public enum MovementBreak {
    /// Calf holds and the like come in several foot angles; each region
    /// takes its holds in turn, in the order the program lists them.
    public static func holds(for region: BodyRegion, in pool: [Exercise]) -> [String] {
        pool.filter { $0.region == region }.map(\.id)
    }

    /// The program's break that is chosen from the log: a movement-break
    /// day with one slot whose holds cover more than one region. A program
    /// whose breaks are fixed per day has none.
    public static func day(in program: ProgramDefinition) -> DayPlan? {
        program.days.first { day in
            guard day.purpose == "movement_break", day.slots.count == 1 else { return false }
            return Set(pool(of: day).compactMap(\.region)).count > 1
        }
    }

    public static func pool(of day: DayPlan) -> [Exercise] {
        (day.slots.first?.pool ?? []).compactMap(Catalog.exercise(id:))
    }
}

public extension ExposureLedger {
    /// Closed or not, a session that logged a set of one of `exerciseIDs`
    /// counts once.
    func sessionCount(loggingAnyOf exerciseIDs: Set<String>) -> Int {
        loggedSessions.filter { session in
            session.sets.contains { exerciseIDs.contains($0.exerciseID) }
        }.count
    }

    /// The break to offer on `date` from `pool`: the region with the fewest
    /// logged seconds this week (ties go to goal regions, then to the fixed
    /// `BodyRegion.doseOrder`; time past a region's target does not matter),
    /// and that region's holds in turn by how many of them were ever logged.
    func movementBreakChoice(on date: Date, pool: [Exercise]) -> MovementBreakChoice? {
        let offered = weeklyHold(inWeekOf: date).doses
            .filter { !MovementBreak.holds(for: $0.region, in: pool).isEmpty }
        guard let region = offered.min(by: { $0.secondsLogged < $1.secondsLogged })?.region else { return nil }
        let holds = MovementBreak.holds(for: region, in: pool)
        return MovementBreakChoice(
            region: region,
            exerciseID: holds[sessionCount(loggingAnyOf: Set(holds)) % holds.count]
        )
    }
}
