import Foundation
import WatchConnectivity
import WorkoutCore

/// WatchConnectivity is the pre-HealthKit control plane. It lets the Watch
/// report authorization/startup state before a mirrored workout exists, and
/// lets a phone-launched workout prove that its owning iPhone session is still
/// alive.
@MainActor
final class WatchCompanionCoordinator: NSObject {
    static let shared = WatchCompanionCoordinator()

    var onMessage: ((WatchCompanionMessage) -> Void)?
    var onHapticSchedule: ((WatchHapticSchedule) -> Void)?
    var onSessionCard: ((WatchSessionCard) -> Void)?
    var onToday: ((WatchToday) -> Void)?

    private override init() {
        super.init()
    }

    func activate() {
        guard WCSession.isSupported() else { return }
        let session = WCSession.default
        session.delegate = self
        session.activate()
        receiveApplicationContext(session.receivedApplicationContext)
    }

    func sendStatus(_ status: WatchCompanionMessage.Status, sessionID: String?, detail: String? = nil) {
        send(WatchCompanionMessage(
            kind: .status,
            status: status,
            sessionID: sessionID,
            detail: detail
        ))
    }

    func requestReconnect(sessionID: String?) {
        send(WatchCompanionMessage(
            kind: .reconnectRequest,
            sessionID: sessionID
        ))
    }

    /// Asks the phone to start today's workout; the message wakes its app
    /// when that is not running. Nil when the phone could not be reached.
    func requestStart() async -> WatchStartAnswer? {
        guard WCSession.isSupported(), WCSession.default.activationState == .activated else { return nil }
        let data: Data? = await withCheckedContinuation { continuation in
            // Both are called on a queue of WatchConnectivity's own.
            let answered: @Sendable ([String: Any]) -> Void = { reply in
                continuation.resume(returning: reply[WatchStartAnswer.key] as? Data)
            }
            let failed: @Sendable (any Error) -> Void = { _ in continuation.resume(returning: nil) }
            WCSession.default.sendMessage([WatchStartAnswer.request: true], replyHandler: answered, errorHandler: failed)
        }
        return WatchTodayCodec.decode(from: data)
    }

    private func send(_ message: WatchCompanionMessage) {
        guard WCSession.isSupported(), let data = WatchCompanionMessageCodec.encode(message) else { return }
        let session = WCSession.default
        try? session.updateApplicationContext(["watchCompanionMessage": data])
        if session.isReachable {
            session.sendMessageData(data, replyHandler: nil)
        }
    }

    private func receiveApplicationContext(_ context: [String: Any]) {
        if let data = context["watchCompanionMessage"] as? Data {
            receive(data)
        }
        if let data = context["watchHapticSchedule"] as? Data,
           let schedule = WatchHapticScheduleCodec.decode(data) {
            onHapticSchedule?(schedule)
        }
        if let data = context["watchSessionCard"] as? Data,
           let card = WatchSessionCardCodec.decode(data) {
            onSessionCard?(card)
        }
        if let today = WatchTodayCodec.decode(WatchToday.self, from: context[WatchTodayCodec.key] as? Data) {
            onToday?(today)
        }
    }

    private func receive(_ data: Data) {
        guard let message = WatchCompanionMessageCodec.decode(data) else { return }
        receive(message)
    }

    private func receive(_ message: WatchCompanionMessage) {
        onMessage?(message)
    }
}

extension WatchCompanionCoordinator: WCSessionDelegate {
    nonisolated func session(
        _ session: WCSession,
        activationDidCompleteWith activationState: WCSessionActivationState,
        error: Error?
    ) {
        let context = session.receivedApplicationContext
        let message = (context["watchCompanionMessage"] as? Data).flatMap(WatchCompanionMessageCodec.decode)
        let schedule = (context["watchHapticSchedule"] as? Data).flatMap(WatchHapticScheduleCodec.decode)
        let card = (context["watchSessionCard"] as? Data).flatMap(WatchSessionCardCodec.decode)
        let today = WatchTodayCodec.decode(WatchToday.self, from: context[WatchTodayCodec.key] as? Data)
        Task { @MainActor in
            if let message { self.receive(message) }
            if let schedule { self.onHapticSchedule?(schedule) }
            if let card { self.onSessionCard?(card) }
            if let today { self.onToday?(today) }
        }
    }

    nonisolated func session(_ session: WCSession, didReceiveApplicationContext applicationContext: [String: Any]) {
        let message = (applicationContext["watchCompanionMessage"] as? Data).flatMap(WatchCompanionMessageCodec.decode)
        let schedule = (applicationContext["watchHapticSchedule"] as? Data).flatMap(WatchHapticScheduleCodec.decode)
        let card = (applicationContext["watchSessionCard"] as? Data).flatMap(WatchSessionCardCodec.decode)
        let today = WatchTodayCodec.decode(WatchToday.self, from: applicationContext[WatchTodayCodec.key] as? Data)
        Task { @MainActor in
            if let message { self.receive(message) }
            if let schedule { self.onHapticSchedule?(schedule) }
            if let card { self.onSessionCard?(card) }
            if let today { self.onToday?(today) }
        }
    }

    nonisolated func session(_ session: WCSession, didReceiveMessage message: [String: Any]) {
        guard let today = WatchTodayCodec.decode(WatchToday.self, from: message[WatchTodayCodec.key] as? Data) else { return }
        Task { @MainActor in self.onToday?(today) }
    }

    nonisolated func session(_ session: WCSession, didReceiveMessageData messageData: Data) {
        Task { @MainActor in
            if let message = WatchCompanionMessageCodec.decode(messageData) {
                self.receive(message)
            } else if let schedule = WatchHapticScheduleCodec.decode(messageData) {
                self.onHapticSchedule?(schedule)
            } else if let card = WatchSessionCardCodec.decode(messageData) {
                self.onSessionCard?(card)
            }
        }
    }
}
