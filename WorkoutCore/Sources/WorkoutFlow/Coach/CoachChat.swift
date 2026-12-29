import Foundation
import Observation
import WorkoutCore

/// What the app tells the coach along with a message.
public struct CoachContext: Codable, Equatable, Sendable {
    public var date: String
    public var dayID: String?
    public var dayName: String?
    public var workoutID: String?
    public var exercise: String?
    public var sets: [String]?

    public init(
        date: String, dayID: String? = nil, dayName: String? = nil, workoutID: String? = nil,
        exercise: String? = nil, sets: [String]? = nil
    ) {
        self.date = date
        self.dayID = dayID
        self.dayName = dayName
        self.workoutID = workoutID
        self.exercise = exercise
        self.sets = sets
    }

    /// One line saying what is included.
    public var summary: String {
        var parts = [date]
        if let dayName { parts.append(dayName) }
        if let exercise { parts.append(exercise) }
        if let sets, !sets.isEmpty { parts.append(sets.count == 1 ? "1 set logged" : "\(sets.count) sets logged") }
        if workoutID != nil { parts.append("coach workout") }
        return parts.joined(separator: " · ")
    }
}

public struct CoachMessage: Codable, Equatable, Identifiable, Sendable {
    public enum State: String, Codable, Sendable {
        /// Still on this phone.
        case waiting
        /// On the computer, not yet answered.
        case queued, working
        case done, failed

        var isPending: Bool { self == .waiting || self == .queued || self == .working }
    }

    public var id: String
    public var text: String
    public var context: CoachContext?
    public var at: Date
    public var state: State
    public var reply: String?
    public var error: String?
}

/// The chat with the coach on the paired computer (`/v1/coach/messages`).
/// Messages are saved before they are sent, so they survive being offline or
/// closed, and each carries an id made here that the server takes only once.
@MainActor
@Observable
public final class CoachChat {
    private struct Saved: Codable {
        var server: String?
        var available = false
        var cursor = 0
        var messages: [CoachMessage] = []
    }

    /// A message as the server lists it.
    private struct Remote: Decodable {
        var id: String
        var text: String
        var at: Double
        var status: CoachMessage.State
        var reply: String?
        var error: String?
    }

    private struct Page: Decodable {
        var cursor: Int
        var messages: [Remote]
    }

    private var saved: Saved
    /// The last request did not reach the computer.
    public private(set) var isOffline = false
    /// Called when the coach has answered, or failed to: it may have changed
    /// a plan either way.
    @ObservationIgnored public var afterReply: @MainActor () async -> Void = {}

    @ObservationIgnored private let pairing: LaptopPairing
    @ObservationIgnored private let transport: any ProgressTransport
    @ObservationIgnored private let file: URL
    @ObservationIgnored private let now: () -> Date
    @ObservationIgnored private let retryDelay: Duration
    @ObservationIgnored private var isSending = false
    @ObservationIgnored private var loop: Task<Void, Never>?
    @ObservationIgnored private var loopNumber = 0
    @ObservationIgnored private var isOpen = false

    public static let pollSeconds = 25

    public init(
        pairing: LaptopPairing,
        transport: any ProgressTransport = URLSessionProgressTransport(timeout: TimeInterval(CoachChat.pollSeconds + 15)),
        file: URL = .applicationSupportDirectory.appending(path: "Coach/chat.json"),
        now: @escaping () -> Date = { .now },
        retryDelay: Duration = .seconds(3)
    ) {
        self.pairing = pairing
        self.transport = transport
        self.file = file
        self.now = now
        self.retryDelay = retryDelay
        saved = (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode(Saved.self, from: $0) } ?? Saved()
        adoptServer()
    }

    public var messages: [CoachMessage] { saved.messages }
    /// Whether to offer the coach: paired, with a server that has one.
    public var isAvailable: Bool { !SampleData.isActive && pairing.server != nil && saved.server == pairing.server && saved.available }
    public var isWorking: Bool { saved.messages.contains { $0.state == .queued || $0.state == .working } }
    private var hasPending: Bool { saved.messages.contains { $0.state.isPending } }

    public func send(_ text: String, context: CoachContext) async {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        adoptServer()
        saved.messages.append(CoachMessage(
            id: UUID().uuidString.lowercased(), text: String(String.UnicodeScalarView(text.unicodeScalars.prefix(4000))), context: context, at: now(), state: .waiting
        ))
        save()
        await flush()
        keepUp()
    }

    /// Sends a failed message again, under the same id.
    public func retry(_ id: String) async {
        update(id) {
            $0.state = .waiting
            $0.error = nil
        }
        save()
        await flush()
        keepUp()
    }

    /// The panel is showing: replies are fetched as they arrive.
    public func open() {
        isOpen = true
        restart()
    }

    public func close() {
        isOpen = false
    }

    /// Looks for a coach and for anything new, and sends what is waiting.
    /// For launch, returning to the app and pairing.
    public func refresh() async {
        adoptServer()
        await flush()
        await poll(wait: 0)
        keepUp()
    }

