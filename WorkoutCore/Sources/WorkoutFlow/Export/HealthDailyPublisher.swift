import Foundation
import Observation

/// The switch and status line behind "Send Apple Health to this laptop".
/// Off by default, needs the same laptop address as `ProgressPublisher`,
/// and shares nothing else with it: neither can stop or delay the other.
@MainActor
@Observable
public final class HealthDailyPublisher {
    public private(set) var isEnabled: Bool
    public private(set) var isRunning = false
    /// Months done and in total while a run is under way.
    public private(set) var progress: (done: Int, total: Int)?
    public private(set) var lastResult: HealthDailyResult?
    public private(set) var lastAttemptAt: Date?

    @ObservationIgnored private let source: any HealthDailySource
    @ObservationIgnored private let sync: HealthDailySync
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let endpoint: @MainActor () -> ProgressEndpoint?
    @ObservationIgnored private let now: @Sendable () -> Date

    /// What the next run has to do. Requests that arrive during a run are
    /// collected here and served by one more run after it.
    private struct Request {
        var mayAsk = false
        var rereadAll = false
        var resendAll = false
    }
    @ObservationIgnored private var waiting: Request?
    /// Bumped by the switch, so a run started before it stops.
    @ObservationIgnored private var generation = 0

    static let enabledKey = "healthDailyPublisher.enabled"

    public init(
        source: any HealthDailySource,
        transport: any ProgressTransport = URLSessionProgressTransport(),
        stateURL: URL = .applicationSupportDirectory.appending(path: "HealthDaily/state.json"),
        defaults: UserDefaults = .standard,
        endpoint: @escaping @MainActor () -> ProgressEndpoint? = { ProgressPublisher.shared.endpoint },
        now: @escaping @Sendable () -> Date = { .now },
        timeZone: @escaping @Sendable () -> TimeZone = { .current }
    ) {
        self.source = source
        self.defaults = defaults
        self.endpoint = endpoint
        self.now = now
        sync = HealthDailySync(source: source, transport: transport, stateURL: stateURL, now: now, timeZone: timeZone)
        isEnabled = defaults.bool(forKey: Self.enabledKey)
    }

    /// Turning it on asks iOS for read access and reads the whole history;
    /// turning it off stops a run at the next month.
    public func setEnabled(_ enabled: Bool) async {
        guard enabled != isEnabled else { return }
        isEnabled = enabled
        defaults.set(enabled, forKey: Self.enabledKey)
        generation += 1
        lastResult = nil
        if enabled {
            await run(Request(mayAsk: true, rereadAll: true))
        } else {
            waiting = nil
        }
    }

    /// Does nothing unless the switch is on and an address is set.
    /// - Parameter mayAsk: whether iOS may show its access sheet now if it
    ///   still has something to ask; `false` during a workout.
    public func run(mayAsk: Bool, resendAll: Bool = false) async {
        await run(Request(mayAsk: mayAsk, resendAll: resendAll))
    }

    private func run(_ request: Request) async {
        guard isEnabled else { return }
        var merged = waiting ?? Request()
        merged.mayAsk = merged.mayAsk || request.mayAsk
        merged.rereadAll = merged.rereadAll || request.rereadAll
        merged.resendAll = merged.resendAll || request.resendAll
        waiting = merged
        guard !isRunning else { return }
        isRunning = true
        defer {
            isRunning = false
            progress = nil
        }
        while let request = waiting {
            waiting = nil
            await runOnce(request)
        }
    }

    private func runOnce(_ request: Request) async {
        guard isEnabled, let target = endpoint() else { return }
        let generation = generation
        progress = nil
        do {
            if try await source.needsToAsk() {
                guard request.mayAsk else { return }
                try await source.ask()
            }
        } catch {
            var result = HealthDailyResult()
            result.failure = "Apple Health could not be asked for access"
            return record(result, generation: generation)
        }
        let result = await sync.run(
            endpoint: target, rereadAll: request.rereadAll, resendAll: request.resendAll
        ) { [weak self] done, total in
            await self?.keepGoing(generation: generation, target: target, done: done, total: total) ?? false
        }
        record(result, generation: generation)
    }

    private func keepGoing(generation: Int, target: ProgressEndpoint, done: Int, total: Int) -> Bool {
        guard generation == self.generation, endpoint() == target else { return false }
        progress = (done, total)
        return true
    }

    private func record(_ result: HealthDailyResult, generation: Int) {
        guard generation == self.generation else { return }
        lastResult = result
        lastAttemptAt = now()
    }
}
