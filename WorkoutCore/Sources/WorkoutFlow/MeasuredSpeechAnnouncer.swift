import AVFoundation
import Foundation
import WorkoutCore

/// The real `AVSpeechSynthesizer`-backed `SessionAnnouncing`, minus
/// `AVAudioSession` configuration (iOS/watchOS-only — `WorkoutApp`'s thin
/// `PhoneWorkoutAudioCoordinator` wrapper adds that on top; `AVSpeechSynthesizer`
/// itself ships on macOS too, so this whole class — voice selection,
/// delegate-measured timing, the speech budget — lives here where
/// `swift test` can actually exercise it against real speech synthesis,
/// not just `SilentAnnouncer`'s no-op.
///
/// `speak(_:orShorter:budgetSeconds:)` decides
/// between a full announcement ("Rep 4. Press Down") and its terser
/// fallback ("Press Down") using an empirically MEASURED
/// seconds-per-character rate — refined from real
/// `AVSpeechSynthesizerDelegate.didFinish` timestamps as they arrive,
/// not a guessed constant — so a short phase's own "3-2-1" countdown
/// never talks over a still-playing announcement. A `kind` (the short
/// text itself, stable across reps of the same phase) that overruns its
/// budget twice is downgraded to short-form permanently for the rest of
/// the session, without even re-checking the estimate.
@MainActor
public class MeasuredSpeechAnnouncer: NSObject, SessionAnnouncing, AVSpeechSynthesizerDelegate {
    private let synthesizer = AVSpeechSynthesizer()
    private var pendingContinuation: CheckedContinuation<Void, Never>?

    /// Looking a voice up waits on the system speech service, which can take
    /// over a minute the first time, so it happens once, off the main actor.
    private nonisolated static let voiceLookup = Task.detached(priority: .userInitiated) {
        MeasuredSpeechAnnouncer.preferredVoice
    }
    private var voice: AVSpeechSynthesisVoice?
    private(set) var voiceLoad: Task<Void, Never>?
    private var isVoiceLoaded = false
    /// The newest cue asked for while the voice was still loading.
    private var heldCue: (utterance: AVSpeechUtterance, kind: String?, budgetSeconds: TimeInterval?)?
    private var stopCount = 0
    var heldCueText: String? { heldCue?.utterance.speechString }

    private(set) var utteranceStartedAt: [ObjectIdentifier: Date] = [:]
    private var utteranceBudget: [ObjectIdentifier: (kind: String, budgetSeconds: TimeInterval)] = [:]

    /// Real (chars, duration) samples from `didFinish` timings this
    /// session, newest last — capped so a stale early estimate can't
    /// linger forever, but with enough history for a stable fit.
    /// Direct owner correction after empirical measurement: "Hold" (4
    /// chars) took 1.52s while a 94-char sentence took 5.64s — a PURE
    /// per-character rate fit to those two points alone would put
    /// "Hold" at 0.38s/char, wildly overestimating every short phrase's
    /// budget cost. Real TTS has a substantial FIXED per-utterance
    /// startup cost (~1.3s measured) on top of a much smaller
    /// per-character marginal cost (~0.05s/char) — this fits BOTH terms
    /// via least-squares regression over recent samples instead of
    /// collapsing everything into one slope.
    private var samples: [(chars: Double, duration: Double)] = []
    private static let maxSamples = 12
    /// Seeded fit before any real measurement exists this session — a
    /// deliberately conservative guess (assume overhead-dominated, like
    /// the empirically-measured "Hold") so an early short-phase budget
    /// decision errs toward the terse fallback rather than risking an
    /// overrun before real data arrives.
    private static let seededFit: (intercept: Double, slope: Double) = (0.3, 0.06)

    private var overrunCounts: [String: Int] = [:]
    private static let repeatOverrunThreshold = 2

    /// Least-squares linear fit (`duration ≈ intercept + slope × chars`)
    /// over recent real samples — the seeded default until at least 2
    /// samples exist (a single point can't determine a line, and a
    /// same-length pair is degenerate too, hence the denominator guard).
    private func fit() -> (intercept: Double, slope: Double) {
        guard samples.count >= 2 else { return Self.seededFit }
        let n = Double(samples.count)
        let sumX = samples.reduce(0) { $0 + $1.chars }
        let sumY = samples.reduce(0) { $0 + $1.duration }
        let sumXY = samples.reduce(0) { $0 + $1.chars * $1.duration }
        let sumXX = samples.reduce(0) { $0 + $1.chars * $1.chars }
        let denominator = n * sumXX - sumX * sumX
        guard denominator != 0 else { return Self.seededFit }
        let slope = (n * sumXY - sumX * sumY) / denominator
        let intercept = (sumY - slope * sumX) / n
        // A noisy/sparse fit must never predict a negative cost.
        return (max(intercept, 0), max(slope, 0.01))
    }

