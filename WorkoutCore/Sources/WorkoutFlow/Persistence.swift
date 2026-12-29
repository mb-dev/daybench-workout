import CoreData
import Foundation
import OSLog
import SQLite3
import SwiftData
import WorkoutCore

// Central schema — shared by both the iOS and watchOS app containers, plus
// #Preview in-memory containers, and `ScenarioDriver`'s in-memory
// container.
public let appSchema: Schema = Schema(versionedSchema: WorkoutSchemaV5.self)

private let persistenceLogger = Logger(
    subsystem: "com.moshechen.workoutapp",
    category: "Persistence"
)

/// Why the on-disk store could not be opened. Every case leaves the store
/// file exactly as it was found.
public enum StoreOpenError: Error, CustomStringConvertible {
    case appGroupUnavailable(String)
    /// The store was written by a schema this build no longer migrates.
    case unsupportedStoreVersion(found: [String], supported: [String])
    case backupFailed(underlying: Error)
    case openFailed(underlying: Error, backup: URL?)
    case modelCacheRefreshFailed(reason: String, backup: URL?)

    public var description: String {
        switch self {
        case .appGroupUnavailable(let identifier):
            "App Group container is unavailable for \(identifier). Check signing entitlements."
        case .unsupportedStoreVersion(let found, let supported):
            "The saved data is version \(found.joined(separator: ", ")); this build opens \(supported.joined(separator: ", ")). Nothing was changed."
        case .backupFailed(let underlying):
            "Could not back up the saved data before upgrading it, so the upgrade was not attempted. \(underlying)"
        case .openFailed(let underlying, let backup):
            "Could not open the saved data. "
                + (backup.map { "A copy from before the upgrade is at \($0.lastPathComponent). " } ?? "")
                + "\(underlying)"
        case .modelCacheRefreshFailed(let reason, let backup):
            "Could not prepare the saved data for upgrading. "
                + (backup.map { "A copy from before the upgrade is at \($0.lastPathComponent). " } ?? "")
                + reason
        }
    }
}

/// Reads and protects the store file without going through SwiftData.
public enum StoreFile {
    public static let fileName = "WorkoutApp.sqlite"
    public static let backupDirectoryName = "StoreBackups"
    static let sidecarSuffixes = ["", "-wal", "-shm"]

    public static var currentVersion: String { versionString(WorkoutSchemaV5.versionIdentifier) }

    public static var supportedVersions: [String] {
        WorkoutSchemaMigrationPlan.schemas.map { versionString($0.versionIdentifier) }
    }

    static func versionString(_ version: Schema.Version) -> String {
        "\(version.major).\(version.minor).\(version.patch)"
    }

    /// The schema versions the store says it was written with, or `nil`
    /// when there is no store file yet.
    public static func storedVersions(at storeURL: URL) throws -> [String]? {
        guard FileManager.default.fileExists(atPath: storeURL.path) else { return nil }
        let metadata = try NSPersistentStoreCoordinator.metadataForPersistentStore(
            ofType: NSSQLiteStoreType,
            at: storeURL,
            options: [NSReadOnlyPersistentStoreOption: true]
        )
        return metadata[NSStoreModelVersionIdentifiersKey] as? [String] ?? []
    }

    /// Copies the store and its write-ahead files into a dated folder
    /// beside it. Called only while no container has the store open.
    @discardableResult
    public static func backUp(storeAt storeURL: URL, label: String, now: Date = .now) throws -> URL {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        let directory = storeURL.deletingLastPathComponent()
            .appendingPathComponent(backupDirectoryName)
            .appendingPathComponent("\(label)-\(formatter.string(from: now))")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        for suffix in sidecarSuffixes {
            let source = URL(fileURLWithPath: storeURL.path + suffix)
            guard FileManager.default.fileExists(atPath: source.path) else { continue }
            try FileManager.default.copyItem(
                at: source,
                to: directory.appendingPathComponent(source.lastPathComponent)
            )
        }
        return directory
    }

