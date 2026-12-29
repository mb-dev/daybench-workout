import Foundation
import SwiftData
import UIKit
import WorkoutCore
import WorkoutFlow

private struct KeychainPairingSecrets: PairingSecrets {
    private static let account = "laptop-pairing"

    func load() -> Data? {
        KeychainStore.string(for: Self.account).map { Data($0.utf8) }
    }

    func save(_ data: Data) {
        KeychainStore.set(String(decoding: data, as: UTF8.self), for: Self.account)
    }

    func delete() {
        KeychainStore.delete(account: Self.account)
    }
}

extension LaptopPairing {
    static let shared = LaptopPairing(secrets: KeychainPairingSecrets())
}

extension CoachChat {
    static let shared = CoachChat(pairing: .shared)
}

/// What the app does around `LaptopPairing`: a paired phone publishes to that
/// computer, with its own token, and syncs at once.
@MainActor
enum PhonePairing {
    /// The pairing outlives a deleted app and its settings do not, so a
    /// reinstalled app takes the address from the pairing and goes on.
    static func connect() {
        ProgressPublisher.shared.pairedToken = { LaptopPairing.shared.token(for: $0) }
        ProgressPublisher.shared.adoptAddress(of: .shared)
    }

    /// Stops everything that goes to the paired computer: training, Apple
    /// Health and the coach. What is on the phone stays.
    static func disconnect() {
        Task { await HealthDailyPublisher.shared.setEnabled(false) }
        CoachChat.shared.pause()
        ProgressPublisher.shared.baseURLString = ""
        LaptopPairing.shared.forget()
    }

    @discardableResult
    static func pair(_ link: PairLink, context: ModelContext) async -> Bool {
        connect()
        guard await LaptopPairing.shared.pair(link, device: UIDevice.current.name) else { return false }
        ProgressPublisher.shared.baseURLString = link.server
        Task {
            await CoachChat.shared.refresh()
            // Publishing looks for newer plans when it is done.
            await ProgressPublisher.shared.publishPending(context: context)
            await HealthDailyPublisher.shared.run(mayAsk: false, resendAll: true)
        }
        return true
    }

    /// Sends what changed: the log first, Apple Health after it. A computer
    /// that lost the log gets all of Health again too.
    static func send(context: ModelContext, mayAsk: Bool = false, resendAll: Bool = false) async {
        let log = await ProgressPublisher.shared.publishPending(context: context)
        guard !log.isUnreachable else { return }
        await HealthDailyPublisher.shared.run(mayAsk: mayAsk, resendAll: resendAll || log.startedOver)
    }

    /// The person deleted this entry; the computer is told at once.
    static func deleted(_ kind: ExportKind, id: String, context: ModelContext) {
        ProgressPublisher.shared.deleted(kind, id: id)
        Task { await send(context: context) }
    }
}
