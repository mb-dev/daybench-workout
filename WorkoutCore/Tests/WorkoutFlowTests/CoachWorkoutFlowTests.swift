import SwiftData
import XCTest
@testable import WorkoutCore
@testable import WorkoutFlow

/// A laptop that serves workout files and accepts published documents.
private final class CoachLaptop: ProgressTransport, @unchecked Sendable {
    private let lock = NSLock()
    var files: [CoachWorkout] = []
    var extraFiles: [[String: Any]] = []
    var skipped: [String] = []
    var status = 200
    var offline = false
    private var _served = false
    var served: Bool { lock.withLock { _served } }
    private var _published: [Data] = []
    var published: [Data] { lock.withLock { _published } }

    func send(_ request: URLRequest) async throws -> ProgressResponse {
        if offline { throw URLError(.cannotConnectToHost) }
        let path = request.url?.path ?? ""
        if request.httpMethod != "GET" {
            if let body = request.httpBody { lock.withLock { _published.append(body) } }
            let hash = request.value(forHTTPHeaderField: "X-Content-SHA256") ?? ""
            return ProgressResponse(statusCode: 201, body: Data("{\"sha256\":\"\(hash)\"}".utf8))
        }
        if path == "/v1/definitions" { return ProgressResponse(statusCode: 200, body: Data("[]".utf8)) }
        guard path == "/v1/workouts", status == 200 else { return ProgressResponse(statusCode: 404, body: Data()) }
        lock.withLock { _served = true }
        let offered = try files.map { try JSONSerialization.jsonObject(with: JSONEncoder().encode($0)) } + extraFiles
        return ProgressResponse(
            statusCode: 200,
            body: try JSONSerialization.data(withJSONObject: ["workouts": offered, "skipped": skipped])
        )
    }
}

@MainActor
final class CoachWorkoutFlowTests: XCTestCase {
    private let calendar = Calendar.mondayFirst
    private let programID = "practice-visits"
    private var suiteName = ""
    private var defaults: UserDefaults!
    private var laptop = CoachLaptop()
    private var sessionActive = false
    private var activations = 0

    override func setUp() async throws {
        suiteName = "coach-flow-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)
        laptop = CoachLaptop()
        sessionActive = false
        activations = 0
    }

    override func tearDown() async throws {
        defaults.removePersistentDomain(forName: suiteName)
    }

