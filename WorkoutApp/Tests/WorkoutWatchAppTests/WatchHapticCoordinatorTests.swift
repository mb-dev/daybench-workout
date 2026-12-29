import XCTest
import WorkoutCore
@testable import WorkoutWatchApp

@MainActor
final class WatchHapticCoordinatorTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 10_000)

    func testApplyPlaysCurrentCueAndDropsStaleCue() async {
        var played: [WatchHapticSchedule.Cue] = []
        let coordinator = WatchHapticCoordinator(
            now: { self.now },
            play: { played.append($0) }
        )

        coordinator.apply(schedule(
            generation: "phase-1",
            events: [
                .init(date: now.addingTimeInterval(-1), cue: .countdown),
                .init(date: now, cue: .phase),
            ]
        ))

        XCTAssertEqual(played, [.phase])
    }

    func testDuplicateGenerationDoesNotReplayImmediateCue() async {
        var played: [WatchHapticSchedule.Cue] = []
        let coordinator = WatchHapticCoordinator(
            now: { self.now },
            play: { played.append($0) }
        )
        let program = schedule(
            generation: "phase-1",
            events: [.init(date: now, cue: .phase)]
        )

        coordinator.apply(program)
        coordinator.apply(program)

        XCTAssertEqual(played, [.phase])
    }

    func testNewGenerationCancelsPendingCuesFromPreviousGeneration() async {
        var played: [WatchHapticSchedule.Cue] = []
        let oldSleepStarted = expectation(description: "Old generation began waiting")
        let oldCueDidPlay = expectation(description: "Cancelled old cue did not play")
        oldCueDidPlay.isInverted = true

        let coordinator = WatchHapticCoordinator(
            now: { self.now },
            sleep: { _ in
                oldSleepStarted.fulfill()
                try? await Task.sleep(for: .seconds(0.2))
            },
            play: { cue in
                played.append(cue)
                if cue == .completion {
                    oldCueDidPlay.fulfill()
                }
            }
        )
        coordinator.apply(schedule(
            generation: "old",
            events: [.init(date: now.addingTimeInterval(10), cue: .completion)]
        ))
        await fulfillment(of: [oldSleepStarted], timeout: 1)

        coordinator.apply(schedule(
            generation: "new",
            events: [.init(date: now, cue: .sideSwitch)]
        ))

        await fulfillment(of: [oldCueDidPlay], timeout: 0.3)
        XCTAssertEqual(played, [.sideSwitch])
    }

    func testCancelPreventsPendingCue() async {
        var played: [WatchHapticSchedule.Cue] = []
        let sleepStarted = expectation(description: "Cue began waiting")
        let cueDidPlay = expectation(description: "Cancelled cue did not play")
        cueDidPlay.isInverted = true

        let coordinator = WatchHapticCoordinator(
            now: { self.now },
            sleep: { _ in
                sleepStarted.fulfill()
                try? await Task.sleep(for: .seconds(0.2))
            },
            play: { cue in
                played.append(cue)
                cueDidPlay.fulfill()
            }
        )
        coordinator.apply(schedule(
            generation: "phase-1",
            events: [.init(date: now.addingTimeInterval(10), cue: .completion)]
        ))
        await fulfillment(of: [sleepStarted], timeout: 1)

        coordinator.cancel()

        await fulfillment(of: [cueDidPlay], timeout: 0.3)
        XCTAssertTrue(played.isEmpty)
    }

    func testScheduledCuesPlayInProgramOrder() async {
        var played: [WatchHapticSchedule.Cue] = []
        let allCuesPlayed = expectation(description: "All scheduled cues played")
        allCuesPlayed.expectedFulfillmentCount = 3
        let coordinator = WatchHapticCoordinator(
            now: { self.now },
            sleep: { delay in
                // Preserve the coordinator's relative ordering without making
                // the test wait for real workout-length deadlines.
                try? await Task.sleep(for: .seconds(delay / 100))
            },
            play: { cue in
                played.append(cue)
                allCuesPlayed.fulfill()
            }
        )

        coordinator.apply(schedule(
            generation: "tempo",
            events: [
                .init(date: now.addingTimeInterval(10), cue: .phase),
                .init(date: now.addingTimeInterval(20), cue: .countdown),
                .init(date: now.addingTimeInterval(30), cue: .completion),
            ]
        ))

        await fulfillment(of: [allCuesPlayed], timeout: 1)
        XCTAssertEqual(played, [.phase, .countdown, .completion])
    }

    func testCueThatWakesLateIsSuppressed() async {
        var clockReads = [now, now, now.addingTimeInterval(2)]
        var played: [WatchHapticSchedule.Cue] = []
        let coordinator = WatchHapticCoordinator(
            now: { clockReads.removeFirst() },
            sleep: { _ in },
            play: { played.append($0) }
        )

        coordinator.apply(schedule(
            generation: "late",
            events: [.init(date: now.addingTimeInterval(1), cue: .completion)]
        ))
        await Task.yield()

        XCTAssertTrue(played.isEmpty)
    }

    func testScheduleMustBelongToTheActivePhoneWorkout() {
        let matching = schedule(generation: "matching", events: [])
        let stale = WatchHapticSchedule(
            sessionID: "old-session",
            generation: "stale",
            events: []
        )

        XCTAssertTrue(HeartRateBroadcastViewModel.shouldApplyHapticSchedule(
            matching,
            activePhoneSessionID: "session",
            state: .broadcasting
        ))
        XCTAssertFalse(HeartRateBroadcastViewModel.shouldApplyHapticSchedule(
            stale,
            activePhoneSessionID: "session",
            state: .broadcasting
        ))
        XCTAssertFalse(HeartRateBroadcastViewModel.shouldApplyHapticSchedule(
            matching,
            activePhoneSessionID: "session",
            state: .idle
        ))
    }

    private func schedule(
        generation: String,
        events: [WatchHapticSchedule.Event]
    ) -> WatchHapticSchedule {
        WatchHapticSchedule(
            sessionID: "session",
            generation: generation,
            events: events
        )
    }
}
