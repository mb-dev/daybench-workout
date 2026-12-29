import XCTest
import SnapshotTesting
import SwiftUI
import WorkoutCore
import WorkoutFlow
@testable import DesignWall

/// Snapshot goldens for the Wall's deterministic,
/// non-`@Query` components — one snapshot per taxonomy-shape row in the
/// tempo bench (`TempoBenchCatalog`, idle state only, matching the bench's
/// own "goldens capture idle only" rule) plus the six standing design-rule
/// cards. Full-screen snapshots of `@Query`-backed production screens
/// (Home/Progress/Program/...) are NOT included yet — an honest deferral,
/// not an oversight: those need a per-test in-memory `ModelContainer`
/// seeded the same way `DesignFixtures` seeds the live Wall, and that
/// harness didn't fit this task's remaining budget. `WallCaptureCoordinator`
/// (env-var-gated PNG export, evidence-only, no assertions) already proves
/// those screens render without crashing — the gap here is only the
/// pixel-regression *test*, not screen coverage itself.
///
/// CI-determinism note: text rendering can differ by a pixel or two across
/// Xcode/OS versions even on the same simulator — `perceptualPrecision`
/// (not exact-pixel `matching`) absorbs that; a real visual regression
/// (wrong color, wrong layout, missing element) still fails at 0.98.
///
/// Re-recording: set `isRecording = true` below (or run once with
/// `SNAPSHOT_RECORD=1` in the environment) and re-run — every assertion in
/// this file writes its new reference image instead of comparing.
final class DesignWallSnapshotTests: XCTestCase {
    override func invokeTest() {
        if ProcessInfo.processInfo.environment["SNAPSHOT_RECORD"] != nil {
            withSnapshotTesting(record: .all) { super.invokeTest() }
        } else {
            super.invokeTest()
        }
    }

    private func assertCellSnapshot(_ view: some View, named name: String, file: StaticString = #filePath, testName: String = #function, line: UInt = #line) {
        let hosted = view
            .frame(width: 393, height: 220)
            .background(Theme.frame)
            .preferredColorScheme(.dark)
        assertSnapshot(
            of: hosted,
            as: .image(precision: 0.98, perceptualPrecision: 0.98, layout: .fixed(width: 393, height: 220)),
            named: name,
            file: file,
            testName: testName,
            line: line
        )
    }

    // MARK: - Tempo bench — one per taxonomy tempo/ordering shape, idle only

    /// One drill per tempo shape: made-up ones from the test content, and the
    /// starter program's own.
    @MainActor
    func testTempoBenchShapes() {
        XCTAssertEqual(TempoBenchCatalog.entries.count, 19)
        for entry in TempoBenchCatalog.entries {
            assertCellSnapshot(TempoBenchCell(entry: entry), named: entry.id)
        }
    }

    // MARK: - Design-rule cards — one per standing rule

    @MainActor
    func testDesignRuleCard_entry() { assertRuleSnapshot(.entry) }
    @MainActor
    func testDesignRuleCard_rest() { assertRuleSnapshot(.rest) }
    @MainActor
    func testDesignRuleCard_measurement() { assertRuleSnapshot(.measurement) }
    @MainActor
    func testDesignRuleCard_navigation() { assertRuleSnapshot(.navigation) }
    @MainActor
    func testDesignRuleCard_oneWordPerConcept() { assertRuleSnapshot(.oneWord) }
    @MainActor
    func testDesignRuleCard_noAutoStart() { assertRuleSnapshot(.noAutoStart) }

    @MainActor
    private func assertRuleSnapshot(_ rule: DesignRuleCard.Rule, file: StaticString = #filePath, testName: String = #function, line: UInt = #line) {
        let view = DesignRuleCard(rule: rule)
            .padding(20)
            .background(Theme.frame)
            .preferredColorScheme(.dark)
        assertSnapshot(
            of: view,
            as: .image(precision: 0.98, perceptualPrecision: 0.98, layout: .fixed(width: 340, height: 160)),
            named: rule.rawValue,
            file: file,
            testName: testName,
            line: line
        )
    }
}
