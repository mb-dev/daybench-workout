import XCTest
@testable import WorkoutCore

/// What a gym can do and load, and how the phone keeps gyms.
final class GymTests: XCTestCase {
    private func move(_ id: String, _ equipment: [Equipment], load: [ExerciseLoadInput] = [.total()]) -> Exercise {
        Exercise(id: id, name: id, pattern: "Test", category: .strength, equipment: equipment, load: load)
    }

    private let hotel = Gym(
        id: "hotel", name: "Hotel",
        racks: [WeightRack(id: "db", name: "Dumbbells", kind: .dumbbell, sizes: [10, 20, 30])]
    )

    // MARK: - Moves

    func testAGymDoesWhatItsEquipmentAndRacksAllow() {
        XCTAssertTrue(hotel.canDo(move("curl", [.dumbbell])))
        XCTAssertTrue(hotel.canDo(move("push-up", [.bodyweight])))
        XCTAssertFalse(hotel.canDo(move("bench", [.dumbbell, .bench])))
        XCTAssertFalse(hotel.canDo(move("squat", [.barbell, .rack])))
    }

    func testAMachineThatServesAMoveIsEnough() {
        var gym = hotel
        gym.machines = [GymMachine(id: "m", name: "Pulldown", exerciseIds: ["pulldown"], loads: [])]
        XCTAssertTrue(gym.canDo(move("pulldown", [.cable])))
        XCTAssertFalse(gym.canDo(move("other", [.cable])))
    }

    func testAMoveThatListsBothHandWeightsTakesEither() {
        let goblet = move("goblet", [.dumbbell, .kettlebell])
        let bells = Gym(id: "k", name: "K", racks: [WeightRack(id: "kb", name: "K", kind: .kettlebell, sizes: [35, 18])])
        XCTAssertTrue(hotel.canDo(goblet))
        XCTAssertTrue(bells.canDo(goblet))
        XCTAssertFalse(Gym(id: "none", name: "None", equipment: [.barbell]).canDo(goblet))
        XCTAssertFalse(hotel.canDo(move("step-up", [.dumbbell, .kettlebell, .bench])))

        func options(_ gym: Gym) -> [Double]? {
            gym.loadOptions(for: goblet, fieldID: LoggedSetField.totalLoadID, unit: .lbs)
        }
        XCTAssertEqual(options(hotel), [10, 20, 30])
        XCTAssertEqual(options(bells), [18, 35])
        XCTAssertNil(options(.standard))
        var both = hotel
        both.racks += bells.racks
        XCTAssertEqual(options(both), [10, 18, 20, 30, 35])
    }

    func testWithNoGymEverythingIsPossible() {
        XCTAssertTrue(Gym.standard.canDo(move("anything", Equipment.allCases)))
        XCTAssertTrue(Gym.standard.isStandard)
    }

    // MARK: - Weights

    func testTheStandardDumbbellRackStepsTwoAndAHalfThenFive() {
        let options = Gym.standard.loadOptions(for: move("curl", [.dumbbell]), fieldID: LoggedSetField.totalLoadID, unit: .lbs)
        XCTAssertEqual(Array((options ?? []).prefix(10)), [2.5, 5, 7.5, 10, 15, 20, 25, 30, 35, 40])
    }

    func testDoubleProgressionAdvancesToTheGymsNextDumbbell() {
        func target(after load: Double, at gym: Gym) -> Double? {
            SlotTargetEngine.target(for: SlotProgressionInput(
                kind: .rangedEffort(6...8),
                hasLoad: true,
                loadOptions: gym.loadOptions(for: move("curl", [.dumbbell]), fieldID: LoggedSetField.totalLoadID, unit: .lbs),
                history: [SlotExposureRecord(date: Date(timeIntervalSince1970: 1), loadValue: load, effortValue: 8)]
            )).loadValue
        }
        XCTAssertEqual(target(after: 10, at: .standard), 15)
        XCTAssertEqual(target(after: 10, at: hotel), 20)
        XCTAssertEqual(target(after: 30, at: hotel), 30, "nothing heavier in the rack")
    }

    func testSizesInAnotherUnitAreConverted() throws {
        let gym = Gym(id: "g", name: "G", units: .kg, racks: [WeightRack(id: "db", name: "D", kind: .dumbbell, sizes: [10])])
        let options = try XCTUnwrap(gym.loadOptions(for: move("curl", [.dumbbell]), fieldID: LoggedSetField.totalLoadID, unit: .lbs))
        XCTAssertEqual(try XCTUnwrap(options.first), 22.0462, accuracy: 0.001)
    }

