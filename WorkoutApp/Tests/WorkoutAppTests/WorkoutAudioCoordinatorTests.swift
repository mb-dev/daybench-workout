import AVFoundation
import XCTest
import WorkoutFlow
@testable import WorkoutApp

final class WorkoutAudioCoordinatorTests: XCTestCase {
    /// Rendering is deterministic and doesn't touch RemoteIO. This catches a
    /// malformed WAV header or empty phase without making simulator audio
    /// hardware part of the unit-test contract.
    @MainActor
    func testTempoTrackRendersCompletePCMFileWithoutOpeningAudioHardware() throws {
        let audio = PhoneWorkoutAudioCoordinator()
        let data = try XCTUnwrap(audio.renderTempoTrack(duration: 1.25))
        XCTAssertEqual(String(data: data.prefix(4), encoding: .ascii), "RIFF")
        XCTAssertEqual(String(data: data.dropFirst(8).prefix(4), encoding: .ascii), "WAVE")
        XCTAssertGreaterThan(data.count, 44)
    }

    @MainActor
    func testAbsoluteCueDatesPreserveFractionalAlignment() throws {
        let audio = PhoneWorkoutAudioCoordinator()
        let now = Date(timeIntervalSince1970: 1_000)
        let schedule = TempoAudioSchedule(
            generation: "run",
            phaseStartedAt: now.addingTimeInterval(0.25),
            deadline: now.addingTimeInterval(1.25),
            cues: [
                .init(date: now.addingTimeInterval(0.25), kind: .phase),
                .init(date: now.addingTimeInterval(1.25), kind: .completion),
            ],
            coverageEndsAt: now.addingTimeInterval(1.35)
        )

        let samples = pcmSamples(try XCTUnwrap(audio.renderTempoTrack(schedule: schedule, now: now)))
        let firstClick = 11_025 // 0.25 × 44,100
        XCTAssertTrue(samples[..<10_500].allSatisfy { $0 == 0 })
        XCTAssertTrue(samples[firstClick..<(firstClick + 1_000)].contains { $0 != 0 })
    }

    @MainActor
    func testLateCueIsDroppedInsteadOfBurstingAtPlaybackStart() throws {
        let audio = PhoneWorkoutAudioCoordinator()
        let now = Date(timeIntervalSince1970: 2_000)
        let schedule = TempoAudioSchedule(
            generation: "recovery",
            phaseStartedAt: now.addingTimeInterval(-2),
            deadline: now.addingTimeInterval(1),
            cues: [
                .init(date: now.addingTimeInterval(-1), kind: .countdown),
                .init(date: now.addingTimeInterval(0.25), kind: .countdown),
            ],
            coverageEndsAt: now.addingTimeInterval(0.4)
        )

        let samples = pcmSamples(try XCTUnwrap(audio.renderTempoTrack(schedule: schedule, now: now)))
        XCTAssertTrue(samples[..<10_500].allSatisfy { $0 == 0 })
        XCTAssertTrue(samples[11_025...].contains { $0 != 0 })
    }

    @MainActor
    func testComingBackFromAVideoBringsTheSoundBack() {
        let audio = PhoneWorkoutAudioCoordinator()
        // The video began, and nothing says that it ended.
        audio.handleInterruption(Notification(
            name: AVAudioSession.interruptionNotification,
            userInfo: [AVAudioSessionInterruptionTypeKey: AVAudioSession.InterruptionType.began.rawValue]
        ))
        XCTAssertEqual(audio.status, .interrupted)
        audio.returnToForeground()
        XCTAssertEqual(audio.status, .ready)
    }

    @MainActor
    func testComingBackDoesNotStartTheSpeakerAfterHeadphonesWentAway() {
        let audio = PhoneWorkoutAudioCoordinator()
        audio.handleRouteChange(Notification(
            name: AVAudioSession.routeChangeNotification,
            userInfo: [AVAudioSessionRouteChangeReasonKey: AVAudioSession.RouteChangeReason.oldDeviceUnavailable.rawValue]
        ))
        audio.returnToForeground()
        XCTAssertEqual(audio.status, .routePaused)
    }

    @MainActor
    func testExpiredTimelineNotifiesEngineOnlyOnceWhenEngineRepublishesIt() {
        let audio = PhoneWorkoutAudioCoordinator()
        let expired = TempoAudioSchedule(
            generation: "finished-left-side",
            phaseStartedAt: .distantPast,
            deadline: .distantPast,
            cues: [],
            coverageEndsAt: .distantPast
        )
        var notifications = 0
        audio.setTempoTimelineEndedHandler {
            notifications += 1
            // SessionEngine.tick() republishes its derived schedule before
            // this callback returns. Reproduce that re-entrant handoff, but
            // cap it so a regression fails deterministically instead of
            // overflowing the test process's stack.
            if notifications < 3 {
                audio.updateTempoAudio(expired)
            }
        }

        audio.updateTempoAudio(expired)

        XCTAssertEqual(notifications, 1)
    }

    @MainActor
    func testAirPodsDisconnectRequiresExplicitResume() {
        let audio = PhoneWorkoutAudioCoordinator()
        audio.handleRouteChange(Notification(
            name: AVAudioSession.routeChangeNotification,
            userInfo: [
                AVAudioSessionRouteChangeReasonKey: AVAudioSession.RouteChangeReason.oldDeviceUnavailable.rawValue,
            ]
        ))
        XCTAssertEqual(audio.status, .routePaused)

        audio.resumeOnAvailableRoute()
        XCTAssertEqual(audio.status, .ready)
    }

    @MainActor
    func testInterruptionWithoutResumeRecommendationRequiresExplicitResume() {
        let audio = PhoneWorkoutAudioCoordinator()
        audio.handleInterruption(Notification(
            name: AVAudioSession.interruptionNotification,
            userInfo: [
                AVAudioSessionInterruptionTypeKey: AVAudioSession.InterruptionType.began.rawValue,
            ]
        ))
        audio.handleInterruption(Notification(
            name: AVAudioSession.interruptionNotification,
            userInfo: [
                AVAudioSessionInterruptionTypeKey: AVAudioSession.InterruptionType.ended.rawValue,
                AVAudioSessionInterruptionOptionKey: UInt(0),
            ]
        ))
        XCTAssertEqual(audio.status, .interrupted)

        audio.resumeOnAvailableRoute()
        XCTAssertEqual(audio.status, .ready)
    }

    private func pcmSamples(_ wave: Data) -> [Int16] {
        let bytes = Array(wave.dropFirst(44))
        return stride(from: 0, to: bytes.count - 1, by: 2).map { index in
            Int16(bitPattern: UInt16(bytes[index]) | UInt16(bytes[index + 1]) << 8)
        }
    }
}