    private func estimatedDuration(for text: String) -> TimeInterval {
        let (intercept, slope) = fit()
        return intercept + Double(text.count) * slope
    }

    /// Exposed for the wall-clock test to confirm real measurements are
    /// actually landing (starts at the seeded slope, changes once at
    /// least 2 real utterances' `didFinish` timings arrive).
    public var currentMeasuredSecondsPerCharacter: Double { fit().slope }
    /// Exposed the same way, for the fixed per-utterance startup cost.
    public var currentMeasuredFixedOverhead: TimeInterval { fit().intercept }

    /// Test/debug hook — suspends until the synthesizer finishes
    /// whatever it's currently speaking (or returns immediately if
    /// already idle). Lets a wall-clock test observe how long a
    /// fire-and-forget `speak(_:orShorter:budgetSeconds:)` call actually
    /// took, since that method itself doesn't await completion (a real
    /// phase countdown keeps ticking underneath it).
    public func waitUntilFinishedSpeaking() async {
        await voiceLoad?.value
        // `synthesizer.speak(_:)` starts asynchronously — `isSpeaking`
        // may not have flipped true yet the instant this is called, so
        // wait a beat first rather than risk exiting before speech even
        // begins.
        try? await Task.sleep(for: .milliseconds(150))
        while synthesizer.isSpeaking {
            try? await Task.sleep(for: .milliseconds(50))
        }
    }

    /// Identifier-substring heuristics — `.contains(".en-")` /
    /// `.contains("super-compact")` — could silently match nothing on a
    /// given OS version and fall all the way through to the
    /// device-language default anyway. This instead
    /// tries EXACT, KNOWN Apple voice identifiers in quality order, and
    /// the bottom of the list is a voice that is GUARANTEED to exist:
    /// `com.apple.voice.compact.en-US.Samantha` is the base system US
    /// English voice — it ships built into every iPhone (unlike
    /// Enhanced/Premium voices, which require an explicit Settings
    /// download and may not be present), so it "can't be missing." This
    /// exact identifier — not the older, now-wrong
    /// `com.apple.ttsbundle.Samantha-compact` guess from the first pass
    /// — was confirmed by actually enumerating
    /// `AVSpeechSynthesisVoice.speechVoices()` rather than assumed; only
    /// if a future OS renames it again does this drop to
    /// `AVSpeechSynthesisVoice(language: "en-US")`, which Apple's own
    /// documentation guarantees returns non-nil for any supported
    /// language — never the DEVICE's current language, always pinned to
    /// US English, so a non-English iPhone still gets an English voice
    /// for English text.
    public nonisolated static var preferredVoice: AVSpeechSynthesisVoice? {
        let knownIdentifiersByPreference = [
            "com.apple.voice.premium.en-US.Samantha",
            "com.apple.voice.enhanced.en-US.Samantha",
            "com.apple.voice.compact.en-US.Samantha",
        ]
        for identifier in knownIdentifiersByPreference {
            if let voice = AVSpeechSynthesisVoice(identifier: identifier) {
                return voice
            }
        }
        return AVSpeechSynthesisVoice(language: "en-US")
    }

    public convenience init(usesApplicationAudioSession: Bool = false) {
        self.init(usesApplicationAudioSession: usesApplicationAudioSession) {
            await Self.voiceLookup.value
        }
    }

    init(
        usesApplicationAudioSession: Bool = false,
        loadVoice: @escaping @Sendable () async -> AVSpeechSynthesisVoice?
    ) {
        super.init()
        synthesizer.delegate = self
        #if os(iOS) || os(watchOS)
        // Unavailable on macOS (where `swift test` runs this same
        // class) — iOS/watchOS only, hence the `#if`.
        synthesizer.usesApplicationAudioSession = usesApplicationAudioSession
        #endif
        voiceLoad = Task { [weak self] in
            let voice = await loadVoice()
            self?.voiceDidLoad(voice)
        }
    }

    private func voiceDidLoad(_ voice: AVSpeechSynthesisVoice?) {
        self.voice = voice
        isVoiceLoaded = true
        guard let cue = heldCue else { return }
        heldCue = nil
        start(cue.utterance, kind: cue.kind, budgetSeconds: cue.budgetSeconds)
    }

    public func speak(_ text: String) {
        rawSpeak(text, kind: nil, budgetSeconds: nil)
    }

