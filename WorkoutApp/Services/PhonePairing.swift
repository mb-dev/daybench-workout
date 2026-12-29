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
    static func connect() {
        ProgressPublisher.shared.pairedToken = { LaptopPairing.shared.token(for: $0) }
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
            await HealthDailyPublisher.shared.run(mayAsk: false)
        }
        return true
    }
}
