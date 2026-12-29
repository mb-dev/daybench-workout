import Foundation
#if canImport(Observation)
import Observation
#endif

/// The athlete's own moves of sessions between dates ("do Friday's
/// session today"). A plan, never a record: it only changes which day a
/// date offers. Nothing is logged, skipped or counted because of it.
@Observable
public final class WeekScheduleStore: @unchecked Sendable {
    public static let shared = WeekScheduleStore()
    static let key = "weekSchedule.v1"

    private let fixedDefaults: UserDefaults?
    private var defaults: UserDefaults { fixedDefaults ?? AppGroup.defaults }
    /// Bumped on every change so `@Observable` sees writes to defaults.
    private var revision = 0

    /// The App Group suite, because the home-screen widget resolves the
    /// day's plan too.
    public init(defaults: UserDefaults? = nil) {
        fixedDefaults = defaults
    }

    private func load() -> [String: String] {
        guard let data = defaults.data(forKey: Self.key),
              let moves = try? JSONDecoder().decode([String: String].self, from: data) else { return [:] }
        return moves
    }

    private static func key(_ programID: String, _ dateKey: String) -> String { "\(programID)|\(dateKey)" }

    /// The day moved onto `dateKey` (`yyyy-MM-dd`), if any.
    public func dayID(for programID: String, dateKey: String) -> String? {
        _ = revision
        return load()[Self.key(programID, dateKey)]
    }

    /// Sets or clears (`nil`) the day for each date, and drops moves for
    /// dates before `oldestKeptDateKey`.
    public func set(_ changes: [String: String?], for programID: String, oldestKeptDateKey: String) {
        var moves = load()
        for (dateKey, dayID) in changes {
            moves[Self.key(programID, dateKey)] = dayID
        }
        moves = moves.filter { entry in
            guard let dateKey = entry.key.split(separator: "|").last else { return false }
            return String(dateKey) >= oldestKeptDateKey
        }
        defaults.set(try? JSONEncoder().encode(moves), forKey: Self.key)
        revision += 1
    }
}
