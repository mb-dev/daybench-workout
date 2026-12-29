import XCTest
import WorkoutCore
@testable import WorkoutFlow

/// A scripted laptop: serves an index and files, records what was asked.
private final class FakeLaptop: ProgressTransport, @unchecked Sendable {
    struct Entry {
        var kind: String
        var id: String
        var version: String
        var data: Data
        /// What the index claims; defaults to the truth.
        var advertisedSHA: String?
    }

    private let lock = NSLock()
    private var _entries: [Entry] = []
    private var _requests: [URLRequest] = []
    var indexStatus = 200
    var failWithNetworkError = false
    var onRequest: (() -> Void)?

    var entries: [Entry] {
        get { lock.withLock { _entries } }
        set { lock.withLock { _entries = newValue } }
    }
    var requests: [URLRequest] { lock.withLock { _requests } }
    /// Definition requests only; the week-plan and workout requests that
    /// follow every successful definitions check are in `requests`.
    var paths: [String] {
        requests.compactMap { $0.url?.path }.filter { !["/v1/athlete", "/v1/week-plans", "/v1/workouts", "/v1/gyms"].contains($0) }
    }
    var weekPlansBody: Data?
    /// Gym files the laptop holds; nil answers as a laptop without the route.
    var gyms: [Gym]?
    /// The laptop's athlete file; nil answers as a laptop that has none.
    var athlete: AthleteFile?
    var athleteStatus = 200

    func send(_ request: URLRequest) async throws -> ProgressResponse {
        lock.withLock { _requests.append(request) }
        onRequest?()
        if failWithNetworkError { throw URLError(.cannotConnectToHost) }
        let path = request.url?.path ?? ""
        let entries = self.entries
        if path == "/v1/definitions" {
            guard indexStatus == 200 else { return ProgressResponse(statusCode: indexStatus, body: Data()) }
            let rows = entries.map {
                ["kind": $0.kind, "id": $0.id, "version": $0.version, "sha256": $0.advertisedSHA ?? ContentHash.hex($0.data)]
            }
            return ProgressResponse(statusCode: 200, body: try JSONSerialization.data(withJSONObject: rows))
        }
        if path == "/v1/week-plans", let weekPlansBody {
            return ProgressResponse(statusCode: 200, body: weekPlansBody)
        }
        let parts = path.split(separator: "/").map(String.init)
        if path == "/v1/athlete" {
            if request.httpMethod == "PUT", let body = request.httpBody {
                athlete = try JSONDecoder().decode(AthleteFile.self, from: body)
            }
            guard athleteStatus == 200, let athlete else {
                return ProgressResponse(statusCode: athleteStatus == 200 ? 404 : athleteStatus, body: Data())
            }
            return ProgressResponse(statusCode: 200, body: try JSONEncoder().encode(athlete))
        }
        if let gyms, path == "/v1/gyms" {
            let files = try JSONSerialization.jsonObject(with: JSONEncoder().encode(gyms))
            return ProgressResponse(statusCode: 200, body: try JSONSerialization.data(withJSONObject: ["gyms": files]))
        }
        if gyms != nil, request.httpMethod == "PUT", parts.count == 3, parts[1] == "gyms", let body = request.httpBody {
            let gym = try JSONDecoder().decode(Gym.self, from: body)
            self.gyms?.removeAll { $0.id == gym.id }
            self.gyms?.append(gym)
            return ProgressResponse(statusCode: 200, body: body)
        }
        if parts.count == 4, let entry = entries.first(where: { $0.kind == parts[2] && $0.id == parts[3] }) {
            return ProgressResponse(statusCode: 200, body: entry.data)
        }
        return ProgressResponse(statusCode: 404, body: Data())
    }
}

