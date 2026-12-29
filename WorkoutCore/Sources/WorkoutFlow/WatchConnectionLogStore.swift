import Foundation
import WorkoutCore

/// Keeps each workout's `WatchConnectionLog` in one small JSON file beside
/// the logbook, keyed by session id. Deliberately not a logbook column: it
/// is a diagnostic about the device link, not a fact about the training.
public struct WatchConnectionLogStore: Sendable {
    public static let shared = WatchConnectionLogStore(
        url: ((try? FileManager.default.url(
            for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true
        )) ?? FileManager.default.temporaryDirectory)
            .appendingPathComponent("WatchConnectionLogs.json")
    )

    let url: URL

    public init(url: URL) {
        self.url = url
    }

    public func log(for sessionID: String) -> WatchConnectionLog? {
        all()[sessionID]
    }

    public func save(_ log: WatchConnectionLog, for sessionID: String) {
        guard !sessionID.isEmpty else { return }
        var logs = all()
        logs[sessionID] = log
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        guard let data = try? encoder.encode(logs) else { return }
        try? data.write(to: url, options: .atomic)
    }

    private func all() -> [String: WatchConnectionLog] {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let data = try? Data(contentsOf: url) else { return [:] }
        return (try? decoder.decode([String: WatchConnectionLog].self, from: data)) ?? [:]
    }
}
