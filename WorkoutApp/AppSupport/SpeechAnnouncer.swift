import AVFoundation
import Foundation
import Observation
import WorkoutFlow

enum PhoneWorkoutAudioStatus: Equatable {
    case ready
    case interrupted
    case routePaused
    case failed(String)

    var message: String? {
        switch self {
        case .ready: nil
        case .interrupted: "Tempo audio paused after an interruption"
        case .routePaused: "Tempo audio paused — AirPods disconnected"
        case .failed(let message): "Tempo audio unavailable: \(message)"
        }
    }
}

/// The phone's one workout-audio owner: measured speech plus a pre-rendered,
/// sample-timed tempo track. Voice selection and speech-budget measurement
/// remain in the cross-platform `MeasuredSpeechAnnouncer`; iOS-only audio
/// routing, interruptions, and AirPods-safe playback live here. Watch never
/// opens an audio session and contributes haptics only.
@MainActor
@Observable
final class PhoneWorkoutAudioCoordinator: NSObject, SessionAnnouncing, AVAudioPlayerDelegate {
    static let shared = PhoneWorkoutAudioCoordinator()

    private(set) var status: PhoneWorkoutAudioStatus = .ready
    private let measured = MeasuredSpeechAnnouncer(usesApplicationAudioSession: true)
    private let sampleRate = 44_100.0
    private var beatPlayer: AVAudioPlayer?
    private var desiredSchedule: TempoAudioSchedule?
    private var playingGeneration: String?
    private var isSystemInterrupted = false
    private var requiresManualResume = false
    private var timelineEndedHandler: (@MainActor () -> Void)?
    /// The engine publishes its derived audio schedule while handling a
    /// timeline-end callback. If that schedule is already expired, calling
    /// the handler again synchronously would recurse until the app exhausts
    /// its stack. One audio generation has exactly one terminal boundary, so
    /// acknowledge it at most once.
    private var notifiedTimelineEndGeneration: String?

