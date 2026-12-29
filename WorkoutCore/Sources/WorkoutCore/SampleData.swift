import Foundation

/// "Look around with sample data": the app shows made-up history until the
/// person leaves it.
///
/// While it is active every store that normally reads the app's saved
/// settings reads `defaults` instead, the logbook is an in-memory one, and
/// nothing is sent anywhere or written to Apple Health. It never outlives
/// the process: a relaunch is back in the person's own data.
public enum SampleData {
    private static let suiteName = "sample-data"
    private static let state = LockedState()

    private final class LockedState: @unchecked Sendable {
        private let lock = NSLock()
        private var active = false
        private var changes = 0

        func set(_ value: Bool) {
            lock.withLock {
                active = value
                changes += 1
            }
        }

        var isActive: Bool { lock.withLock { active } }
        var generation: Int { lock.withLock { changes } }
    }

    public static var isActive: Bool { state.isActive }

    /// Changes whenever sample data starts or ends, so a store that keeps
    /// what it last read knows to read again.
    static var generation: Int { state.generation }

    /// Settings of the sample only, emptied at both ends.
    nonisolated(unsafe) static let defaults = UserDefaults(suiteName: suiteName) ?? .standard

    public static func begin() {
        clear()
        state.set(true)
    }

    public static func end() {
        state.set(false)
        clear()
    }

    private static func clear() {
        UserDefaults().removePersistentDomain(forName: suiteName)
    }
}