    /// The app left the foreground.
    public func pause() {
        loop?.cancel()
        loop = nil
    }

    // MARK: - Internals

    /// A different computer has its own chat.
    private func adoptServer() {
        guard let server = pairing.server, saved.server != server else { return }
        let unsent = saved.server == nil ? saved.messages : saved.messages.filter { $0.state == .waiting }
        saved = Saved(server: server, messages: unsent)
        save()
    }

    private func restart() {
        pause()
        keepUp()
    }

    /// Polls while the panel is open or an answer is owed.
    private func keepUp() {
        guard !SampleData.isActive, loop == nil, isOpen || hasPending, pairing.server != nil else { return }
        loopNumber += 1
        let number = loopNumber
        loop = Task { [weak self] in
            while !Task.isCancelled, let self, self.isOpen || self.hasPending, !self.pairing.needsPairing {
                await self.flush()
                let reached = await self.poll(wait: Self.pollSeconds)
                if !reached { try? await Task.sleep(for: self.retryDelay) }
            }
            if let self, self.loopNumber == number { self.loop = nil }
        }
    }

    /// Posts waiting messages, oldest first, stopping at the first that does
    /// not get through.
    private func flush() async {
        guard !isSending, let endpoint = pairing.endpoint, saved.server == endpoint.baseURL else { return }
        isSending = true
        defer { isSending = false }
        while let message = saved.messages.first(where: { $0.state == .waiting }) {
            struct Body: Encodable {
                var id: String
                var text: String
                var context: CoachContext?
            }
            guard var request = endpoint.request(path: "/v1/coach/messages", method: "POST") else { return }
            request.timeoutInterval = 10
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try? JSONEncoder().encode(Body(id: message.id, text: message.text, context: message.context))
            guard let response = try? await transport.send(request) else {
                isOffline = true
                return
            }
            isOffline = false
            switch response.statusCode {
            case 200:
                guard let remote = try? JSONDecoder().decode(Remote.self, from: response.body) else { return }
                if apply(remote) { await afterReply() }
                save()
            case 401:
                pairing.needsPairing = true
                return
            case 404:
                saved.available = false
                save()
                return
            case 500...:
                return
            default:
                update(message.id) {
                    $0.state = .failed
                    $0.error = "The computer refused the message (\(response.statusCode))."
                }
                save()
            }
        }
    }

    @discardableResult
    private func poll(wait: Int) async -> Bool {
        guard let endpoint = pairing.endpoint, saved.server == endpoint.baseURL,
              var request = endpoint.request(path: "/v1/coach/messages?after=\(saved.cursor)&wait=\(wait)")
        else { return false }
        request.timeoutInterval = TimeInterval(wait + 10)
        guard let response = try? await transport.send(request) else {
            if !Task.isCancelled { isOffline = true }
            return false
        }
        // The pairing may have changed while this waited.
        guard saved.server == endpoint.baseURL, pairing.endpoint == endpoint else { return false }
        isOffline = false
        switch response.statusCode {
        case 200:
            guard let page = try? JSONDecoder().decode(Page.self, from: response.body) else { return false }
            pairing.needsPairing = false
            saved.available = true
            // The computer's chat was started over: what it owed is sent again.
            if page.cursor < saved.cursor {
                for index in saved.messages.indices
                where saved.messages[index].state == .queued || saved.messages[index].state == .working {
                    saved.messages[index].state = .waiting
                }
            }
            saved.cursor = page.cursor
            var answered = false
            for remote in page.messages where apply(remote) { answered = true }
            save()
            if answered { await afterReply() }
            return true
        case 401:
            pairing.needsPairing = true
        case 404:
            saved.available = false
            save()
        default:
            break
        }
        return false
    }

    /// Takes the server's word for one message. True when this is news that
    /// the coach has finished with it.
    private func apply(_ remote: Remote) -> Bool {
        let reply = remote.reply?.isEmpty == false ? remote.reply : nil
        if let index = saved.messages.firstIndex(where: { $0.id == remote.id }) {
            let before = saved.messages[index].state
            // A retry not yet posted outranks the old failure.
            if before == .waiting, remote.status == .failed { return false }
            saved.messages[index].state = remote.status
            saved.messages[index].reply = reply
            saved.messages[index].error = remote.error
            return before.isPending && !remote.status.isPending
        }
        saved.messages.append(CoachMessage(
            id: remote.id, text: remote.text, at: Date(timeIntervalSince1970: remote.at), state: remote.status,
            reply: reply, error: remote.error
        ))
        return false
    }

    private func update(_ id: String, _ change: (inout CoachMessage) -> Void) {
        guard let index = saved.messages.firstIndex(where: { $0.id == id }) else { return }
        change(&saved.messages[index])
    }

    private func save() {
        saved.messages = Array(saved.messages.suffix(200))
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? JSONEncoder().encode(saved).write(to: file, options: .atomic)
    }
}
