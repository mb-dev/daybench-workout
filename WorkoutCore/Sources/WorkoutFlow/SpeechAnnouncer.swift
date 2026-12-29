import Foundation
import WorkoutCore

/// One sample-timed audible phase. The app implementation renders the whole
/// interval into an audio buffer up front, so tempo beats don't depend on a
/// main-actor callback firing once per second.
public struct TempoAudioSchedule: Equatable, Sendable {
    public struct Cue: Equatable, Sendable {
        public enum Kind: Equatable, Sendable {
            case phase
            case beat
            case countdown
            case transition
            case completion
        }

        public var date: Date
        public var kind: Kind

        public init(date: Date, kind: Kind) {
            self.date = date
            self.kind = kind
        }
    }

    public var generation: String
    public var phaseStartedAt: Date
    public var deadline: Date
    /// Absolute sample-grid events for every phase that can continue without
    /// athlete input. This keeps the audio device running across phase
    /// boundaries even if the engine's one-second task is briefly delayed.
    public var cues: [Cue]
    public var coverageEndsAt: Date

    public init(
        generation: String,
        phaseStartedAt: Date,
        deadline: Date,
        cues: [Cue],
        coverageEndsAt: Date
    ) {
        self.generation = generation
        self.phaseStartedAt = phaseStartedAt
        self.deadline = deadline
        self.cues = cues
        self.coverageEndsAt = coverageEndsAt
    }
}

/// The seam every flow-layer type that speaks announcements (rest
/// countdowns, tempo phase cues) talks through, instead of depending on
/// `AVSpeechSynthesizer` directly. `AVFoundation`'s `AVAudioSession` is
/// iOS/watchOS-only — it doesn't exist on macOS — so the real
/// implementation can't live in this package (`WorkoutFlow` ships on
/// macOS so `ScenarioDriver`/`swift test` can drive a session headlessly).
/// The app supplies the real `AVSpeechSynthesizer`-backed implementation
/// (`PhoneWorkoutAudioCoordinator` in `WorkoutApp/AppSupport`) at its one real
/// construction site (`RootView`) — the watch is a pure HR broadcaster
/// with no announcements of its own to speak. Everywhere else
/// — previews, unit tests, `ScenarioDriver` — gets `SilentAnnouncer` for
/// free via the default parameter.
@MainActor
public protocol SessionAnnouncing: AnyObject {
    func speak(_ text: String)
    /// Speaks `text` and suspends until it finishes (or is interrupted) —
    /// for phases whose duration *is* the announcement, like "Lean
    /// Forward", rather than a fixed or adjustable number of seconds.
    func speakAndWait(_ text: String) async
    func stop()
    func updateTempoAudio(_ schedule: TempoAudioSchedule?)
    /// Audio completion is a precise background wake-up point. The engine
    /// uses it to reconcile the absolute timeline immediately instead of
    /// waiting for a potentially delayed one-second task.
    func setTempoTimelineEndedHandler(_ handler: (@MainActor () -> Void)?)
    /// Speaks `text` (e.g. "Rep 4. Press Down") only
    /// when it's estimated to actually finish within `budgetSeconds` —
    /// otherwise speaks the terser `shortText` (e.g. "Press Down")
    /// instead, so a short phase's own "3-2-1" countdown never talks over
    /// a still-playing announcement. Implementations that measure real
    /// `AVSpeechSynthesizerDelegate` timing (the phone coordinator) use that
    /// history to estimate; the default here (and `SilentAnnouncer`,
    /// which no-ops either way) just always speaks `text`, ignoring the
    /// budget — there's no meaningful timing to measure without a real
    /// synthesizer.
    func speak(_ text: String, orShorter shortText: String, budgetSeconds: TimeInterval)
}

public extension SessionAnnouncing {
    func speak(_ text: String, orShorter shortText: String, budgetSeconds: TimeInterval) {
        speak(text)
    }

    func updateTempoAudio(_ schedule: TempoAudioSchedule?) {}
    func setTempoTimelineEndedHandler(_ handler: (@MainActor () -> Void)?) {}
}

/// Announces nothing — `SessionViewModel`'s default when no announcer is
/// injected. `speakAndWait` returns immediately, so a driver/test walking
/// through spoken-duration tempo phases never waits on real speech.
@MainActor
public final class SilentAnnouncer: SessionAnnouncing {
    public init() {}
    public func speak(_ text: String) {}
    public func speakAndWait(_ text: String) async {}
    public func stop() {}
    public func updateTempoAudio(_ schedule: TempoAudioSchedule?) {}
    public func setTempoTimelineEndedHandler(_ handler: (@MainActor () -> Void)?) {}
}
