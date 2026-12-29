import Foundation
@testable import WorkoutCore

/// The log-chosen break of the v3 program, as these tests read it.
extension MovementBreak {
    private static var v3Day: DayPlan {
        day(in: ContentRegistry.shared.snapshot.program(id: "practice-visits")!)!
    }

    static var dayID: String { v3Day.id }
    static var slotID: String { v3Day.slots[0].rotation.id }
    static var allExerciseIDs: [String] { BodyRegion.doseOrder.flatMap(exerciseIDs(for:)) }
    static func exerciseIDs(for region: BodyRegion) -> [String] { holds(for: region, in: pool(of: v3Day)) }
}

extension ExposureLedger {
    func movementBreakChoice(on date: Date) -> MovementBreakChoice {
        movementBreakChoice(on: date, pool: MovementBreak.allExerciseIDs.compactMap(Catalog.exercise(id:)))!
    }
}