    func testAKettlebellRackLimitsKettlebellsAndNoRackLeavesThemFree() {
        let swing = move("swing", [.kettlebell])
        XCTAssertNil(Gym.standard.loadOptions(for: swing, fieldID: LoggedSetField.totalLoadID, unit: .lbs))
        let gym = Gym(id: "g", name: "G", racks: [WeightRack(id: "kb", name: "K", kind: .kettlebell, sizes: [35, 18, 26])])
        XCTAssertEqual(gym.loadOptions(for: swing, fieldID: LoggedSetField.totalLoadID, unit: .lbs), [18, 26, 35])
    }

    func testARackThatNamesALiftServesOnlyThatLift() {
        let gym = Gym(id: "g", name: "G", racks: [
            WeightRack(id: "rack", name: "Rack", kind: .plates, sizes: [45, 25, 10, 5, 2.5]),
            WeightRack(id: "platform", name: "Platform", kind: .plates, sizes: [45, 35, 25, 15, 10], exerciseIds: ["pull"]),
        ])
        XCTAssertEqual(gym.barInventory(for: "pull", unit: .lbs), .deadliftPlatform)
        XCTAssertEqual(gym.barInventory(for: "squat", unit: .lbs)?.plates, [45, 25, 10, 5, 2.5])
    }

    func testPlateCountsLimitWhatCanBeLoaded() throws {
        let inventory = BarbellPlateLayout.Inventory(plates: [45, 10], counts: ["45": 2, "10": 4])
        XCTAssertEqual(inventory.loadOptions, [45, 65, 85, 135, 155, 175])
        let layout = try XCTUnwrap(BarbellPlateLayout(totalWeight: 175, availablePlates: inventory.plates, counts: inventory.counts))
        XCTAssertEqual(layout.platesPerSide, [45, 10, 10])
        XCTAssertNil(BarbellPlateLayout(totalWeight: 225, availablePlates: inventory.plates, counts: inventory.counts))
        XCTAssertNil(BarbellPlateLayout(
            totalWeight: 175, retaining: [10, 10], availablePlates: [10], counts: ["10": 4]
        ), "the two pairs are already on the bar")
    }

    func testSizesReadAndWriteAsText() throws {
        let text = "2.5, 5, 7.5, 10, 15-500 by 5"
        let parsed = try XCTUnwrap(WeightRack.parse(text))
        XCTAssertEqual(parsed.sizes, WeightRack.standardDumbbellSizes)
        XCTAssertEqual(WeightRack.text(sizes: parsed.sizes, counts: nil), "2.5, 5, 7.5, 10-500 by 5")
        let counted = try XCTUnwrap(WeightRack.parse("45x4, 25×2, 10"))
        XCTAssertEqual(counted.counts, ["45": 4, "25": 2])
        XCTAssertEqual(WeightRack.text(sizes: counted.sizes, counts: counted.counts), "10, 25x2, 45x4")
        for bad in ["ten", "5-1 by 1", "0", "5x0", "1-9 by 0"] {
            XCTAssertNil(WeightRack.parse(bad), bad)
        }
    }

    // MARK: - Files

