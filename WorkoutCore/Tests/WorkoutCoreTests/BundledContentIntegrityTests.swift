import XCTest
@testable import WorkoutCore

/// Bundled content is loaded as authored — there is no runtime rewriter
/// to repair stale IDs or missing fields, so these invariants must hold
/// in the files themselves.
final class BundledContentIntegrityTests: XCTestCase {
    func testNoProgramOrMachineReferencesAnUndefinedExercise() {
        let snapshot = BundledContent.snapshot()
        for program in snapshot.programs {
            let referenced = program.referencedExerciseIDs.union(program.days.compactMap(\.restStretchID))
            let missing = referenced.filter { snapshot.exercisesByID[$0] == nil }
            XCTAssertEqual(missing.sorted(), [], "program \(program.id) references undefined exercises")
        }
        for machine in snapshot.gyms.flatMap(\.machines) {
            let missing = machine.exerciseIds.filter { snapshot.exercisesByID[$0] == nil }
            XCTAssertEqual(missing.sorted(), [], "machine \(machine.id) lists undefined exercises")
        }
    }

    /// Entry and target behaviour need an explicit progression kind on
    /// every strength movement; nothing infers it from the load fields.
    func testEveryStrengthExerciseDeclaresItsProgressionType() {
        let undeclared = BundledContent.snapshot().exercises
            .filter { $0.category == .strength && $0.progressionType == .none }
            .map(\.id)
        XCTAssertEqual(undeclared.sorted(), [])
    }
}
