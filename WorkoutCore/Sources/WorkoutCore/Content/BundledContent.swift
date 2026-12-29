import Foundation

/// The bundled default content source: repo-authored JSON files copied
/// into the app bundle and loaded through the same importer used for
/// activated content versions.
public enum BundledContent {
    /// The registry's fallback: every bundled definition file imported
    /// through the one pipeline. The force-try is honest: all of this
    /// content ships compiled/bundled and is pinned by tests; if it
    /// can't load, the app has no content at all.
    public static func snapshot() -> ContentRegistry.Snapshot {
        // swiftlint:disable:next force_try
        let set = try! ContentImporter.load(files: definitionFiles())
        return ContentRegistry.Snapshot(
            programs: set.programs,
            exercises: set.exercises,
            gyms: set.gyms,
            source: .bundled(hash: set.version.combinedHash)
        )
    }

    /// The files the app starts from: the bundled ones. In a debug build,
    /// `WORKOUT_CONTENT_DIR` may name a data folder to lay over them, so
    /// tests and tools can run on an athlete's own definitions.
    public static func definitionFiles() -> [(name: String, data: Data)] {
        #if DEBUG
        let path = ProcessInfo.processInfo.environment["WORKOUT_CONTENT_DIR"] ?? ""
        if !path.isEmpty {
            // swiftlint:disable:next force_try
            return try! files(withDataFolder: URL(fileURLWithPath: path))
        }
        #endif
        return bundledFiles()
    }

    /// The bundled definitions with a data folder's (`definitions/programs`,
    /// `definitions/packs`, `gyms`) laid over them.
    public static func files(withDataFolder folder: URL) throws -> [(name: String, data: Data)] {
        let definitions = folder.appendingPathComponent("definitions")
        let added = (try? ContentRegistry.files(inDirectory: definitions)) ?? []
        let merged = try ContentActivation.layering(added, onto: bundledFiles()).merged
        // Only the gyms themselves, not the earlier versions kept beside them.
        let gymsFolder = folder.appendingPathComponent("gyms")
        let gyms = (try? FileManager.default.contentsOfDirectory(at: gymsFolder, includingPropertiesForKeys: nil)) ?? []
        return merged + gyms
            .filter { $0.pathExtension == "json" }
            .compactMap { url in (try? Data(contentsOf: url)).map { (name: "gym-\(url.lastPathComponent)", data: $0) } }
    }

    /// Every .json under the package's bundled content directory — the
    /// zero-setup starter definitions shipped inside the app.
    public static func bundledFiles() -> [(name: String, data: Data)] {
        guard let directory = Bundle.module.url(forResource: "Bundled", withExtension: nil) else {
            return []
        }
        return (try? ContentRegistry.files(inDirectory: directory)) ?? []
    }
}