    func testAGymFileMayLeaveOutWhatItDoesNotHave() throws {
        let data = Data(#"{"schema_version":1,"kind":"gym","id":"g","name":"G","equipment":["rings","hoverboard"]}"#.utf8)
        let gym = try JSONDecoder().decode(Gym.self, from: data)
        XCTAssertEqual(gym.equipment, [.rings], "equipment this app does not know is left out")
        XCTAssertEqual(gym.units, .lbs)
        XCTAssertEqual(try JSONDecoder().decode(Gym.self, from: JSONEncoder().encode(gym)), gym)
    }

    // MARK: - The phone's store

    private func store(_ state: GymState = GymState(), shipped: [Gym] = []) -> GymStore {
        GymStore(backing: InMemoryGymBacking(state), builtIn: { shipped })
    }

    func testTheLaterEditWins() {
        let gyms = store()
        gyms.save(hotel, at: Date(timeIntervalSince1970: 2_000))
        var remote = hotel
        remote.name = "Older"
        remote.updatedAt = "1970-01-01T00:10:00Z"
        XCTAssertFalse(gyms.adopt([remote]))
        XCTAssertEqual(gyms.unsent.map(\.id), ["hotel"])

        remote.name = "Newer"
        remote.updatedAt = "1970-01-01T01:00:00Z"
        XCTAssertTrue(gyms.adopt([remote]))
        XCTAssertEqual(gyms.gym(id: "hotel")?.name, "Newer")
        XCTAssertTrue(gyms.unsent.isEmpty)
    }

    func testARemovedGymStaysRemovedAndIsSent() {
        let gyms = store(shipped: [hotel])
        XCTAssertEqual(gyms.all.map(\.id), ["hotel"])
        gyms.delete(id: "hotel")
        XCTAssertTrue(gyms.all.isEmpty)
        XCTAssertEqual(gyms.unsent.first?.deleted, true)
    }

    func testAnEditMadeWhileSendingIsSentAgain() throws {
        let gyms = store()
        gyms.save(hotel, at: Date(timeIntervalSince1970: 10))
        let sending = try XCTUnwrap(gyms.unsent.first)
        var edited = sending
        edited.name = "Edited"
        gyms.save(edited, at: Date(timeIntervalSince1970: 20))
        // The computer answers with what was sent, after the second edit.
        XCTAssertFalse(gyms.adopt([sending]))
        XCTAssertEqual(gyms.unsent.map(\.name), ["Edited"])
    }

    func testTheUsualGymIsTheChosenOneThenTheShippedOne() {
        let gyms = store(shipped: [Gym(id: "club", name: "Club")])
        XCTAssertEqual(gyms.usualGym.id, "club")
        gyms.save(hotel)
        gyms.setUsualGym(id: "hotel")
        XCTAssertEqual(gyms.usualGym.id, "hotel")
        XCTAssertTrue(store().usualGym.isStandard)
    }

    /// A phone set up after the change calls the shipped gym "My gym", and
    /// trains at the first gym its owner describes.
    func testANewPhoneStartsWithMyGym() {
        var state = GymState()
        state.startedWithMyGym = true
        let gyms = store(state, shipped: [Gym(id: Gym.sampleID, name: "Sample Gym")])
        XCTAssertEqual(gyms.all.map(\.name), ["My gym"])
        XCTAssertTrue(gyms.usualGym.isStandard)
        gyms.save(hotel)
        XCTAssertEqual(gyms.usualGym.id, "hotel")
        gyms.save(Gym(id: "club", name: "Club"))
        XCTAssertEqual(gyms.usualGym.id, "hotel", "only the first one")
    }

    func testAnOlderPhoneKeepsItsGymAndItsChoice() throws {
        let gyms = store(shipped: [Gym(id: Gym.sampleID, name: "Sample Gym")])
        XCTAssertEqual(gyms.all.map(\.name), ["Sample Gym"])
        gyms.save(hotel)
        XCTAssertTrue(gyms.usualGym.isStandard)

        // What an older build saved has no mark of a new phone.
        let suite = "gym-tests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(Data(#"{"gyms":[],"unsent":[],"movedHomeEquipment":true}"#.utf8), forKey: UserDefaultsGymBacking.key)
        XCTAssertNil(UserDefaultsGymBacking(defaults: defaults).load().startedWithMyGym)
        defaults.removeObject(forKey: UserDefaultsGymBacking.key)
        XCTAssertEqual(UserDefaultsGymBacking(defaults: defaults).load().startedWithMyGym, true)
    }

    func testNewIDsNeverReuseOne() {
        let gyms = store(shipped: [Gym(id: "city-gym", name: "City Gym")])
        XCTAssertEqual(gyms.newID(for: "City Gym!"), "city-gym-2")
        XCTAssertEqual(gyms.newID(for: "  "), "gym")
    }

    // MARK: - The old home-equipment switches

    func testHomeEquipmentBecomesTheHomeGymOnce() throws {
        let suite = "gym-tests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(["dumbbell", "rings"], forKey: UserDefaultsGymBacking.homeEquipmentKey)

        let gyms = GymStore(backing: UserDefaultsGymBacking(defaults: defaults), builtIn: { [] })
        let home = try XCTUnwrap(gyms.gym(id: Gym.homeID))
        XCTAssertEqual(Set(home.equipment), [.dumbbell, .rings])
        XCTAssertNil(home.updatedAt, "the computer's home gym, if it has one, wins")
        XCTAssertTrue(gyms.usualGym.isStandard, "home is not the usual gym by itself")

        gyms.delete(id: Gym.homeID)
        let again = GymStore(backing: UserDefaultsGymBacking(defaults: defaults), builtIn: { [] })
        XCTAssertNil(again.gym(id: Gym.homeID))
    }
}
