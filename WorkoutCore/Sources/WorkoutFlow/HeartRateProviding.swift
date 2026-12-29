import Foundation

/// Seam for live heart-rate consumption during a timed exercise session
/// activity. Production (iPhone) wraps whatever's already receiving
/// watch-mirrored/HealthKit samples; `ScenarioDriver` and unit tests
/// inject synthetic values via `record(bpm:)`. A session with no
/// provider set (`SessionViewModel.heartRateProvider == nil`) still runs
/// end to end — the countdown just has no live number, and the user can
/// still enter an average manually at session end.
@MainActor
public protocol HeartRateProviding: AnyObject {
    var currentHeartRate: Double? { get }
}

/// Trivial in-memory `HeartRateProviding` for `ScenarioDriver` and tests —
/// set `currentHeartRate` directly to simulate a live sample arriving.
@MainActor
public final class SyntheticHeartRateProvider: HeartRateProviding {
    public var currentHeartRate: Double?

    public init(currentHeartRate: Double? = nil) {
        self.currentHeartRate = currentHeartRate
    }
}
