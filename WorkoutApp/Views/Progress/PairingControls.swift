import SwiftData
import SwiftUI
import VisionKit
import WorkoutCore
import WorkoutFlow

/// Which computer this phone is paired with, and the two ways to pair from
/// inside the app. The pairing page's button is the third.
struct PairingControls: View {
    @Environment(\.modelContext) private var modelContext
    private let pairing = LaptopPairing.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if pairing.needsPairing {
                Label("Pair this phone again", systemImage: "exclamationmark.triangle.fill")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Theme.matched)
                Text("\(pairing.computer ?? "Your computer") no longer accepts it. Nothing on this phone is lost. Make a new link there and open it here.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                disconnectButton
            } else if let computer = pairing.computer {
                HStack {
                    Label("Paired with \(computer)", systemImage: "checkmark.circle.fill")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Theme.beat)
                    Spacer()
                    disconnectButton
                }
            } else {
                Text("Not paired. On your computer, run pair.py, then scan or paste its link.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            PairingLinkButtons(onText: pair(with:))

            switch pairing.progress {
            case .idle:
                EmptyView()
            case .pairing:
                Label("Pairing…", systemImage: "arrow.triangle.2.circlepath")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            case .failed(let reason):
                Text(reason)
                    .font(.caption)
                    .foregroundStyle(Theme.missed)
            }
        }
        .onDisappear { pairing.dismissFailure() }
    }

    private var disconnectButton: some View {
        Button("Disconnect") { PhonePairing.disconnect() }
            .font(.caption)
            .foregroundStyle(Theme.dim)
            .accessibilityIdentifier("pairing-disconnect")
    }

    private func pair(with text: String) {
        guard let link = PairLink(text) else {
            pairing.reject("That is not a pairing link.")
            return
        }
        Task { await PhonePairing.pair(link, context: modelContext) }
    }
}

/// Scan the code the computer shows, or paste its link.
struct PairingLinkButtons: View {
    let onText: (String) -> Void
    @State private var isScanning = false

    var body: some View {
        HStack(spacing: 10) {
            #if !targetEnvironment(macCatalyst)
            if DataScannerViewController.isSupported {
                Button("Scan pairing code", systemImage: "qrcode.viewfinder") { isScanning = true }
                    .buttonStyle(.bordered)
            }
            #endif
            // The system's button reads the clipboard without asking.
            PasteButton(payloadType: String.self) { strings in
                let text = strings.first ?? ""
                Task { @MainActor in onText(text) }
            }
            .tint(Theme.cardHi)
            .accessibilityLabel("Paste link")
            Text("Paste link")
                .font(.caption)
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
        }
        .font(.subheadline)
        #if !targetEnvironment(macCatalyst)
        .sheet(isPresented: $isScanning) {
            CodeScanner { text in
                isScanning = false
                onText(text)
            }
            .ignoresSafeArea()
        }
        #endif
    }
}

#if !targetEnvironment(macCatalyst)
private struct CodeScanner: UIViewControllerRepresentable {
    let onCode: (String) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onCode: onCode) }

    func makeUIViewController(context: Context) -> DataScannerViewController {
        let scanner = DataScannerViewController(
            recognizedDataTypes: [.barcode(symbologies: [.qr])], isHighlightingEnabled: true
        )
        scanner.delegate = context.coordinator
        try? scanner.startScanning()
        return scanner
    }

    func updateUIViewController(_ scanner: DataScannerViewController, context: Context) {
        try? scanner.startScanning()
    }

    final class Coordinator: NSObject, DataScannerViewControllerDelegate {
        let onCode: (String) -> Void

        init(onCode: @escaping (String) -> Void) {
            self.onCode = onCode
        }

        func dataScanner(
            _ scanner: DataScannerViewController, didAdd items: [RecognizedItem], allItems: [RecognizedItem]
        ) {
            for case .barcode(let code) in items {
                if let text = code.payloadStringValue, PairLink(text) != nil {
                    scanner.stopScanning()
                    onCode(text)
                    return
                }
            }
        }
    }
}
#endif
