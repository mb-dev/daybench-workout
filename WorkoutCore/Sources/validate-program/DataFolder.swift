import Foundation
import WorkoutCore

/// The athlete's data folder, where their programs, private packs, gyms and
/// athlete file live. Without `--log` it is `~/workout-progress`, when that
/// has definitions.
struct DataFolder {
    let url: URL
    let athlete: AthleteFile?

    /// `nil` checks against the built-in content alone.
    static func open(_ path: String?) -> DataFolder? {
        let url = URL(fileURLWithPath: ((path ?? "~/workout-progress") as NSString).expandingTildeInPath)
        if let path, !FileManager.default.fileExists(atPath: url.path) { fail("no log folder at \(path)") }
        let athlete = (try? Data(contentsOf: url.appendingPathComponent("athlete.json")))
            .flatMap { try? JSONDecoder().decode(AthleteFile.self, from: $0) }
        let hasDefinitions = FileManager.default.fileExists(atPath: url.appendingPathComponent("definitions").path)
        guard path != nil || hasDefinitions else { return nil }
        return DataFolder(url: url, athlete: athlete)
    }

    /// Makes its definitions, over the built-in ones, what every check sees.
    func activate() {
        do {
            let set = try ContentImporter.load(files: BundledContent.files(withDataFolder: url))
            ContentRegistry.shared.activate(set, source: .bundled(hash: set.version.combinedHash))
        } catch let error as ContentValidationError {
            fail("the data folder's definitions: \(error.description)")
        } catch {
            fail("the data folder's definitions: \(error)")
        }
    }

    /// The program in effect on `date`.
    func program(on date: Date) -> String? {
        let entries = (athlete?.programs ?? [])
            .compactMap { entry in entry.start().map { (entry.program, $0) } }
            .sorted { $0.1 < $1.1 }
        return (entries.last { $0.1 <= date } ?? entries.first)?.0
    }
}
