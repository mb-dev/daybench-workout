import XCTest
@testable import WorkoutCore

final class BarbellPlateLayoutTests: XCTestCase {
    private let rack = BarbellPlateLayout.Inventory.rack
    private let platform = BarbellPlateLayout.Inventory.deadliftPlatform

    private func layout(_ total: Double, _ inventory: BarbellPlateLayout.Inventory) -> BarbellPlateLayout? {
        BarbellPlateLayout(totalWeight: total, availablePlates: inventory.plates)
    }

    func testRackHasFivesAndTwoAndAHalvesWhilePlatformDoesNot() {
        XCTAssertEqual(rack.plates, [45, 35, 25, 10, 5, 2.5])
        XCTAssertEqual(platform.plates, [45, 35, 25, 15, 10])
        XCTAssertEqual(rack.minimumAddableStep, 5)
        XCTAssertEqual(platform.minimumAddableStep, 20)
    }

    func testEveryLoadOptionOfEachInventoryIsBuildable() throws {
        for inventory in [rack, platform] {
            XCTAssertEqual(inventory.loadOptions.first, 45)
            for total in inventory.loadOptions {
                let built = try XCTUnwrap(layout(total, inventory), "\(total)")
                XCTAssertEqual(built.barWeight + 2 * built.platesPerSide.reduce(0, +), total)
            }
        }
        XCTAssertEqual(Array(rack.loadOptions.prefix(3)), [45, 50, 55])
        XCTAssertEqual(Array(platform.loadOptions.prefix(3)), [45, 65, 75])
    }

    func testNinetyFiveUsesOneTwentyFivePerSide() throws {
        let built = try XCTUnwrap(layout(95, rack))

        XCTAssertEqual(built.leftPlates, [25])
        XCTAssertEqual(built.barWeight, 45)
        XCTAssertEqual(built.rightPlates, [25])
    }

    func testThirtyPoundsPerSideIsTwoFifteensOnThePlatformAndA25AndA5OnTheRack() throws {
        let onPlatform = try XCTUnwrap(layout(105, platform))
        XCTAssertEqual(onPlatform.leftPlates, [15, 15])
        XCTAssertEqual(onPlatform.rightPlates, [15, 15])

        let onRack = try XCTUnwrap(layout(105, rack))
        XCTAssertEqual(onRack.leftPlates, [5, 25])
        XCTAssertEqual(onRack.rightPlates, [25, 5])
    }

    func testFewestPlatesBeatsLargestFirst() throws {
        // 60 per side: a 45 first would need a 10 and a 5 as well.
        XCTAssertEqual(try XCTUnwrap(layout(165, rack)).rightPlates, [35, 25])
    }

    func testFortyPoundsPerSideUsesThirtyFiveAndFiveOnTheRackAndTwentyFiveAndFifteenOnThePlatform() throws {
        XCTAssertEqual(try XCTUnwrap(layout(125, rack)).rightPlates, [35, 5])
        let onPlatform = try XCTUnwrap(layout(125, platform))
        XCTAssertEqual(onPlatform.leftPlates, [15, 25])
        XCTAssertEqual(onPlatform.rightPlates, [25, 15])
    }

    func testHeavierTargetKeepsExistingPlatesAndAddsToTheOutside() throws {
        let loaded = try XCTUnwrap(layout(95, rack))
        XCTAssertEqual(loaded.platesPerSide, [25])

        let next = try XCTUnwrap(BarbellPlateLayout(
            totalWeight: 115,
            retaining: loaded.platesPerSide,
            availablePlates: rack.plates
        ))

        XCTAssertEqual(next.leftPlates, [10, 25])
        XCTAssertEqual(next.rightPlates, [25, 10])
    }

    func testRetainingInitializerRefusesATargetThatRequiresRemovingPlates() throws {
        let loaded = try XCTUnwrap(layout(95, rack))

        XCTAssertNil(BarbellPlateLayout(totalWeight: 85, retaining: loaded.platesPerSide, availablePlates: rack.plates))
    }

    func testPlatformCannotAddATenPoundTotalStepButRackCan() throws {
        let platformLoaded = try XCTUnwrap(layout(115, platform))
        XCTAssertNil(BarbellPlateLayout(
            totalWeight: 125, retaining: platformLoaded.platesPerSide, availablePlates: platform.plates
        ))
        let rackLoaded = try XCTUnwrap(layout(115, rack))
        XCTAssertNotNil(BarbellPlateLayout(
            totalWeight: 125, retaining: rackLoaded.platesPerSide, availablePlates: rack.plates
        ))
    }

    func testTargetsRoundToNearestLoadableTotalAndNeverBelowEmptyBar() {
        XCTAssertEqual(BarbellPlateLayout.roundedTarget(102, inventory: rack), 100)
        XCTAssertEqual(BarbellPlateLayout.roundedTarget(103, inventory: rack), 105)
        XCTAssertEqual(BarbellPlateLayout.roundedTarget(102, inventory: platform), 105)
        XCTAssertEqual(BarbellPlateLayout.roundedTarget(20, inventory: rack), 45)
    }

    func testRejectsTotalsThatCannotBeLoadedSymmetrically() {
        XCTAssertNil(layout(102, rack))
        XCTAssertNil(layout(47, rack))
        XCTAssertNil(layout(40, rack))
        XCTAssertNotNil(layout(55, rack), "5 lb per side is a real rack plate")
        XCTAssertNil(layout(55, platform), "the platform has no 5 lb plate")
    }

    /// "1358" typed because "next" was missed between 135 and 8 froze the
    /// app, and again at every start.
    func testAMistypedWeightIsAnsweredAtOnce() {
        let small = BarbellPlateLayout.Inventory(plates: [45, 35, 25, 10, 5, 2.5, 1.25, 1])
        let started = Date.now
        for total in [1358, 8113, 1_358_000, 957.7, 943.21, 1004.5] {
            _ = layout(total, rack)
            _ = layout(total, small)
        }
        XCTAssertNil(layout(1358, rack))
        XCTAssertEqual(layout(995, rack)?.platesPerSide.reduce(0, +), 475)
        XCTAssertEqual(layout(995, small)?.platesPerSide.count, 11)
        XCTAssertLessThan(Date.now.timeIntervalSince(started), 1)
    }
}

extension BarbellPlateLayout.Inventory {
    /// A platform with no plates under 10, as a gym file describes one.
    static let deadliftPlatform = BarbellPlateLayout.Inventory(plates: [45, 35, 25, 15, 10])
}
