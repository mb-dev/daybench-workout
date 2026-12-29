import Foundation

/// Where the active definitions came from. `bundled` is the app-bundle
/// content; `directory` is an imported version on disk (GitHub
/// activations land there).
public enum ContentSource: Codable, Equatable, Sendable {
    case bundled(hash: String)
    case directory(path: String, hash: String, origin: String)

    public var hash: String? {
        switch self {
        case .bundled(let hash): hash
        case .directory(_, let hash, _): hash
        }
    }
}

/// Content-version bookkeeping — deliberately NOT `ProgramProgressStore`
/// (that's athlete progress; this is content infrastructure the session
/// stamps of the versioning design will reference). Records every
/// version ever imported and which source is active.
public final class ContentVersionStore: @unchecked Sendable {
    public struct Record: Codable, Equatable, Sendable {
        public var version: ContentVersion
        public var origin: String
        public var importedAt: Date

        public init(version: ContentVersion, origin: String, importedAt: Date) {
            self.version = version
            self.origin = origin
            self.importedAt = importedAt
        }
    }

    static let versionsKey = "contentVersions.v1"
    static let activeSourceKey = "activeContentSource.v1"
    static let activeOverlayKey = "activeContentOverlay.v1"

    private let fixedDefaults: UserDefaults?
    private var defaults: UserDefaults { fixedDefaults ?? AppGroup.defaults }
    private let lock = NSLock()

    public static let shared = ContentVersionStore()

    public init(defaults: UserDefaults? = nil) {
        fixedDefaults = defaults
    }

    public var records: [Record] {
        lock.lock()
        defer { lock.unlock() }
        guard let data = defaults.data(forKey: Self.versionsKey) else { return [] }
        return (try? JSONDecoder().decode([Record].self, from: data)) ?? []
    }

    /// Records a version once — importing identical bytes twice is a
    /// no-op (returns false).
    @discardableResult
    public func record(_ version: ContentVersion, origin: String, at date: Date) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        var current: [Record] = []
        if let data = defaults.data(forKey: Self.versionsKey) {
            current = (try? JSONDecoder().decode([Record].self, from: data)) ?? []
        }
        guard !current.contains(where: { $0.version.combinedHash == version.combinedHash }) else {
            return false
        }
        current.append(Record(version: version, origin: origin, importedAt: date))
        if let data = try? JSONEncoder().encode(current) {
            defaults.set(data, forKey: Self.versionsKey)
        }
        return true
    }

    public var activeSource: ContentSource? {
        lock.lock()
        defer { lock.unlock() }
        guard let data = defaults.data(forKey: Self.activeSourceKey) else { return nil }
        return try? JSONDecoder().decode(ContentSource.self, from: data)
    }

    public func setActiveSource(_ source: ContentSource) {
        lock.lock()
        defer { lock.unlock() }
        if let data = try? JSONEncoder().encode(source) {
            defaults.set(data, forKey: Self.activeSourceKey)
        }
    }

    /// The overlay layered over the active source: newer editions of
    /// individual definitions pulled from the owner's laptop. It never
    /// replaces `activeSource` — a GitHub activation and a laptop pull
    /// coexist, and the higher edition of each definition wins (see
    /// `ContentActivation`).
    public var activeOverlay: ContentSource? {
        lock.lock()
        defer { lock.unlock() }
        guard let data = defaults.data(forKey: Self.activeOverlayKey) else { return nil }
        return try? JSONDecoder().decode(ContentSource.self, from: data)
    }

    public func setActiveOverlay(_ source: ContentSource) {
        lock.lock()
        defer { lock.unlock() }
        if let data = try? JSONEncoder().encode(source) {
            defaults.set(data, forKey: Self.activeOverlayKey)
        }
    }
}