    /// Speaks `text` and suspends until it finishes (or is interrupted) —
    /// for phases whose duration *is* the announcement, like "Lean
    /// Forward", rather than a fixed or adjustable number of seconds.
    public func speakAndWait(_ text: String) async {
        if !isVoiceLoaded {
            let stopsBefore = stopCount
            await voiceLoad?.value
            guard stopCount == stopsBefore else { return }
        }
        resumePending()
        let utterance = AVSpeechUtterance(string: text)
        utterance.rate = AVSpeechUtteranceDefaultSpeechRate
        utterance.voice = voice
        utteranceStartedAt[ObjectIdentifier(utterance)] = Date()
        await withCheckedContinuation { continuation in
            pendingContinuation = continuation
            synthesizer.speak(utterance)
        }
    }

    public func speak(_ text: String, orShorter shortText: String, budgetSeconds: TimeInterval) {
        guard text != shortText else {
            rawSpeak(text, kind: nil, budgetSeconds: nil)
            return
        }
        if (overrunCounts[shortText] ?? 0) >= Self.repeatOverrunThreshold {
            rawSpeak(shortText, kind: shortText, budgetSeconds: budgetSeconds)
            return
        }
        let estimated = estimatedDuration(for: text)
        let chosen = estimated <= budgetSeconds ? text : shortText
        rawSpeak(chosen, kind: shortText, budgetSeconds: budgetSeconds)
    }

    public func stop() {
        stopCount += 1
        heldCue = nil
        synthesizer.stopSpeaking(at: .immediate)
        resumePending()
    }

    public func setTempoTimelineEndedHandler(_: (@MainActor () -> Void)?) {}

    private func rawSpeak(_ text: String, kind: String?, budgetSeconds: TimeInterval?) {
        synthesizer.stopSpeaking(at: .word)
        let utterance = AVSpeechUtterance(string: text)
        utterance.rate = AVSpeechUtteranceDefaultSpeechRate
        guard isVoiceLoaded else {
            heldCue = (utterance, kind, budgetSeconds)
            return
        }
        start(utterance, kind: kind, budgetSeconds: budgetSeconds)
    }

    private func start(_ utterance: AVSpeechUtterance, kind: String?, budgetSeconds: TimeInterval?) {
        utterance.voice = voice
        utteranceStartedAt[ObjectIdentifier(utterance)] = Date()
        if let kind, let budgetSeconds {
            utteranceBudget[ObjectIdentifier(utterance)] = (kind, budgetSeconds)
        }
        synthesizer.speak(utterance)
    }

    private func resumePending() {
        pendingContinuation?.resume()
        pendingContinuation = nil
    }

    /// Takes the plain `ObjectIdentifier`/`speechString` rather than the
    /// `AVSpeechUtterance` itself — the delegate callbacks below are
    /// `nonisolated` (required by the ObjC protocol) and hop to
    /// `@MainActor` via `Task`, and `AVSpeechUtterance` isn't `Sendable`;
    /// extracting the two plain values synchronously, before crossing
    /// the actor boundary, avoids the data-race risk entirely instead of
    /// silencing it.
    private func recordMeasuredTiming(id: ObjectIdentifier, speechString: String) {
        let startedAt = utteranceStartedAt[id]
        let budget = utteranceBudget[id]
        utteranceStartedAt[id] = nil
        utteranceBudget[id] = nil
        guard let startedAt else { return }
        let actual = Date().timeIntervalSince(startedAt)
        let characterCount = speechString.count
        guard actual > 0, characterCount > 0 else { return }

        samples.append((Double(characterCount), actual))
        if samples.count > Self.maxSamples { samples.removeFirst() }

        guard let (kind, budgetSeconds) = budget, actual > budgetSeconds else { return }
        #if DEBUG
        print("⚠️ MeasuredSpeechAnnouncer overran its budget: \"\(speechString)\" took \(String(format: "%.2f", actual))s, budget was \(String(format: "%.2f", budgetSeconds))s")
        #endif
        overrunCounts[kind, default: 0] += 1
    }

    nonisolated public func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        let id = ObjectIdentifier(utterance)
        let speechString = utterance.speechString
        Task { @MainActor in
            self.resumePending()
            self.recordMeasuredTiming(id: id, speechString: speechString)
        }
    }

    nonisolated public func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        let id = ObjectIdentifier(utterance)
        Task { @MainActor in
            self.resumePending()
            // A cancelled utterance's timing isn't representative of how
            // long it would have taken to finish — never fold it into
            // the measured rate or count it as an overrun.
            self.utteranceStartedAt[id] = nil
            self.utteranceBudget[id] = nil
        }
    }
}
