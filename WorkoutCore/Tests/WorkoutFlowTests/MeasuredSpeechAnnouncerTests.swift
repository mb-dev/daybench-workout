import XCTest
@testable import WorkoutFlow

/// Task #18 items 7/9b: the speech budget decides between a full
/// announcement and its terser fallback using DELEGATE-MEASURED timing —
/// real `AVSpeechSynthesizerDelegate.didFinish` timestamps, not a
/// guessed constant. This is the ONE wall-clock test for that mechanism,
/// deliberately exempt from the project's no-sleep-in-tests rule (per
/// the coordinator): it measures actual `AVSpeechSynthesizer` behavior,
/// so there's no clock to inject instead. Kept to short phrases so it
/// still runs in a couple of seconds.
@MainActor
final class MeasuredSpeechAnnouncerTests: XCTestCase {
    override func setUpWithError() throws {
        try skipUnlessSlowTimingEnabled()
    }

    /// A budget far tighter than the long form could plausibly fit must
    /// fall back to the short form — proven by wall-clock time, not by
    /// inspecting which string was internally chosen: the fire-and-forget
    /// call's actual elapsed time must land within ~0.5s of the short
    /// text's OWN independently-measured duration, not anywhere near how
    /// long the (much longer) full text would have taken.
    func testTightBudgetFallsBackToShortTextWithinHalfASecondOfItsOwnMeasuredDuration() async throws {
        let announcer = MeasuredSpeechAnnouncer()
        let shortText = "Press down"
        let longText = "Rep four. Press down, hold timed, and breathe through the entire repetition before releasing."

        // Baseline: how long "Press down" alone actually takes to speak,
        // measured directly.
        let baselineStart = Date()
        await announcer.speakAndWait(shortText)
        let baselineDuration = Date().timeIntervalSince(baselineStart)
        XCTAssertGreaterThan(baselineDuration, 0.1, "a real utterance takes measurable wall-clock time — this would be ~0 if speech were silently skipped")

        let start = Date()
        announcer.speak(longText, orShorter: shortText, budgetSeconds: 0.05)
        await announcer.waitUntilFinishedSpeaking()
        let elapsed = Date().timeIntervalSince(start)

        XCTAssertLessThan(
            abs(elapsed - baselineDuration), 0.5,
            "a too-tight budget must fall back to the short text — landing within ~0.5s of ITS OWN measured duration (\(baselineDuration)s), not the several-times-longer full text"
        )
    }

    /// A generous budget (the phase genuinely has time) must speak the
    /// full text as-is — proven the same way, by comparing wall-clock
    /// elapsed against independently-measured durations for each text.
    func testGenerousBudgetSpeaksTheFullTextInFull() async throws {
        let announcer = MeasuredSpeechAnnouncer()
        let shortText = "Press down"
        let longText = "Rep four. Press down and hold."

        let shortBaselineStart = Date()
        await announcer.speakAndWait(shortText)
        let shortBaseline = Date().timeIntervalSince(shortBaselineStart)

        let longBaselineStart = Date()
        await announcer.speakAndWait(longText)
        let longBaseline = Date().timeIntervalSince(longBaselineStart)

        let start = Date()
        announcer.speak(longText, orShorter: shortText, budgetSeconds: 10)
        await announcer.waitUntilFinishedSpeaking()
        let elapsed = Date().timeIntervalSince(start)

        XCTAssertLessThan(
            abs(elapsed - longBaseline), 0.5,
            "a generous budget must speak the full text — landing near the long text's own measured duration (\(longBaseline)s), not the short text's (\(shortBaseline)s)"
        )
    }

    /// The measured fit must actually move once real `didFinish`
    /// timestamps land — proving this is a genuine measurement, not the
    /// seeded constants forever. A single sample can't determine a
    /// two-parameter (intercept + slope) line, so this needs two
    /// utterances of different lengths before the fit changes.
    func testTwoSpokenUtterancesRefineTheMeasuredFit() async throws {
        let announcer = MeasuredSpeechAnnouncer()
        let seededSlope = announcer.currentMeasuredSecondsPerCharacter
        let seededOverhead = announcer.currentMeasuredFixedOverhead
        await announcer.speakAndWait("Hold")
        await announcer.speakAndWait("Rep four. Press down, hold timed, and breathe through the entire repetition before releasing.")
        XCTAssertNotEqual(announcer.currentMeasuredSecondsPerCharacter, seededSlope, "two completed utterances of different lengths must refine the slope away from the seeded default")
        XCTAssertNotEqual(announcer.currentMeasuredFixedOverhead, seededOverhead, "two completed utterances of different lengths must refine the fixed overhead away from the seeded default")
    }
}

/// Cues asked for while the voice is still loading. The test decides when it
/// arrives, so these need no timing and run with the fast suite.
@MainActor
final class MeasuredSpeechAnnouncerVoiceLoadTests: XCTestCase {
    private func announcer() -> (MeasuredSpeechAnnouncer, AsyncStream<Void>.Continuation) {
        let (arrived, arrive) = AsyncStream.makeStream(of: Void.self)
        let announcer = MeasuredSpeechAnnouncer(loadVoice: {
            for await _ in arrived {}
            return nil
        })
        return (announcer, arrive)
    }

    func testTheNewestCueIsHeldAndSpokenOnceTheVoiceArrives() async {
        let (announcer, arrive) = announcer()

        announcer.speak("one")
        announcer.speak("two")
        XCTAssertEqual(announcer.heldCueText, "two", "speak returns at once and only the newest cue waits")
        XCTAssertTrue(announcer.utteranceStartedAt.isEmpty)

        arrive.finish()
        await announcer.voiceLoad?.value

        XCTAssertNil(announcer.heldCueText)
        XCTAssertEqual(announcer.utteranceStartedAt.count, 1)
        announcer.stop()
    }

    func testStopDropsTheHeldCue() async {
        let (announcer, arrive) = announcer()

        announcer.speak("one")
        announcer.stop()
        arrive.finish()
        await announcer.voiceLoad?.value

        XCTAssertNil(announcer.heldCueText)
        XCTAssertTrue(announcer.utteranceStartedAt.isEmpty)
    }
}
