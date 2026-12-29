import CoreData
import SwiftData
import XCTest
@testable import WorkoutCore
@testable import WorkoutFlow

/// Guards the one place a change can lose the athlete's history: the
/// on-disk schema and the upgrade into it.
final class StoreUpgradeTests: XCTestCase {
    /// `NSStoreModelVersionChecksumKey` of the shipped V4
    /// store. The frozen V4 models must reproduce it,
    /// or SwiftData will not recognise shipped stores as V4.
    private static let shippedV4Checksum = "eLbaA3/R6oBcOCxzNeDFrEZN43ew26ycJ4xBQaeD3UE="

    /// Checksum of the live (V5) models. If this fails you changed a
    /// stored property on a live `@Model`. Do not update the constant on
    /// its own: freeze the current models as a new `WorkoutSchemaVn`, add a
    /// migration stage, then record the new checksum (see Schema.swift).
    private static let liveChecksum = "I9Y92zXiwIGyE7tei1Hl2vrn4T5MujaPg5QSkpHnspY="

    @MainActor
    func testFrozenV4MatchesTheShippedStoreShape() throws {
        let url = try makeStore(schema: Schema(versionedSchema: WorkoutSchemaV4.self)) { _ in }
        XCTAssertEqual(try checksum(at: url), Self.shippedV4Checksum)
        XCTAssertEqual(try StoreFile.storedVersions(at: url), ["4.0.0"])
    }

    @MainActor
    func testLiveModelsMatchTheRecordedV5Shape() throws {
        let url = try makeStore(schema: appSchema) { _ in }
        XCTAssertEqual(try checksum(at: url), Self.liveChecksum)
        XCTAssertEqual(try StoreFile.storedVersions(at: url), [StoreFile.currentVersion])
    }

