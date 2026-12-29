import Foundation
import WatchKit
import WorkoutCore

/// Executes phone-authored absolute-date haptic programs locally. It never
/// configures an audio session, so AirPods remain owned by the iPhone.
@MainActor
final class WatchHapticCoordinator {
    static let shared = WatchHapticCoordinator()

    typealias Now = @MainActor () -> Date
    typealias Sleep = @Sendable (TimeInterval) async -> Void
    typealias Play = @MainActor (WatchHapticSchedule.Cue) -> Void

    private var generation: String?
    private var tasks: [Task<Void, Never>] = []
    private let now: Now
    private let sleep: Sleep
    private let play: Play

    init(
        now: @escaping Now = { .now },
        sleep: @escaping Sleep = { delay in
            try? await Task.sleep(for: .seconds(delay))
        },
        play: @escaping Play = { cue in
            WKInterfaceDevice.current().play(WatchHapticCoordinator.haptic(for: cue))
        }
    ) {
        self.now = now
        self.sleep = sleep
        self.play = play
    }

    func apply(_ schedule: WatchHapticSchedule) {
        guard schedule.generation != generation else { return }
        cancel()
        generation = schedule.generation

        let now = now()
        tasks = schedule.events.compactMap { event in
            // A late application-context delivery must not burst stale taps.
            guard event.date >= now.addingTimeInterval(-0.5) else { return nil }
            if event.date <= now.addingTimeInterval(0.05) {
                play(event.cue)
                return nil
            }
            return Task { @MainActor in
                let delay = event.date.timeIntervalSince(self.now())
                if delay > 0 {
                    await sleep(delay)
                }
                guard !Task.isCancelled else { return }
                // Task scheduling is not a real-time guarantee even during a
                // workout session. Suppress a cue that woke too late instead
                // of telling the athlete the wrong phase boundary.
                guard self.now().timeIntervalSince(event.date) <= 0.5 else { return }
                play(event.cue)
            }
        }
    }

    func cancel() {
        tasks.forEach { $0.cancel() }
        tasks = []
        generation = nil
    }

    private static func haptic(for cue: WatchHapticSchedule.Cue) -> WKHapticType {
        switch cue {
        case .phase: .start
        case .countdown: .click
        case .sideSwitch: .directionUp
        case .completion: .success
        }
    }
}
