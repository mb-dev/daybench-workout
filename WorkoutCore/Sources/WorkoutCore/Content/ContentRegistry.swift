import Foundation

/// The one place runtime code reads definitions from. Holds an immutable
/// snapshot swapped atomically under a lock. Source precedence at load:
/// an activated directory version (GitHub content) beats bundled app
/// content.
public final class ContentRegistry: @unchecked Sendable {
    public struct Snapshot: Sendable {
        public let programs: [ProgramDefinition]
        public let exercises: [Exercise]
        public let exercisesByID: [String: Exercise]
        public let gyms: [Gym]
        public let source: ContentSource

        public init(
            programs: [ProgramDefinition],
            exercises: [Exercise],
            gyms: [Gym] = [],
            source: ContentSource
        ) {
            self.programs = programs
            // Name-sorted here, once — every catalog listing inherits a
            // stable display order regardless of file authoring order.
            self.exercises = exercises.sorted { $0.name < $1.name }
            self.exercisesByID = Dictionary(exercises.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            self.gyms = gyms.sorted { $0.id < $1.id }
            self.source = source
        }

        public func program(id: String) -> ProgramDefinition? {
            programs.first { $0.id == id }
        }
    }

    public static let shared: ContentRegistry = {
        let registry = ContentRegistry()
        registry.registerFallback { BundledContent.snapshot() }
        return registry
    }()

    private let lock = NSLock()
    private var current: Snapshot?
    /// The bundled content builder registered at startup.
    private var fallbackBuilder: (@Sendable () -> Snapshot)?

    public init() {}

    /// Registers the bundled content builder and (lazily) makes it the
    /// initial snapshot when nothing else has loaded.
    public func registerFallback(_ builder: @escaping @Sendable () -> Snapshot) {
        lock.lock()
        defer { lock.unlock() }
        fallbackBuilder = builder
    }

    public var snapshot: Snapshot {
        lock.lock()
        if let current {
            lock.unlock()
            return current
        }
        guard let fallbackBuilder else {
            lock.unlock()
            preconditionFailure("ContentRegistry read before any source was registered")
        }
        // Build OUTSIDE the lock. A racing double-build is benign (same
        // immutable value).
        lock.unlock()
        let built = fallbackBuilder()
        lock.lock()
        defer { lock.unlock() }
        if let current { return current }
        current = built
        return built
    }

    /// Atomically replaces the live snapshot with a validated set.
    public func activate(_ set: ContentSet, source: ContentSource) {
        let snapshot = Snapshot(
            programs: set.programs,
            exercises: set.exercises,
            gyms: set.gyms,
            source: source
        )
        lock.lock()
        defer { lock.unlock() }
        current = snapshot
    }

    /// Drops back to the fallback (tests use this to reset).
    public func reset() {
        lock.lock()
        defer { lock.unlock() }
        current = nil
    }

    // MARK: - Loading from disk

    /// Reads every .json in a directory (flat or programs/+packs/
    /// subdirectories) into the importer's (name, bytes) shape.
    public static func files(inDirectory directory: URL) throws -> [(name: String, data: Data)] {
        let fileManager = FileManager.default
        let enumerator = fileManager.enumerator(at: directory, includingPropertiesForKeys: nil)
        var files: [(name: String, data: Data)] = []
        while let url = enumerator?.nextObject() as? URL {
            guard url.pathExtension == "json" else { continue }
            files.append((name: url.lastPathComponent, data: try Data(contentsOf: url)))
        }
        return files.sorted { $0.name < $1.name }
    }
}