    /// Replaces the model description cached inside the store with the one
    /// the framework writes for `schema` today.
    ///
    /// The upgrade starts from that cached description, not from the
    /// store's version stamp. Builds before the schema-freeze rule edited
    /// version 4 in place, so a phone's file can carry a cache that
    /// describes fewer columns than its tables really have, and the
    /// upgrade then finds no stage to start from. The tables and version
    /// stamp already match `schema`; only the cache is stale. The fresh
    /// cache comes from a throwaway store the framework itself creates.
    static func refreshModelCache(ofStoreAt storeURL: URL, from schema: Schema) throws {
        let scratch = FileManager.default.temporaryDirectory
            .appendingPathComponent("model-cache-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: scratch) }
        let donor = scratch.appendingPathComponent(fileName)
        do {
            let container = try ModelContainer(
                for: schema,
                configurations: ModelConfiguration(schema: schema, url: donor, cloudKitDatabase: .none)
            )
            try ModelContext(container).save()
        }

        var database: OpaquePointer?
        defer { sqlite3_close(database) }
        guard sqlite3_open_v2(storeURL.path, &database, SQLITE_OPEN_READWRITE, nil) == SQLITE_OK else {
            throw StoreOpenError.modelCacheRefreshFailed(reason: "open: \(sqliteMessage(database))", backup: nil)
        }
        let escapedDonor = donor.path.replacingOccurrences(of: "'", with: "''")
        let script = """
            ATTACH DATABASE '\(escapedDonor)' AS donor;
            BEGIN IMMEDIATE;
            DELETE FROM Z_MODELCACHE;
            INSERT INTO Z_MODELCACHE (Z_CONTENT) SELECT Z_CONTENT FROM donor.Z_MODELCACHE;
            COMMIT;
            DETACH DATABASE donor;
            """
        guard sqlite3_exec(database, script, nil, nil, nil) == SQLITE_OK else {
            let message = sqliteMessage(database)
            sqlite3_exec(database, "ROLLBACK;", nil, nil, nil)
            throw StoreOpenError.modelCacheRefreshFailed(reason: message, backup: nil)
        }
        guard sqlite3_changes(database) == 1 else {
            throw StoreOpenError.modelCacheRefreshFailed(reason: "the fresh store carried no cached model", backup: nil)
        }
    }

    private static func sqliteMessage(_ database: OpaquePointer?) -> String {
        database.flatMap { sqlite3_errmsg($0) }.map { String(cString: $0) } ?? "unknown SQLite error"
    }
}

/// Opens (and, when needed, upgrades) the store at `storeURL`.
///
/// An upgrade never starts without a fresh copy of the store beside it,
/// and a store from an unsupported version is reported, not touched.
@MainActor
public func openModelContainer(at storeURL: URL) throws -> ModelContainer {
    var backup: URL?
    if let stored = try? StoreFile.storedVersions(at: storeURL), stored != [StoreFile.currentVersion] {
        guard stored.contains(where: StoreFile.supportedVersions.contains) else {
            throw StoreOpenError.unsupportedStoreVersion(found: stored, supported: StoreFile.supportedVersions)
        }
        do {
            backup = try StoreFile.backUp(storeAt: storeURL, label: "before-v\(StoreFile.currentVersion)")
        } catch {
            throw StoreOpenError.backupFailed(underlying: error)
        }
        if let from = WorkoutSchemaMigrationPlan.schemas.first(where: {
            stored == [StoreFile.versionString($0.versionIdentifier)]
        }) {
            do {
                try StoreFile.refreshModelCache(ofStoreAt: storeURL, from: Schema(versionedSchema: from))
            } catch let error as StoreOpenError {
                guard case .modelCacheRefreshFailed(let reason, _) = error else { throw error }
                throw StoreOpenError.modelCacheRefreshFailed(reason: reason, backup: backup)
            } catch {
                throw StoreOpenError.modelCacheRefreshFailed(reason: "\(error)", backup: backup)
            }
        }
    }

    let config = ModelConfiguration(schema: appSchema, url: storeURL, cloudKitDatabase: .none)
    do {
        return try ModelContainer(
            for: appSchema,
            migrationPlan: WorkoutSchemaMigrationPlan.self,
            configurations: config
        )
    } catch {
        persistenceLogger.error("Store open failed: \(String(describing: error), privacy: .public)")
        throw StoreOpenError.openFailed(underlying: error, backup: backup)
    }
}

/// The app's and watch's shared container. Throws instead of crashing so
/// the app can show what happened while the data stays on disk.
@MainActor
public func openSharedModelContainer() throws -> ModelContainer {
    guard let appGroupURL = FileManager.default
        .containerURL(forSecurityApplicationGroupIdentifier: AppGroup.identifier)
    else {
        throw StoreOpenError.appGroupUnavailable(AppGroup.identifier)
    }
    return try openModelContainer(at: appGroupURL.appendingPathComponent(StoreFile.fileName))
}

/// Widget-safe variant: `nil` when the App Group container isn't
/// reachable or the store is not already at the current version. A widget
/// never upgrades the store — only the app does, after backing it up.
public func makeSharedModelContainerIfAvailable() -> ModelContainer? {
    guard let appGroupURL = FileManager.default
        .containerURL(forSecurityApplicationGroupIdentifier: AppGroup.identifier)
    else {
        return nil
    }
    let groupURL = appGroupURL.appendingPathComponent(StoreFile.fileName)
    guard (try? StoreFile.storedVersions(at: groupURL)) == [StoreFile.currentVersion] else { return nil }
    let config = ModelConfiguration(schema: appSchema, url: groupURL, cloudKitDatabase: .none)
    return try? ModelContainer(for: appSchema, configurations: config)
}

/// In-memory container for #Preview use. Not gated to DEBUG — `#Preview`
/// bodies are compiled (though never run) in Release builds too, so this
/// symbol has to exist there or Release won't compile.
public func makePreviewContainer() -> ModelContainer {
    let config = ModelConfiguration(schema: appSchema, isStoredInMemoryOnly: true, cloudKitDatabase: .none)
    return try! ModelContainer(for: appSchema, configurations: config)
}

/// In-memory container for headless flow driving — `ScenarioDriver` and
/// `WorkoutFlowTests` use this instead of `makePreviewContainer()` so the
/// name at call sites says what it's actually for.
public func makeInMemoryModelContainer() -> ModelContainer {
    makePreviewContainer()
}
