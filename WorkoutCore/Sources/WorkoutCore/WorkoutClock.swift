import Foundation

/// The single seam every flow-layer type reads "now" through — production
/// code gets `SystemClock` (wall time); `ScenarioDriver` and unit tests get
/// a clock they control, so a whole simulated year can run without a single
/// real wall-clock second elapsing. Anything that stamps a date (a logged
/// set's timestamp, a session's `startedAt`, a program start date) should
/// take a `WorkoutClock` rather than reading `Date()`/`Date.now` directly —
/// that's what makes it possible to drive those flows deterministically.
///
/// `sleep(seconds:)` is the same seam for engine pacing: every engine loop
/// that waits (rest/timed tickers, tempo phase countdowns, the
/// announcement grace) sleeps through its injected clock, so a test can
/// drain hours of countdown by advancing a `ManualClock` instead of
/// burning wall time. Real-hardware waits (speech synthesis settling,
/// HealthKit session preparation) are NOT engine time and stay on real
/// `Task.sleep`.
public protocol WorkoutClock: Sendable {
    func now() -> Date
    /// Suspends until this clock's time has moved `seconds` past the
    /// moment of the call — wall time for `SystemClock`, an explicit
    /// `advance`/`set` for `ManualClock`. Throws `CancellationError`
    /// when the surrounding task is cancelled, like `Task.sleep`.
    func sleep(seconds: TimeInterval) async throws
}

/// The real clock — `Date()` on every call. This is the only production
/// call site allowed to construct a bare `Date()` for "now" in the flow
/// layer; everything else reads through an injected `WorkoutClock`.
public struct SystemClock: WorkoutClock {
    public init() {}
    public func now() -> Date { Date() }

    public func sleep(seconds: TimeInterval) async throws {
        guard seconds > 0 else { return }
        try await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
    }
}

/// A clock a test/driver moves by hand — `now()` never changes on its own.
/// `advance(by:)`/`set(_:)` are the only ways time passes, which is what
/// lets a full-year scenario walk run in milliseconds of real wall time
/// instead of 365 real days. A pending `sleep` suspends until an
/// `advance`/`set` carries the clock past its deadline, so an engine loop
/// ticking on this clock is driven — never raced — by the test.
public final class ManualClock: WorkoutClock, @unchecked Sendable {
    private struct Sleeper {
        let id: UUID
        let deadline: Date
        let continuation: CheckedContinuation<Void, Error>
    }

    private var current: Date
    private var sleepers: [Sleeper] = []
    private let lock = NSLock()

    public init(now: Date) {
        self.current = now
    }

    public func now() -> Date {
        lock.lock()
        defer { lock.unlock() }
        return current
    }

    public func set(_ date: Date) {
        _ = moveTime { _ in date }
    }

    @discardableResult
    public func advance(by seconds: TimeInterval) -> Date {
        moveTime { $0.addingTimeInterval(seconds) }
    }

    public func sleep(seconds: TimeInterval) async throws {
        let id = UUID()
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                lock.lock()
                guard !Task.isCancelled else {
                    lock.unlock()
                    continuation.resume(throwing: CancellationError())
                    return
                }
                let deadline = current.addingTimeInterval(seconds)
                guard deadline > current else {
                    lock.unlock()
                    continuation.resume()
                    return
                }
                sleepers.append(Sleeper(id: id, deadline: deadline, continuation: continuation))
                lock.unlock()
            }
        } onCancel: {
            lock.lock()
            let cancelled = sleepers.filter { $0.id == id }
            sleepers.removeAll { $0.id == id }
            lock.unlock()
            cancelled.forEach { $0.continuation.resume(throwing: CancellationError()) }
        }
    }

    /// Mutation and due-sleeper collection happen under one lock hold,
    /// so two racing moves can never compute from the same stale time;
    /// resumes happen outside it, so a woken sleeper re-registering
    /// can't deadlock.
    private func moveTime(_ transform: (Date) -> Date) -> Date {
        lock.lock()
        current = transform(current)
        let target = current
        let due = sleepers.filter { $0.deadline <= target }
        sleepers.removeAll { $0.deadline <= target }
        lock.unlock()
        // Earliest deadline resumes first, so two sleeps racing on the
        // same advance wake in engine order, not registration order.
        due.sorted { $0.deadline < $1.deadline }.forEach { $0.continuation.resume() }
        return target
    }
}