    override init() {
        super.init()
        // `mode: .default`, never `.spokenAudio`: `.spokenAudio` through
        // the app's own session activates an accessibility EQ/noise-
        // reduction graph on REAL DEVICES ONLY that degrades the neural
        // voices — the simulator bypasses that graph entirely, which is
        // why this always sounded fine in testing despite being wrong.
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(handleInterruption(_:)), name: AVAudioSession.interruptionNotification, object: nil)
        center.addObserver(self, selector: #selector(handleRouteChange(_:)), name: AVAudioSession.routeChangeNotification, object: nil)
        center.addObserver(self, selector: #selector(handleMediaServicesReset(_:)), name: AVAudioSession.mediaServicesWereResetNotification, object: nil)
    }

    func speak(_ text: String) {
        guard canPlay, activateAudioSession() else { return }
        measured.speak(text)
    }

    func speakAndWait(_ text: String) async {
        guard canPlay, activateAudioSession() else { return }
        await measured.speakAndWait(text)
    }

    func speak(_ text: String, orShorter shortText: String, budgetSeconds: TimeInterval) {
        guard canPlay, activateAudioSession() else { return }
        measured.speak(text, orShorter: shortText, budgetSeconds: budgetSeconds)
    }

    func stop() {
        measured.stop()
        stopTempoAudio(clearDesired: true)
        status = .ready
        requiresManualResume = false
        try? AVAudioSession.sharedInstance().setActive(false, options: [.notifyOthersOnDeactivation])
    }

    func updateTempoAudio(_ schedule: TempoAudioSchedule?) {
        desiredSchedule = schedule
        guard schedule != nil else {
            stopTempoAudio(clearDesired: true)
            return
        }
        reconcilePlayback()
    }

    func setTempoTimelineEndedHandler(_ handler: (@MainActor () -> Void)?) {
        timelineEndedHandler = handler
    }

    /// Explicit athlete action after a route disconnect or an interruption
    /// where the system didn't recommend automatic resumption.
    func resumeOnAvailableRoute() {
        isSystemInterrupted = false
        requiresManualResume = false
        status = .ready
        reconcilePlayback()
    }

    /// A video the athlete opened interrupts the sound, and iOS often never
    /// says that it ended. Coming back to the app is the sign that it did;
    /// headphones that went away still wait for the athlete.
    func returnToForeground() {
        guard isSystemInterrupted || status == .interrupted else { return }
        resumeOnAvailableRoute()
    }

    /// The phase is rendered into one buffer before playback. Every beat is
    /// therefore positioned on the audio sample timeline; no Timer/Task
    /// callback is responsible for making the sound at the right instant.
    private var canPlay: Bool {
        !isSystemInterrupted && !requiresManualResume
    }

    private func reconcilePlayback() {
        guard canPlay, let schedule = desiredSchedule else { return }
        if playingGeneration == schedule.generation, beatPlayer?.isPlaying == true { return }
        guard schedule.coverageEndsAt > .now else {
            stopTempoAudio(clearDesired: false)
            notifyTimelineEnded(for: schedule.generation)
            return
        }
        playTempoAudio(schedule)
    }

    private func notifyTimelineEnded(for generation: String) {
        guard notifiedTimelineEndGeneration != generation else { return }
        notifiedTimelineEndGeneration = generation
        timelineEndedHandler?()
    }

    private func playTempoAudio(_ schedule: TempoAudioSchedule) {
        stopTempoAudio(clearDesired: false)
        guard activateAudioSession(),
              let audioData = renderTempoTrack(schedule: schedule, now: .now) else { return }
        do {
            let player = try AVAudioPlayer(data: audioData)
            player.delegate = self
            player.prepareToPlay()
            guard player.play() else {
                failAudio("Playback could not start")
                return
            }
            beatPlayer = player
            playingGeneration = schedule.generation
            status = .ready
        } catch {
            failAudio(error.localizedDescription)
        }
    }

    func renderTempoTrack(schedule: TempoAudioSchedule, now: Date) -> Data? {
        let duration = schedule.coverageEndsAt.timeIntervalSince(now)
        guard duration > 0 else { return nil }
        let frameCount = max(1, Int(ceil(duration * sampleRate)))
        var samples = [Int16](repeating: 0, count: frameCount)

        samples.withUnsafeMutableBufferPointer { buffer in
            guard let baseAddress = buffer.baseAddress else { return }
            for cue in schedule.cues {
                let offset = cue.date.timeIntervalSince(now)
                // Preserve alignment after a delayed delivery without
                // bursting old beats. A cue only slightly in the past is the
                // current boundary and lands at frame zero.
                guard offset >= -0.08, offset < duration else { continue }
                let parameters = clickParameters(for: cue.kind)
                writeClick(
                    into: baseAddress,
                    frameCount: frameCount,
                    startingAt: max(0, Int(offset * sampleRate)),
                    frequency: parameters.frequency,
                    amplitude: parameters.amplitude
                )
            }
        }
        return waveData(samples: samples)
    }

    func renderTempoTrack(duration: TimeInterval) -> Data? {
        let frameCount = max(1, Int(ceil(duration * sampleRate)))
        var samples = [Int16](repeating: 0, count: frameCount)

        let wholeBeats = max(1, Int(ceil(duration)))
        samples.withUnsafeMutableBufferPointer { buffer in
            guard let baseAddress = buffer.baseAddress else { return }
            for beat in 0..<wholeBeats {
                let offset = TimeInterval(beat)
                guard offset < duration else { break }
                let remaining = duration - offset
                let accented = remaining <= 3.05
                writeClick(
                    into: baseAddress,
                    frameCount: frameCount,
                    startingAt: Int(offset * sampleRate),
                    frequency: accented ? 1_150 : 760,
                    amplitude: accented ? 0.28 : 0.16
                )
            }
        }
        return waveData(samples: samples)
    }

    private func clickParameters(
        for kind: TempoAudioSchedule.Cue.Kind
    ) -> (frequency: Double, amplitude: Double) {
        switch kind {
        case .beat: (760, 0.16)
        case .phase: (920, 0.22)
        case .countdown: (1_150, 0.28)
        case .transition: (980, 0.24)
        case .completion: (1_320, 0.32)
        }
    }

    private func writeClick(
        into samples: UnsafeMutablePointer<Int16>,
        frameCount: Int,
        startingAt start: Int,
        frequency: Double,
        amplitude: Double
    ) {
        let clickFrames = min(Int(sampleRate * 0.035), max(0, frameCount - start))
        guard clickFrames > 0 else { return }
        for frame in 0..<clickFrames {
            let progress = Double(frame) / Double(clickFrames)
            let envelope = 1 - progress
            let phase = 2 * Double.pi * frequency * Double(frame) / sampleRate
            let value = sin(phase) * amplitude * envelope * Double(Int16.max)
            samples[start + frame] = Int16(clamping: Int(value.rounded()))
        }
    }

    private func waveData(samples: [Int16]) -> Data {
        let dataByteCount = samples.count * MemoryLayout<Int16>.size
        var data = Data(capacity: 44 + dataByteCount)
        data.append(contentsOf: "RIFF".utf8)
        data.appendLittleEndian(UInt32(36 + dataByteCount))
        data.append(contentsOf: "WAVEfmt ".utf8)
        data.appendLittleEndian(UInt32(16))
        data.appendLittleEndian(UInt16(1)) // Linear PCM
        data.appendLittleEndian(UInt16(1)) // Mono
        data.appendLittleEndian(UInt32(sampleRate))
        data.appendLittleEndian(UInt32(sampleRate * 2))
        data.appendLittleEndian(UInt16(2))
        data.appendLittleEndian(UInt16(16))
        data.append(contentsOf: "data".utf8)
        data.appendLittleEndian(UInt32(dataByteCount))
        samples.withUnsafeBytes { data.append(contentsOf: $0) }
        return data
    }

    private func configureAudioSession() throws {
        // AirPods stay on the phone and other workout audio keeps playing.
        // Deliberately omit `.duckOthers`: holding a session for a full tempo
        // phase must not suppress music for the whole interval.
        try AVAudioSession.sharedInstance().setCategory(.playback, mode: .default, options: [.mixWithOthers])
    }

    @discardableResult
    private func activateAudioSession() -> Bool {
        do {
            try configureAudioSession()
            try AVAudioSession.sharedInstance().setActive(true)
            return true
        } catch {
            failAudio(error.localizedDescription)
            return false
        }
    }

    private func stopTempoAudio(clearDesired: Bool) {
        beatPlayer?.delegate = nil
        beatPlayer?.stop()
        beatPlayer = nil
        playingGeneration = nil
        if clearDesired { desiredSchedule = nil }
    }

    private func failAudio(_ message: String) {
        status = .failed(message)
        playingGeneration = nil
        beatPlayer = nil
    }

    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        let playerID = ObjectIdentifier(player)
        Task { @MainActor in
            guard self.beatPlayer.map(ObjectIdentifier.init) == playerID else { return }
            self.beatPlayer = nil
            self.playingGeneration = nil
            if !flag {
                self.failAudio("Playback ended unexpectedly")
                return
            }
            if let generation = self.desiredSchedule?.generation {
                self.notifyTimelineEnded(for: generation)
            }
            self.reconcilePlayback()
        }
    }