@MainActor
final class DefinitionSyncTests: XCTestCase {
    private var suiteName = ""
    private var defaults: UserDefaults!
    private var versionsRoot: URL!
    private var registry: ContentRegistry!
    private var store: ContentVersionStore!
    private var laptop: FakeLaptop!
    private var sessionActive = false
    private var activations = 0
    private var weekPlans = WeekPlanStore(backing: InMemoryWeekPlanBacking())
    private var gyms = GymStore(backing: InMemoryGymBacking(), builtIn: { [] })
    private var athlete = AthleteStore()
    private var programStore = ProgramProgressStore(backing: InMemoryProgramProgressBacking())
    private var now = Date(timeIntervalSince1970: 1_794_960_000) // Tue 17 Nov 2026

    override func setUp() async throws {
        suiteName = "definition-sync-tests-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)
        versionsRoot = FileManager.default.temporaryDirectory.appendingPathComponent("sync-\(UUID().uuidString)")
        registry = ContentRegistry()
        registry.registerFallback { BundledContent.snapshot() }
        store = ContentVersionStore(defaults: defaults)
        laptop = FakeLaptop()
        athlete = AthleteStore()
        programStore = ProgramProgressStore(backing: InMemoryProgramProgressBacking())
        gyms = GymStore(backing: InMemoryGymBacking(), builtIn: { [] }, athlete: athlete)
        sessionActive = false
        activations = 0
    }

    override func tearDown() async throws {
        defaults.removePersistentDomain(forName: suiteName)
        try? FileManager.default.removeItem(at: versionsRoot)
    }

    // MARK: Fixtures

    private func makeSync(endpoint: ProgressEndpoint? = ProgressEndpoint(baseURL: "http://laptop:8787", token: "secret")) -> DefinitionSync {
        let sync = DefinitionSync(
            endpoint: { endpoint }, transport: laptop, registry: registry,
            versionStore: store, versionsRoot: versionsRoot, weekPlans: weekPlans,
            gyms: gyms, athlete: athlete, programStore: programStore, now: { [unowned self] in now }
        )
        sync.isSessionActive = { [unowned self] in sessionActive }
        sync.onActivated = { [unowned self] in activations += 1 }
        return sync
    }

