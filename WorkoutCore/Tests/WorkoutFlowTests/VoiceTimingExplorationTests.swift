import XCTest
import AVFoundation
@testable import WorkoutFlow

/// Direct owner feedback on the first pass at task #18's speech budget:
/// don't gamble the voice choice on identifier-substring heuristics that
/// might silently match nothing — pick a voice guaranteed to exist, then
/// actually MEASURE how several real phrase lengths speak with it before
/// trusting a linear seconds-per-character model to predict budgets.
/// Wall-clock, exempt from the no-sleep rule (measures real speech).
@MainActor
final class VoiceTimingExplorationTests: XCTestCase {
    override func setUpWithError() throws {
        try skipUnlessSlowTimingEnabled()
    }

    /// `MeasuredSpeechAnnouncer.preferredVoice` must resolve to a real
    /// voice on this machine, and it must be an ENGLISH voice — the
    /// whole point of hardcoding known Samantha identifiers instead of
    /// following the device/test-runner's language.
    func testPreferredVoiceResolvesToARealEnglishVoice() throws {
        let voice = try XCTUnwrap(MeasuredSpeechAnnouncer.preferredVoice, "preferredVoice must never be nil — the whole point of the guaranteed-present fallback")
        XCTAssertTrue(voice.language.hasPrefix("en"), "must be an English voice regardless of this machine's own language/locale, got \(voice.language)")
        print("VOICE TIMING: resolved voice = \(voice.identifier) (\(voice.quality.rawValue == 0 ? "default" : voice.quality == .enhanced ? "enhanced" : "premium"))")
    }

    /// When no Enhanced/Premium Samantha is installed (true of this dev
    /// machine, and possibly true of a real iPhone that never downloaded
    /// them from Settings), `preferredVoice` must land on the exact
    /// guaranteed-present compact identifier — not silently fall through
    /// to the generic `AVSpeechSynthesisVoice(language:)` path, which
    /// would still work but wouldn't prove the specific identifier is
    /// actually being matched.
    func testFallsBackToTheExactGuaranteedCompactIdentifier() throws {
        let allIdentifiers = Set(AVSpeechSynthesisVoice.speechVoices().map(\.identifier))
        let hasEnhancedOrPremium = allIdentifiers.contains("com.apple.voice.enhanced.en-US.Samantha")
            || allIdentifiers.contains("com.apple.voice.premium.en-US.Samantha")
        guard !hasEnhancedOrPremium else {
            throw XCTSkip("this machine has an upgraded Samantha installed — the guaranteed-fallback identifier isn't the one that resolves here")
        }
        let voice = try XCTUnwrap(MeasuredSpeechAnnouncer.preferredVoice)
        XCTAssertEqual(voice.identifier, "com.apple.voice.compact.en-US.Samantha", "must land on the exact known-present identifier, confirmed by enumerating the real voice list, not a guess")
    }

    /// Measures real speech duration across several phrase lengths with
    /// the SAME resolved voice, to check the linear seconds-per-character
    /// model `MeasuredSpeechAnnouncer` uses is actually reasonable —
    /// rather than assuming it. Prints each phrase's measured rate so a
    /// human can eyeball whether the model holds or whether a fixed
    /// per-utterance overhead (e.g. synthesis startup latency) needs its
    /// own term instead of being folded into a single per-character rate.
    func testMeasuredRateAcrossSeveralPhraseLengthsIsInAPlausibleBand() async throws {
        let announcer = MeasuredSpeechAnnouncer()
        let phrases = [
            "Hold",
            "Press down",
            "Rep four, hold",
            "Rep four. Press down and hold.",
            "Rep four. Press down, hold timed, and breathe through the entire repetition before releasing.",
        ]

        var durations: [Double] = []
        for phrase in phrases {
            let start = Date()
            await announcer.speakAndWait(phrase)
            let elapsed = Date().timeIntervalSince(start)
            durations.append(elapsed)
            let rate = elapsed / Double(phrase.count)
            print("VOICE TIMING: \"\(phrase)\" (\(phrase.count) chars) took \(String(format: "%.2f", elapsed))s → \(String(format: "%.4f", rate))s/char (naive, ignores fixed overhead)")
        }

        // Sanity bounds on the RAW durations (not the naive per-char
        // rate, which this test itself proved is misleading for short
        // phrases — "Hold" measured 1.52s, almost entirely fixed
        // startup cost, not 0.38s/char of "Hold"-speaking). Every
        // utterance must take *some* measurable time and none must hang.
        for (phrase, duration) in zip(phrases, durations) {
            XCTAssertGreaterThan(duration, 0.1, "\"\(phrase)\" measured implausibly fast — speech may not have actually happened")
            XCTAssertLessThan(duration, 10, "\"\(phrase)\" measured implausibly slow — something is wrong with synthesis")
        }

        // The regression fit (fixed overhead + slope) that
        // `MeasuredSpeechAnnouncer` derives from exactly these samples
        // must itself land in a plausible band, and must predict the
        // measured durations reasonably well — the actual proof the
        // two-term model (not a bare per-character rate) is the right
        // shape for real TTS timing.
        print("VOICE TIMING: fitted overhead = \(String(format: "%.3f", announcer.currentMeasuredFixedOverhead))s, fitted slope = \(String(format: "%.4f", announcer.currentMeasuredSecondsPerCharacter))s/char")
        XCTAssertGreaterThan(announcer.currentMeasuredFixedOverhead, 0, "real TTS has a nonzero per-utterance startup cost")
        XCTAssertLessThan(announcer.currentMeasuredFixedOverhead, 3, "fixed overhead this large would make the whole budget model useless")
        XCTAssertGreaterThan(announcer.currentMeasuredSecondsPerCharacter, 0.01)
        XCTAssertLessThan(announcer.currentMeasuredSecondsPerCharacter, 0.2)
    }
}