    nonisolated func audioPlayerDecodeErrorDidOccur(_ player: AVAudioPlayer, error: Error?) {
        let playerID = ObjectIdentifier(player)
        let message = error?.localizedDescription ?? "Audio decoding failed"
        Task { @MainActor in
            guard self.beatPlayer.map(ObjectIdentifier.init) == playerID else { return }
            self.failAudio(message)
        }
    }

    @objc func handleInterruption(_ notification: Notification) {
        guard let raw = notification.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
              let type = AVAudioSession.InterruptionType(rawValue: raw) else { return }
        switch type {
        case .began:
            isSystemInterrupted = true
            status = .interrupted
            stopTempoAudio(clearDesired: false)
        case .ended:
            isSystemInterrupted = false
            let rawOptions = notification.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0
            let options = AVAudioSession.InterruptionOptions(rawValue: rawOptions)
            if options.contains(.shouldResume) {
                requiresManualResume = false
                status = .ready
                reconcilePlayback()
            } else {
                requiresManualResume = true
                status = .interrupted
            }
        @unknown default:
            break
        }
    }

    @objc func handleRouteChange(_ notification: Notification) {
        guard let raw = notification.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt,
              let reason = AVAudioSession.RouteChangeReason(rawValue: raw) else { return }
        switch reason {
        case .oldDeviceUnavailable:
            // Match Apple's privacy convention: never start sounding through
            // the speaker merely because private headphones disappeared.
            requiresManualResume = true
            status = .routePaused
            stopTempoAudio(clearDesired: false)
        case .newDeviceAvailable:
            requiresManualResume = false
            status = .ready
            reconcilePlayback()
        case .routeConfigurationChange, .wakeFromSleep:
            reconcilePlayback()
        default:
            break
        }
    }

    @objc func handleMediaServicesReset(_: Notification) {
        stopTempoAudio(clearDesired: false)
        reconcilePlayback()
    }
}

private extension Data {
    mutating func appendLittleEndian<T: FixedWidthInteger>(_ value: T) {
        var littleEndian = value.littleEndian
        Swift.withUnsafeBytes(of: &littleEndian) { append(contentsOf: $0) }
    }
}