    private func edited(_ name: String, _ edit: (inout [String: Any]) -> Void) throws -> Data {
        let file = try XCTUnwrap(BundledContent.definitionFiles().first { $0.name == name })
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: file.data) as? [String: Any])
        edit(&json)
        return try JSONSerialization.data(withJSONObject: json, options: [.sortedKeys])
    }

    private func offerProgram(version: String, name: String = "Laptop edition", mutate: (inout [String: Any]) -> Void = { _ in }) throws -> FakeLaptop.Entry {
        FakeLaptop.Entry(
            kind: "programs", id: "practice-visits", version: version,
            data: try edited("practice-visits.json") { $0["version"] = version; $0["name"] = name; mutate(&$0) }
        )
    }

    private func offerPack(version: String) throws -> FakeLaptop.Entry {
        FakeLaptop.Entry(kind: "packs", id: "exercises-core", version: version, data: try edited("exercises-core.json") { $0["version"] = version })
    }

    private var liveProgram: ProgramDefinition? { registry.snapshot.program(id: "practice-visits") }

    // MARK: Pulling

    func testANewerEditionIsDownloadedVerifiedActivatedAndRestoredAtLaunch() async throws {
        laptop.entries = [try offerProgram(version: "1.2")]
        let sync = makeSync()
        let result = await sync.check()

        XCTAssertEqual(result.outcome, .activated(["program/practice-visits 1.2"]))
        XCTAssertEqual(liveProgram?.name, "Laptop edition")
        XCTAssertEqual(liveProgram?.version, DefinitionVersion("1.2"))
        XCTAssertEqual(activations, 1)
        XCTAssertEqual(sync.lastResult, result)
        XCTAssertEqual(sync.activeOriginDescription, "From your computer")
        XCTAssertEqual(laptop.requests.first?.value(forHTTPHeaderField: "Authorization"), "Bearer secret", "the publisher's token is reused")

        let relaunched = ContentRegistry()
        relaunched.registerFallback { BundledContent.snapshot() }
        ContentActivation.restoreActiveVersion(registry: relaunched, versionStore: store)
        XCTAssertEqual(relaunched.snapshot.program(id: "practice-visits")?.name, "Laptop edition")
    }

    func testOnlyDefinitionsThatAreNewerAreDownloaded() async throws {
        laptop.entries = [
            try offerProgram(version: "1.2"),
            try offerPack(version: "1.1"), // the built-in edition
        ]
        _ = await makeSync().check()
        XCTAssertEqual(laptop.paths, ["/v1/definitions", "/v1/definitions/programs/practice-visits"])
    }

    // MARK: Waiting for the training

    func testAProgramThatLeftTheAppIsWaitedForAndArrivesWithItsGymAndStartDate() async throws {
        programStore.activePlanID = "not-in-the-app"
        let sync = makeSync()
        sync.noteMissingTraining()
        XCTAssertTrue(sync.isWaitingForTraining)

        laptop.failWithNetworkError = true
        _ = await sync.check()
        XCTAssertTrue(sync.isWaitingForTraining)
        XCTAssertEqual(programStore.activePlanID, "not-in-the-app", "never swapped for another program")

        laptop.failWithNetworkError = false
        laptop.gyms = [Gym(id: "garage", name: "Garage")]
        laptop.athlete = AthleteFile(
            updatedAt: "2026-11-01T00:00:00Z", usualGym: "garage",
            programs: [.init(program: "not-in-the-app", startDate: "2026-11-02")]
        )
        let withoutProgram = await sync.check()
        XCTAssertEqual(withoutProgram.outcome, .failed("your computer did not offer your program"))
        XCTAssertTrue(sync.isWaitingForTraining)

        // A running session does not hold back what is only missing.
        sessionActive = true
        laptop.entries = [try offerProgram(version: "1") { $0["id"] = "not-in-the-app"; $0["name"] = "Mine" }]
        laptop.entries[0].id = "not-in-the-app"
        let arrived = await sync.check()

        XCTAssertFalse(sync.isWaitingForTraining, "\(arrived.outcome)")
        XCTAssertEqual(programStore.activePlanID, "not-in-the-app")
        XCTAssertEqual(registry.snapshot.program(id: "not-in-the-app")?.name, "Mine")
        XCTAssertEqual(gyms.usualGym.id, "garage")
    }

    func testAnUnpairedPhoneSaysSoAndKeepsWaiting() async {
        programStore.activePlanID = "not-in-the-app"
        laptop.athleteStatus = 401
        let sync = makeSync()
        let result = await sync.check()
        XCTAssertEqual(result.outcome, .failed("pair this phone with your computer"))
        XCTAssertTrue(sync.isWaitingForTraining)
    }

    func testAGymChosenOnThePhoneReachesTheLaptop() async {
        laptop.athlete = AthleteFile(updatedAt: "2026-11-01T00:00:00Z", usualGym: "garage")
        _ = await makeSync().check()
        gyms.setUsualGym(id: "hotel")
        _ = await makeSync().check()
        XCTAssertEqual(laptop.athlete?.usualGym, "hotel")
        XCTAssertFalse(athlete.state.unsent)
    }

    // MARK: Week plans

    func testAWeekPlanFromTheLaptopInstallsAndABadOneIsReported() async throws {
        weekPlans = WeekPlanStore(backing: InMemoryWeekPlanBacking())
        let plan = WeekPlan(
            programID: "practice-visits", weekStart: "2026-11-16", note: "Travel week",
            days: [:], daysOff: ["2026-11-20": "Flying"]
        )
        laptop.weekPlansBody = try JSONEncoder().encode([plan])
        let first = await makeSync().check()
        XCTAssertEqual(first.outcome, .activated(["week plan 2026-11-16"]))
        XCTAssertEqual(weekPlans.all, [plan])
        XCTAssertEqual(activations, 1)

        let again = await makeSync().check()
        XCTAssertEqual(again.outcome, .upToDate)
        XCTAssertEqual(activations, 1)

        var unknown = plan
        unknown.programID = "no-such-program"
        laptop.weekPlansBody = try JSONEncoder().encode([unknown])
        let refused = await makeSync().check()
        guard case .failed(let reason) = refused.outcome else { return XCTFail("\(refused.outcome)") }
        XCTAssertTrue(reason.contains("week plan 2026-11-16 refused"), reason)
        XCTAssertEqual(weekPlans.all, [plan])
    }

    // MARK: Gyms

    func testAGymEditedOfflineReachesTheLaptopAndTheLaptopsGymsReachThePhone() async throws {
        let edited = Date(timeIntervalSince1970: 1_794_900_000)
        laptop.gyms = [Gym(id: "hotel", name: "Hotel")]
        gyms.save(Gym(id: "home", name: "Home"), at: edited)
        laptop.failWithNetworkError = true
        _ = await makeSync().check()
        XCTAssertEqual(gyms.unsent.map(\.id), ["home"], "kept until the laptop answers")

        laptop.failWithNetworkError = false
        let result = await makeSync().check()
        XCTAssertEqual(result.outcome, .activated(["gyms"]))
        XCTAssertEqual(Set(laptop.gyms?.map(\.id) ?? []), ["home", "hotel"])
        XCTAssertEqual(gyms.gym(id: "hotel")?.name, "Hotel")
        XCTAssertTrue(gyms.unsent.isEmpty)

        let again = await makeSync().check()
        XCTAssertEqual(again.outcome, .upToDate)
    }

    // MARK: Never downgrade

    func testTheSameOlderOrUnversionedEditionIsNeverDownloadedOrActivated() async throws {
        for version in ["1.1", "1.1.0", "1.0", "1", "0.5"] {
            laptop.entries = [try offerProgram(version: version, name: "Stale \(version)")]
            let result = await makeSync().check()
            XCTAssertEqual(result.outcome, .upToDate, version)
        }
        XCTAssertEqual(laptop.paths, Array(repeating: "/v1/definitions", count: 5), "no file was even fetched")
        XCTAssertEqual(liveProgram?.version, DefinitionVersion("1.1"))
        XCTAssertEqual(activations, 0)
        XCTAssertNil(store.activeOverlay)
    }

    func testALaterOfferNeverPullsBackAnAlreadyActiveNewerEdition() async throws {
        laptop.entries = [try offerProgram(version: "1.3", name: "Three")]
        _ = await makeSync().check()
        laptop.entries = [try offerProgram(version: "1.2", name: "Two")]
        let result = await makeSync().check()
        XCTAssertEqual(result.outcome, .upToDate)
        XCTAssertEqual(liveProgram?.name, "Three")
    }

    // MARK: Never under a session

    func testNothingIsCheckedOrAppliedWhileASessionIsInProgress() async throws {
        laptop.entries = [try offerProgram(version: "1.2")]
        sessionActive = true
        let sync = makeSync()
        let result = await sync.check()
        XCTAssertEqual(result.outcome, .deferred)
        XCTAssertTrue(laptop.requests.isEmpty)
        XCTAssertEqual(liveProgram?.version, DefinitionVersion("1.1"))

        sessionActive = false
        let retry = await sync.check()
        XCTAssertEqual(retry.outcome, .activated(["program/practice-visits 1.2"]), "the next trigger picks it up")
    }

    func testASessionThatStartsWhileFilesAreInFlightStillBlocksTheSwap() async throws {
        laptop.entries = [try offerProgram(version: "1.2")]
        laptop.onRequest = { [unowned self] in
            if laptop.requests.count == 2 { sessionActive = true } // during the file download
        }
        let result = await makeSync().check()
        XCTAssertEqual(result.outcome, .deferred)
        XCTAssertEqual(liveProgram?.version, DefinitionVersion("1.1"))
        XCTAssertNil(store.activeOverlay)
        XCTAssertEqual(activations, 0)
    }

    // MARK: All or nothing, and silence

    func testOneBadFileRejectsTheWholeCheckSoNoOtherFileSlipsIn() async throws {
        laptop.entries = [
            try offerPack(version: "2.2"),
            try offerProgram(version: "1.2") { json in
                var schedule = json["schedule"] as? [String: Any] ?? [:]
                schedule["dateOverrides"] = ["2026-09-16": ["day": "ghost-day", "replaces": "wednesday"]]
                json["schedule"] = schedule
            },
        ]
        let result = await makeSync().check()
        guard case .failed(let reason) = result.outcome else { return XCTFail("expected a failure, got \(result.outcome)") }
        XCTAssertTrue(reason.contains("ghost-day"), reason)
        XCTAssertEqual(ContentActivation.activeDefinitions(versionStore: store)["exercise-pack/exercises-core"], DefinitionVersion("2.0"))
        XCTAssertEqual(liveProgram?.version, DefinitionVersion("1.1"))
        XCTAssertEqual(activations, 0)
        XCTAssertNil(store.activeOverlay)
        XCTAssertTrue(store.records.isEmpty)
    }

    func testAFileThatDoesNotMatchItsAdvertisedHashIsRefused() async throws {
        var entry = try offerProgram(version: "1.2")
        entry.advertisedSHA = String(repeating: "0", count: 64)
        laptop.entries = [entry]
        let result = await makeSync().check()
        guard case .failed(let reason) = result.outcome else { return XCTFail("expected a refusal, got \(result.outcome)") }
        XCTAssertTrue(reason.contains("hash"), reason)
        XCTAssertEqual(liveProgram?.version, DefinitionVersion("1.1"))
    }

    func testAFileThatIsNotTheEditionItWasOfferedAsIsRefused() async throws {
        var entry = try offerProgram(version: "1.2")
        let liar = try offerProgram(version: "1.1.1")
        entry.data = liar.data
        entry.advertisedSHA = ContentHash.hex(liar.data) // consistent hash, wrong edition
        laptop.entries = [entry]
        let result = await makeSync().check()
        guard case .failed = result.outcome else { return XCTFail("expected a refusal, got \(result.outcome)") }
        XCTAssertEqual(liveProgram?.version, DefinitionVersion("1.1"))
    }

    func testAnUnreachableOrRefusingLaptopChangesNothingAndNeverThrows() async throws {
        laptop.entries = [try offerProgram(version: "1.2")]

        laptop.failWithNetworkError = true
        let unreachable = await makeSync().check()
        guard case .failed = unreachable.outcome else { return XCTFail("unreachable") }

        laptop.failWithNetworkError = false
        laptop.indexStatus = 401
        let refused = await makeSync().check()
        guard case .failed = refused.outcome else { return XCTFail("refused token") }

        laptop.indexStatus = 200
        laptop.entries = []
        let empty = await makeSync().check()
        XCTAssertEqual(empty.outcome, .upToDate)

        XCTAssertEqual(liveProgram?.version, DefinitionVersion("1.1"))
        XCTAssertNil(store.activeOverlay)
        XCTAssertEqual(activations, 0)
    }

    func testWithoutALaptopAddressNothingIsAttempted() async {
        let sync = makeSync(endpoint: nil)
        let result = await sync.check()
        XCTAssertEqual(result.outcome, .off)
        XCTAssertTrue(laptop.requests.isEmpty)
    }

    func testAnUnreadableOfferIsSkippedNotFatal() async throws {
        var junk = try offerProgram(version: "1.2")
        junk.id = "other-program"
        junk.version = "not-a-version"
        laptop.entries = [junk, try offerProgram(version: "1.2")]
        let result = await makeSync().check()
        XCTAssertEqual(result.outcome, .activated(["program/practice-visits 1.2"]))
    }
}
