import Foundation

/// Activating a pulled content version and restoring it on later
/// launches. A version is immutable bytes under
/// `Application Support/WorkoutContent/versions/<hash>/`; the active
/// source is bookkeeping in `ContentVersionStore`.
///
/// Content is layered, lowest first:
/// 1. **Built-in** — the files bundled with the app.
/// 2. **Base** — a directory version activated by GitHub Connect. Its files
///    ride on top of the bundle, deduped BY FILE NAME, so a repo that
///    carries its own copy of a bundled file (this repo does) wins over the
///    bundle whatever its edition.
/// 3. **Overlay** — definitions pulled from the owner's laptop. An overlay
///    file replaces the lower copy of the same definition (kind + id) only
///    when its `DefinitionVersion` is strictly higher, and is dropped
///    otherwise: the laptop never downgrades, and an app update that ships
///    an equal or newer built-in quietly retires the overlay copy. A
///    definition no lower layer has is added.
///
/// Every activation validates the whole resulting set before anything is
/// written or made live.
public enum ContentActivation {
    public typealias File = (name: String, data: Data)

    /// In the app group where there is one, so the widget reads the same
    /// programs as the app.
    public static func versionsRoot(fileManager: FileManager = .default) -> URL {
        #if os(iOS)
        let shared = fileManager.containerURL(forSecurityApplicationGroupIdentifier: AppGroup.identifier)
        #else
        let shared: URL? = nil
        #endif
        let base = shared
            ?? (try? fileManager.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true))
            ?? fileManager.temporaryDirectory
        return base.appendingPathComponent("WorkoutContent/versions", isDirectory: true)
    }

    /// Where a recorded version is now. An app update can move the app's
    /// folders, leaving the recorded path pointing nowhere.
    static func directory(_ path: String, fileManager: FileManager = .default) -> URL {
        let recorded = URL(fileURLWithPath: path, isDirectory: true)
        if fileManager.fileExists(atPath: path) { return recorded }
        let name = recorded.lastPathComponent
        var roots = [versionsRoot(fileManager: fileManager)]
        if let support = try? fileManager.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: false) {
            roots.append(support.appendingPathComponent("WorkoutContent/versions", isDirectory: true))
        }
        return roots.map { $0.appendingPathComponent(name, isDirectory: true) }
            .first { fileManager.fileExists(atPath: $0.path) } ?? recorded
    }

    // MARK: - Base layer (GitHub)

    /// Validate → persist to disk → record → make live. All-or-nothing:
    /// a validation error throws before anything is written or recorded.
    /// An active overlay stays on top of the new base (where it is still
    /// the higher edition).
    @discardableResult
    public static func activate(
        files: [File],
        origin: String,
        registry: ContentRegistry = .shared,
        versionStore: ContentVersionStore = .shared,
        fileManager: FileManager = .default,
        versionsRoot: URL? = nil,
        now: Date = SystemClock().now()
    ) throws -> ContentVersion {
        let merged = mergingBundledFiles(into: files)
        let set = try ContentImporter.load(files: merged)

        let directory = (versionsRoot ?? Self.versionsRoot(fileManager: fileManager))
            .appendingPathComponent(set.version.combinedHash, isDirectory: true)
        try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        for file in files {
            try file.data.write(to: directory.appendingPathComponent(file.name))
        }

        let source = ContentSource.directory(path: directory.path, hash: set.version.combinedHash, origin: origin)
        versionStore.record(set.version, origin: origin, at: now)
        versionStore.setActiveSource(source)
        registry.activate(set, source: source)
        if let world = loadWorld(versionStore: versionStore), world.overlaySource != nil {
            registry.activate(world.set, source: world.source)
        }
        return set.version
    }

    // MARK: - Overlay layer (laptop)

    /// Layers newer definitions over whatever is active, persists them as an
    /// immutable version and makes the result live. Returns the new
    /// version, or `nil` when none of `files` is a strictly higher edition
    /// than what is already active (nothing changes). Throws on any
    /// validation error in the resulting whole set, before anything is
    /// written, recorded or activated.
    ///
    /// Earlier overlay definitions are kept: pulling a newer pack does not
    /// drop an already-pulled program.
    @discardableResult
    public static func activateOverlay(
        files: [File],
        origin: String,
        registry: ContentRegistry = .shared,
        versionStore: ContentVersionStore = .shared,
        fileManager: FileManager = .default,
        versionsRoot: URL? = nil,
        now: Date = SystemClock().now()
    ) throws -> ContentVersion? {
        let base = baseLayer(versionStore: versionStore).files
        let existingOverlay = overlayFiles(versionStore: versionStore)
        let current = try layering(existingOverlay, onto: base).merged
        guard try !layering(files, onto: current).effective.isEmpty else { return nil }

        let combinedOverlay = try layering(files, onto: existingOverlay).merged
        let result = try layering(combinedOverlay, onto: base)
        let set = try ContentImporter.load(files: result.merged)

        let directory = (versionsRoot ?? Self.versionsRoot(fileManager: fileManager))
            .appendingPathComponent(set.version.combinedHash, isDirectory: true)
        try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        for file in result.effective {
            try file.data.write(to: directory.appendingPathComponent(file.name))
        }

        let source = ContentSource.directory(path: directory.path, hash: set.version.combinedHash, origin: origin)
        versionStore.record(set.version, origin: origin, at: now)
        versionStore.setActiveOverlay(source)
        registry.activate(set, source: source)
        return set.version
    }

    /// Every definition in the content world that is live now (built-in,
    /// base and overlay layered), by `DefinitionHeader.key`, with its
    /// edition. What a pull compares an offered edition against.
    public static func activeDefinitions(versionStore: ContentVersionStore = .shared) -> [String: DefinitionVersion] {
        let world = (try? layering(
            overlayFiles(versionStore: versionStore),
            onto: baseLayer(versionStore: versionStore).files
        ).merged) ?? []
        return Dictionary(
            world.compactMap { file in header(of: file).map { ($0.key, $0.version) } },
            uniquingKeysWith: { first, _ in first }
        )
    }

    // MARK: - Restore

    /// Launch-time restore: if a directory version or an overlay is active,
    /// load the layered world and make it live. Any failure — deleted
    /// files, undecodable content — falls back silently to the next lower
    /// layer, ending at the registry's default source; the Connect card
    /// surfaces staleness.
    public static func restoreActiveVersion(
        registry: ContentRegistry = .shared,
        versionStore: ContentVersionStore = .shared
    ) {
        shareWithExtensions(versionStore: versionStore)
        guard let world = loadWorld(versionStore: versionStore) else { return }
        registry.activate(world.set, source: world.source)
    }

    /// Versions an earlier app kept in its own folder are copied to the
    /// shared one, where the widget can read them. A process that cannot
    /// see the old folder changes nothing.
    static func shareWithExtensions(versionStore: ContentVersionStore, fileManager: FileManager = .default) {
        guard let support = try? fileManager.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: false) else { return }
        let earlier = support.appendingPathComponent("WorkoutContent/versions", isDirectory: true)
        let root = versionsRoot(fileManager: fileManager)
        guard earlier.path != root.path else { return }
        func shared(_ source: ContentSource?) -> ContentSource? {
            guard case .directory(let path, let hash, let origin) = source,
                  path.contains("/Library/Application Support/WorkoutContent/versions/") else { return nil }
            let old = earlier.appendingPathComponent(URL(fileURLWithPath: path).lastPathComponent, isDirectory: true)
            let new = root.appendingPathComponent(old.lastPathComponent, isDirectory: true)
            guard fileManager.fileExists(atPath: old.path) else { return nil }
            if !fileManager.fileExists(atPath: new.path) {
                do {
                    try fileManager.createDirectory(at: root, withIntermediateDirectories: true)
                    try fileManager.copyItem(at: old, to: new)
                } catch {
                    return nil
                }
            }
            return .directory(path: new.path, hash: hash, origin: origin)
        }
        if let moved = shared(versionStore.activeSource) { versionStore.setActiveSource(moved) }
        if let moved = shared(versionStore.activeOverlay) { versionStore.setActiveOverlay(moved) }
    }

    // MARK: - Layering

    /// Bundled definitions join every activated set, except where the
    /// activated files already provide a file of the same name. An exercise
    /// pack the app now ships in a later edition is not held back by an
    /// activated copy: that copy may still hold exercises which have since
    /// moved to another pack.
    public static func mergingBundledFiles(into files: [File]) -> [File] {
        let bundled = BundledContent.definitionFiles()
        let shipped = Dictionary(
            bundled.compactMap { file in header(of: file).map { (file.name, $0) } },
            uniquingKeysWith: { first, _ in first }
        )
        let kept = files.filter { file in
            guard let ours = shipped[file.name], ours.kind == .pack,
                  let theirs = header(of: file) else { return true }
            return theirs.version >= ours.version
        }
        let names = Set(kept.map(\.name))
        return kept + bundled.filter { !names.contains($0.name) }
    }

    /// Lays `overlay` over `base` by definition identity. A file replaces
    /// the base copy of its (kind, id) only when its edition is strictly
    /// higher; an unseen definition is added; anything else is dropped.
    /// `effective` is the overlay files that took effect. Files that are
    /// not versioned definitions are ignored; a malformed `version` throws.
    static func layering(_ overlay: [File], onto base: [File]) throws -> (merged: [File], effective: [File]) {
        var merged = base
        var effective: [File] = []
        for file in overlay.sorted(by: { $0.name < $1.name }) {
            guard let incoming = try DefinitionHeader(data: file.data, fileName: file.name) else { continue }
            let sameDefinition = merged.indices.filter { header(of: merged[$0])?.key == incoming.key }
            let highestBelow = sameDefinition.compactMap { header(of: merged[$0])?.version }.max()
            if let highestBelow, incoming.version <= highestBelow { continue }
            for index in sameDefinition.reversed() { merged.remove(at: index) }
            merged.append(file)
            effective.removeAll { header(of: $0)?.key == incoming.key }
            effective.append(file)
        }
        return (merged, effective)
    }

    private static func header(of file: File) -> DefinitionHeader? {
        try? DefinitionHeader(data: file.data, fileName: file.name)
    }

    /// The built-in and base layers: the active directory version with the
    /// bundle riding along (and its source), or the bundle alone (source
    /// `nil`) when no directory version is active or it can no longer be
    /// loaded.
    static func baseLayer(versionStore: ContentVersionStore) -> (files: [File], source: ContentSource?) {
        if case .directory(let path, _, _) = versionStore.activeSource,
           let files = try? ContentRegistry.files(inDirectory: directory(path)),
           !files.isEmpty {
            let merged = mergingBundledFiles(into: files)
            if (try? ContentImporter.load(files: merged)) != nil {
                return (merged, versionStore.activeSource)
            }
        }
        return (BundledContent.definitionFiles(), nil)
    }

    /// The persisted overlay files; empty when none is active or readable.
    static func overlayFiles(versionStore: ContentVersionStore) -> [File] {
        guard case .directory(let path, _, _) = versionStore.activeOverlay else { return [] }
        return (try? ContentRegistry.files(inDirectory: directory(path))) ?? []
    }

    /// The layered world to make live at launch, or `nil` when only the
    /// bundle is in play (the registry's own fallback already serves it).
    private static func loadWorld(
        versionStore: ContentVersionStore
    ) -> (set: ContentSet, source: ContentSource, overlaySource: ContentSource?)? {
        let base = baseLayer(versionStore: versionStore)
        if case .directory(let path, _, let origin) = versionStore.activeOverlay,
           let overlay = try? ContentRegistry.files(inDirectory: directory(path)),
           let result = try? layering(overlay, onto: base.files),
           !result.effective.isEmpty,
           let set = try? ContentImporter.load(files: result.merged) {
            let source = ContentSource.directory(path: path, hash: set.version.combinedHash, origin: origin)
            return (set, source, source)
        }
        guard let baseSource = base.source, let set = try? ContentImporter.load(files: base.files) else { return nil }
        return (set, baseSource, nil)
    }
}