    private func date(_ month: Int, _ day: Int) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: month, day: day, hour: 12))!
    }

    private func driver(today: Date) -> ScenarioDriver {
        ScenarioDriver(anchorDate: date(11, 2), today: today, programID: programID)
    }

    private func sync(into driver: ScenarioDriver) -> DefinitionSync {
        let registry = ContentRegistry()
        registry.registerFallback { BundledContent.snapshot() }
        let sync = DefinitionSync(
            endpoint: { ProgressEndpoint(baseURL: "http://laptop:8787", token: "t") },
            transport: laptop, registry: registry,
            versionStore: ContentVersionStore(defaults: defaults),
            weekPlans: WeekPlanStore(backing: InMemoryWeekPlanBacking()),
            coachWorkouts: driver.coachWorkouts,
            activeProgramID: { [programID] in programID },
            now: { [unowned self] in date(12, 23) }
        )
        sync.isSessionActive = { [unowned self] in sessionActive }
        sync.onActivated = { [unowned self] in activations += 1 }
        return sync
    }

    private func replacement(load: Double = 50) -> CoachWorkout {
        CoachWorkout(
            id: "2026-12-29-hotel-push", date: "2026-12-29", why: "Travelling.", title: "Hotel Push",
            place: "Hotel gym", replaces: "monday",
            blocks: [
                .init(type: "sets", id: "main", rounds: 2, items: [
                    .init(id: "press", move: "incline-dumbbell-press", reps: "10-12",
                          load: .init(field: "total", value: load, unit: .lbs), swaps: ["dumbbell-bench-press"]),
                    .init(id: "row", move: "chest-supported-db-row", reps: "8-12"),
                ], between: [.init(type: "rest", seconds: 90)]),
                .init(type: "sets", id: "more", rounds: 2, items: [.init(id: "curl", move: "bb-hammer-curl", reps: "10-15")]),
            ]
        )
    }

    private func plan(
        _ load: WeekPlan.SuggestedLoad?, exercise: String = "incline-dumbbell-press",
        gate: ProgressionGate = .allSets
    ) -> SessionPlan {
        let items = (1...3).map { round in
            PlannedItem(
                id: "item-\(round)", round: round, role: .work, slotID: "slot",
                exerciseID: exercise, exerciseName: exercise,
                prescription: .effort(reps: 8...12, note: nil), swapPool: [exercise],
                progressionGate: gate, progressionSetCount: 3, prescribedLoad: load
            )
        }
        var plan = SessionPlan(
            dayID: "wednesday", dayName: "Bonus C", category: .strength, wave: 1,
            isTestWeek: false, roundStyle: .stations, items: items
        )
        plan.workoutID = load == nil ? nil : "2026-12-23-light"
        return plan
    }

    func testAChatMessageSaysWhatIsBeingDoneAndWhatIsLogged() throws {
        let driver = driver(today: date(12, 29))
        XCTAssertTrue(driver.engine.start(plan: plan(nil)))
        var context = CoachContext.current(engine: driver.engine, today: nil)
        XCTAssertEqual(context.dayID, "wednesday")
        XCTAssertEqual(context.sets, [])

        // A set counts as soon as it is logged, before its round is over.
        let item = try XCTUnwrap(driver.engine.state?.plan.items.first)
        driver.engine.setLoad(135, field: LoggedSetField.totalLoadID, for: item.id)
        driver.engine.setEffort(8, for: item.id)
        driver.engine.confirmEntry(for: item)
        context = CoachContext.current(engine: driver.engine, today: nil)
        let name = try XCTUnwrap(context.exercise)
        XCTAssertEqual(context.sets?.count, 1)
        XCTAssertTrue(context.sets?.first?.hasPrefix("\(name): 135 lbs") == true, "\(context.sets ?? [])")
        XCTAssertTrue(context.summary.contains("1 set logged"), context.summary)
        XCTAssertTrue(driver.discardSession())
        XCTAssertNil(CoachContext.current(engine: driver.engine, today: nil).exercise)
    }

    private func log(_ driver: ScenarioDriver, load: Double, reps: Double) throws {
        for index in 0..<3 {
            let item = try XCTUnwrap(driver.engine.state?.plan.items[index])
            driver.engine.setLoad(load, field: LoggedSetField.totalLoadID, for: item.id)
            driver.engine.setEffort(reps, for: item.id)
            driver.engine.confirmEntry(for: item)
            if driver.engine.phase == .superset { driver.engine.completeRound() }
        }
        XCTAssertTrue(driver.endSession())
    }

    private func firstTarget(_ driver: ScenarioDriver, _ plan: SessionPlan) throws -> SlotTarget {
        XCTAssertTrue(driver.engine.start(plan: plan))
        let item = try XCTUnwrap(driver.engine.state?.plan.items.first)
        let target = driver.engine.target(for: item)
        XCTAssertTrue(driver.discardSession())
        return target
    }

    // MARK: - Targets

    func testAFixedWeightBeatsTheLogbookAndALayoff() throws {
        let driver = driver(today: date(9, 1))
        XCTAssertTrue(driver.engine.start(plan: plan(nil)))
        try log(driver, load: 35, reps: 12)
        let fixed = WeekPlan.SuggestedLoad(field: "total", value: 25, unit: .lbs)
        for days in [7, 90] {
            driver.advance(days: days)
            let target = try firstTarget(driver, plan(fixed))
            XCTAssertEqual(target.source, .prescribed)
            XCTAssertEqual(target.loadValue, 25)
            XCTAssertEqual(target.effortValue, 8)
        }
        XCTAssertNotEqual(try firstTarget(driver, plan(nil)).source, .prescribed)
    }

    func testAFixedWeightInKilogramsIsConverted() throws {
        let target = try firstTarget(driver(today: date(12, 23)), plan(.init(field: "total", value: 20, unit: .kg)))
        XCTAssertEqual(try XCTUnwrap(target.loadValue), WeightUnit.lbs.fromKg(20), accuracy: 0.01)
    }

    func testPrescribedSetsAreNotAStall() throws {
        func stalled(prescribed: Bool) throws -> Bool {
            let driver = driver(today: date(12, 2))
            let load = prescribed ? WeekPlan.SuggestedLoad(field: "total", value: 25, unit: .lbs) : nil
            for _ in 0..<2 {
                XCTAssertTrue(driver.engine.start(plan: plan(load)))
                try log(driver, load: 25, reps: 9)
                driver.advance(days: 7)
            }
            return EarlyRotationSuggestion.isStalled(exerciseID: "incline-dumbbell-press", in: driver.fetchLoggedSets())
        }
        XCTAssertTrue(try stalled(prescribed: false), "control")
        XCTAssertFalse(try stalled(prescribed: true))
    }

    // MARK: - Sync

    func testSyncAddsUpdatesAndWithdraws() async throws {
        let driver = driver(today: date(12, 23))
        let sync = sync(into: driver)
        laptop.files = [replacement()]
        var result = await sync.check()
        XCTAssertEqual(result.refusedWorkouts, [])
        XCTAssertEqual(driver.coachWorkouts.all.map(\.id), [replacement().id])
        XCTAssertEqual(activations, 1)

        laptop.files = [replacement(load: 55)]
        _ = await sync.check()
        XCTAssertEqual(driver.coachWorkouts.all.first?.blocks?.first?.items?.first?.load?.value, 55)

        laptop.extraFiles = [["id": "junk", "kind": "workout"]]
        laptop.skipped = ["broken"]
        result = await sync.check()
        XCTAssertEqual(result.refusedWorkouts.count, 2)
        XCTAssertTrue(result.summary.contains("junk"))
        XCTAssertTrue(result.summary.contains("broken"))
        XCTAssertFalse(result.summary.contains(".."), result.summary)
        XCTAssertEqual(driver.coachWorkouts.all.count, 1)

        laptop.extraFiles = []
        laptop.skipped = []
        laptop.files = []
        laptop.status = 404
        _ = await sync.check()
        XCTAssertEqual(driver.coachWorkouts.all.count, 1, "404 changes nothing")
        laptop.status = 200
        laptop.offline = true
        _ = await sync.check()
        XCTAssertEqual(driver.coachWorkouts.all.count, 1, "offline changes nothing")
        laptop.offline = false
        _ = await sync.check()
        XCTAssertEqual(driver.coachWorkouts.all.count, 0)
    }

    func testSyncWaitsForASessionToEnd() async throws {
        let driver = driver(today: date(12, 23))
        let sync = sync(into: driver)
        laptop.files = [replacement()]
        sessionActive = true
        _ = await sync.check()
        XCTAssertTrue(driver.coachWorkouts.all.isEmpty)
        sessionActive = false
        // One that starts while the files are in flight.
        sync.isSessionActive = { [unowned self] in laptop.served }
        _ = await sync.check()
        XCTAssertTrue(driver.coachWorkouts.all.isEmpty)
    }

    // MARK: - The whole way through

    func testSyncGoOfflineStartSwapFinishAndPublish() async throws {
        let driver = driver(today: date(12, 29))
        let sync = sync(into: driver)
        laptop.files = [replacement()]
        _ = await sync.check()
        laptop.offline = true

        let plan = driver.resolvedPlan()
        XCTAssertEqual(plan.dayID, replacement().dayID)
        XCTAssertTrue(driver.startTodaysWorkout())
        let press = try XCTUnwrap(driver.stationItems().first)
        XCTAssertEqual(driver.engine.target(for: press).source, .prescribed)
        XCTAssertEqual(driver.engine.target(for: press).loadValue, 50)

        // An update that arrives now does not touch the running session.
        driver.swapExercise(slot: 0, to: "dumbbell-bench-press")
        let swapped = try XCTUnwrap(driver.stationItems().first)
        XCTAssertEqual(swapped.exerciseID, "dumbbell-bench-press")
        XCTAssertNil(swapped.prescribedLoad, "the weight was for the move that is gone")
        XCTAssertEqual(swapped.prescription.effortRange, 10...12)
        XCTAssertNotEqual(driver.engine.target(for: swapped).source, .prescribed)

        driveCurrentWorkout(driver, stations: .confirmTargets)
        XCTAssertTrue(driver.endSession())
        let sets = driver.fetchLoggedSets()
        XCTAssertEqual(sets.filter { $0.exerciseID == "bb-hammer-curl" }.count, 2)
        XCTAssertEqual(sets.filter { $0.exerciseID == "chest-supported-db-row" }.count, 2)

        laptop.offline = false
        let publisher = ProgressPublisher(defaults: defaults, transport: laptop)
        publisher.baseURLString = "http://100.64.0.1:8787"
        let result = await publisher.publishPending(context: driver.modelContext)
        XCTAssertNil(result.failure)
        let documents = try laptop.published.map {
            try XCTUnwrap(JSONSerialization.jsonObject(with: $0) as? [String: Any])
        }
        let session = try XCTUnwrap(documents.first { $0["workoutID"] != nil })
        XCTAssertEqual(session["workoutID"] as? String, replacement().id)
        XCTAssertEqual(session["workoutHash"] as? String, replacement().contentHash)
        XCTAssertEqual(session["schemaVersion"] as? Int, 12)
    }

    func testSecondBlockProgressesFromItsOwnSets() throws {
        let driver = driver(today: date(12, 29))
        _ = driver.coachWorkouts.sync(
            offered: [try JSONEncoder().encode(replacement())], skipped: [],
            program: ContentRegistry.shared.snapshot.program(id: programID), now: date(12, 23)
        )
        XCTAssertTrue(driver.startTodaysWorkout())
        driveCurrentWorkout(driver, stations: .flat)
        XCTAssertTrue(driver.endSession())
        driver.advance(days: 7)
        var again = replacement()
        again.date = "2027-01-05"
        XCTAssertTrue(driver.engine.start(plan: again.sessionPlan(
            program: try XCTUnwrap(ContentRegistry.shared.snapshot.program(id: programID)),
            position: ProgramLibrary.clock(store: driver.programStore).position(on: date(12, 29), calendar: calendar)
        )))
        let items = try XCTUnwrap(driver.engine.state?.plan.items)
        for slot in ["main-row", "more-curl"] {
            let targets = items.filter { $0.slotID == slot }.map { driver.engine.target(for: $0) }
            XCTAssertEqual(targets.count, 2)
            XCTAssertNotNil(targets.first?.loadValue, slot)
            XCTAssertEqual(targets.first?.loadValue, targets.last?.loadValue, slot)
        }
    }
}
