import Foundation

/// The one shared App Group identifier for this app family (phone, watch,
/// and — once its own entitlement is registered, see `project.yml`'s
/// `WorkoutWidgets` target — the widget extension). Centralized here so
/// every target that needs to open the shared SwiftData store
/// (`WorkoutFlow.makeSharedModelContainer()`) or a shared `UserDefaults`
/// suite (`UserDefaultsProgramProgressBacking`) reads the exact same
/// string instead of three near-copies drifting apart.
public enum AppGroup {
    public static let identifier = "group.com.moshechen.workoutapp"
}

public extension AppGroup {
    /// The saved settings the app and its widget share, or the sample's own
    /// while sample data is showing.
    static var defaults: UserDefaults {
        SampleData.isActive ? SampleData.defaults : shared
    }

    // `UserDefaults` is documented as thread-safe.
    nonisolated(unsafe) private static let shared = UserDefaults(suiteName: identifier) ?? .standard

    /// The same for settings only the app itself reads.
    static var appDefaults: UserDefaults {
        SampleData.isActive ? SampleData.defaults : .standard
    }
}