    @MainActor
    func testV4StoreUpgradesToV5KeepingEveryRowAndLeavingABackup() throws {
        let url = try makeStore(schema: Schema(versionedSchema: WorkoutSchemaV4.self)) { context in
            let session = WorkoutSchemaV4.WorkoutSession(
                planID: "monday",
                workoutName: "Monday",
                workoutCategoryRawValue: WorkoutCategory.strength.rawValue
            )
            session.isComplete = true
            let round = WorkoutSchemaV4.WorkoutRound(roundNumber: 1)
            round.session = session
            let set = WorkoutSchemaV4.LoggedSet(
                exerciseID: "dumbbell-bench-press",
                exerciseName: "Dumbbell Bench Press",
                patternID: "horizontal-push",
                pattern: "Horizontal Push",
                fields: [.number(id: LoggedSetField.repsID, label: "reps", value: 9)]
            )
            set.plannedItemID = "monday-r1-mon-a2"
            set.round = round
            context.insert(session)
            context.insert(round)
            context.insert(set)
            context.insert(WorkoutSchemaV4.SessionTargetSnapshot(
                sessionID: session.id,
                plannedItemID: "monday-r1-mon-a2",
                exerciseID: "dumbbell-bench-press"
            ))
        }

        let container = try openModelContainer(at: url)
        let context = ModelContext(container)
        let session = try XCTUnwrap(try context.fetch(FetchDescriptor<WorkoutSession>()).first)
        XCTAssertEqual(session.planID, "monday")
        XCTAssertTrue(session.isComplete)
        XCTAssertNil(session.programID)
        XCTAssertFalse(session.endedEarly)
        let set = try XCTUnwrap(session.loggedSets.first)
        XCTAssertEqual(set.reps, 9)
        XCTAssertEqual(set.plannedItemID, "monday-r1-mon-a2")
        XCTAssertNil(set.heldSeconds)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<SessionTargetSnapshot>()), 1)
        XCTAssertEqual(try StoreFile.storedVersions(at: url), [StoreFile.currentVersion])

        let backups = url.deletingLastPathComponent().appendingPathComponent(StoreFile.backupDirectoryName)
        let folders = try FileManager.default.contentsOfDirectory(atPath: backups.path)
        XCTAssertEqual(folders.count, 1)
        let copied = backups.appendingPathComponent(folders[0]).appendingPathComponent(StoreFile.fileName)
        XCTAssertEqual(try StoreFile.storedVersions(at: copied), ["4.0.0"])
    }

    @MainActor
    func testOpeningACurrentStoreTakesNoBackup() throws {
        let url = try makeStore(schema: appSchema) { _ in }
        _ = try openModelContainer(at: url)
        let backups = url.deletingLastPathComponent().appendingPathComponent(StoreFile.backupDirectoryName)
        XCTAssertFalse(FileManager.default.fileExists(atPath: backups.path))
    }

    @MainActor
    func testUnsupportedStoreVersionIsReportedAndLeftUntouched() throws {
        let url = try makeStore(schema: Schema(versionedSchema: AncientSchema.self)) { _ in }
        let before = try Data(contentsOf: url)
        XCTAssertThrowsError(try openModelContainer(at: url)) { error in
            guard case StoreOpenError.unsupportedStoreVersion(let found, _) = error else {
                return XCTFail("unexpected error \(error)")
            }
            XCTAssertEqual(found, ["2.0.0"])
        }
        XCTAssertEqual(try Data(contentsOf: url), before)
    }

    /// An upgrade case seen in real use: tables and version stamp
    /// for V4, but a cached model from before three cardio
    /// columns were added to V4 in place. Core Data starts the upgrade
    /// from that cache, finds no matching stage and refuses the store.
    @MainActor
    func testV4StoreWithAStaleCachedModelStillUpgrades() throws {
        let url = try makeStore(schema: Schema(versionedSchema: WorkoutSchemaV4.self)) { context in
            context.insert(WorkoutSchemaV4.WorkoutSession(
                planID: "monday", workoutName: "Monday",
                workoutCategoryRawValue: WorkoutCategory.strength.rawValue
            ))
        }
        let stale = try makeStore(schema: Schema([WorkoutSchemaV4.BodyWeightEntry.self], version: WorkoutSchemaV4.versionIdentifier)) { _ in }
        try sqlite(url, """
            PRAGMA wal_checkpoint(TRUNCATE); ATTACH DATABASE '\(stale.path)' AS stale;
            UPDATE Z_MODELCACHE SET Z_CONTENT = (SELECT Z_CONTENT FROM stale.Z_MODELCACHE);
            """)

        // Without the refresh the plain staged migration fails on this file.
        let probe = try temporaryDirectory().appendingPathComponent(StoreFile.fileName)
        try FileManager.default.copyItem(at: url, to: probe)
        XCTAssertThrowsError(try ModelContainer(
            for: appSchema, migrationPlan: WorkoutSchemaMigrationPlan.self,
            configurations: ModelConfiguration(schema: appSchema, url: probe, cloudKitDatabase: .none)
        ))

        let container = try openModelContainer(at: url)
        XCTAssertEqual(try ModelContext(container).fetchCount(FetchDescriptor<WorkoutSession>()), 1)
        XCTAssertEqual(try StoreFile.storedVersions(at: url), [StoreFile.currentVersion])
    }

    /// The real thing: set `WORKOUT_STORE_COPY` to a directory holding a
    /// copy of the phone's `WorkoutApp.sqlite` (scripts/pull-data.py). The
    /// copy itself is upgraded, exactly as the app does on launch.
    @MainActor
    func testRealStoreRowsSurviveTheUpgrade() throws {
        guard let source = ProcessInfo.processInfo.environment["WORKOUT_STORE_COPY"] else {
            throw XCTSkip("WORKOUT_STORE_COPY not set")
        }
        let directory = try temporaryDirectory()
        for suffix in StoreFile.sidecarSuffixes {
            let from = URL(fileURLWithPath: source).appendingPathComponent(StoreFile.fileName + suffix)
            guard FileManager.default.fileExists(atPath: from.path) else { continue }
            try FileManager.default.copyItem(at: from, to: directory.appendingPathComponent(from.lastPathComponent))
        }
        let url = directory.appendingPathComponent(StoreFile.fileName)
        let before = try rowCounts(at: url)
        XCTAssertGreaterThan(before["ZWORKOUTSESSION"] ?? 0, 0)

        let container = try openModelContainer(at: url)
        XCTAssertEqual(try StoreFile.storedVersions(at: url), [StoreFile.currentVersion])
        let context = ModelContext(container)
        let sessions = try context.fetch(FetchDescriptor<WorkoutSession>())
        XCTAssertEqual(sessions.count, before["ZWORKOUTSESSION"])
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<LoggedSet>()), before["ZLOGGEDSET"])
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<WorkoutRound>()), before["ZWORKOUTROUND"])
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<CardioSessionLog>()), before["ZCARDIOSESSIONLOG"])
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<BodyWeightEntry>()), before["ZBODYWEIGHTENTRY"])
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<WorkoutActivityTiming>()), before["ZWORKOUTACTIVITYTIMING"])
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<SessionTargetSnapshot>()), before["ZSESSIONTARGETSNAPSHOT"])
        // Every stored plan still decodes; every set is still attached and
        // still reads its fields; new columns start empty.
        let withPlanData = sessions.filter { $0.planData != nil }
        XCTAssertEqual(withPlanData.filter { $0.plan != nil }.count, withPlanData.count)
        let sets = sessions.flatMap(\.loggedSets)
        XCTAssertEqual(sets.count, before["ZLOGGEDSET"])
        XCTAssertTrue(sets.allSatisfy { !$0.fields.isEmpty || $0.isTempoEntry })
        XCTAssertTrue(sessions.allSatisfy { $0.programID == nil && !$0.endedEarly })
        XCTAssertEqual(try rowCounts(at: url), before)
    }

    // MARK: - Helpers

    enum AncientSchema: VersionedSchema {
        static let versionIdentifier = Schema.Version(2, 0, 0)
        static var models: [any PersistentModel.Type] { [Relic.self] }

        @Model
        final class Relic {
            var name: String = ""
            init() {}
        }
    }

    private func temporaryDirectory() throws -> URL {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        return directory
    }

    @MainActor
    private func makeStore(schema: Schema, fill: (ModelContext) throws -> Void) throws -> URL {
        let url = try temporaryDirectory().appendingPathComponent(StoreFile.fileName)
        let configuration = ModelConfiguration(schema: schema, url: url, cloudKitDatabase: .none)
        let container = try ModelContainer(for: schema, configurations: configuration)
        let context = ModelContext(container)
        try fill(context)
        try context.save()
        return url
    }

    private func checksum(at url: URL) throws -> String? {
        let metadata = try NSPersistentStoreCoordinator.metadataForPersistentStore(
            ofType: NSSQLiteStoreType, at: url, options: [NSReadOnlyPersistentStoreOption: true]
        )
        return metadata["NSStoreModelVersionChecksumKey"] as? String
    }

    private static let dataTables = ["ZWORKOUTSESSION", "ZLOGGEDSET", "ZWORKOUTROUND", "ZCARDIOSESSIONLOG",
                                     "ZBODYWEIGHTENTRY", "ZWORKOUTACTIVITYTIMING", "ZSESSIONTARGETSNAPSHOT"]

    @discardableResult
    private func sqlite(_ url: URL, _ sql: String) throws -> String {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/sqlite3")
        process.arguments = ["-bail", url.path, sql]
        let pipe = Pipe()
        let errors = Pipe()
        process.standardOutput = pipe
        process.standardError = errors
        try process.run()
        let output = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        let errorText = String(decoding: errors.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        process.waitUntilExit()
        XCTAssertEqual(process.terminationStatus, 0, errorText)
        return output
    }

    private func rowCounts(at url: URL) throws -> [String: Int] {
        let sql = Self.dataTables.map { "select '\($0)', count(*) from \($0);" }.joined()
        var counts: [String: Int] = [:]
        for line in try sqlite(url, sql).split(separator: "\n") {
            let parts = line.split(separator: "|")
            if parts.count == 2, let count = Int(parts[1]) { counts[String(parts[0])] = count }
        }
        return counts
    }
}
