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
                Label("Connect this phone again", systemImage: "exclamationmark.triangle.fill")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Theme.matched)
                Text("\(pairing.computer ?? "Your computer") no longer accepts it. Nothing on this phone is lost. Make a new link there and open it here.")
                    .font(.caption)
                    .foregroundStyle(Theme.dim)
                disconnectButton
            } else if let computer = pairing.computer {
                HStack {
                    if ProgressPublisher.shared.lastResult?.isUnreachable == true {
                        Label("Could not reach \(computer)", systemImage: "exclamationmark.triangle.fill")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(Theme.matched)
                    } else {
                        Label("Connected to \(computer)", systemImage: "checkmark.circle.fill")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(Theme.beat)
                    }
                    Spacer()
                    disconnectButton
                }
            } else {
                Text("Not connected. Your computer shows a code and a link when it is set up.")
                    .font(.caption)
                    .foregroundStyle(Theme.dim)
            }

            PairingLinkButtons(onText: pair(with:))

            switch pairing.progress {
            case .idle:
                EmptyView()
            case .pairing:
                Label("Connecting…", systemImage: "arrow.triangle.2.circlepath")
                    .font(.caption)
                    .foregroundStyle(Theme.dim)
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
            .buttonStyle(.app(.destructive, fillsWidth: false))
            .accessibilityIdentifier("pairing-disconnect")
    }

    private func pair(with text: String) {
        guard let link = PairLink(text) else {
            pairing.reject("That link does not connect a computer. Make a new one on your computer.")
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
        VStack(alignment: .leading, spacing: 6) {
            #if !targetEnvironment(macCatalyst)
            if DataScannerViewController.isSupported {
                Button("Scan the code", systemImage: "qrcode.viewfinder") { isScanning = true }
                    .buttonStyle(.app(.main))
                    .accessibilityIdentifier("pairing-scan")
            }
            #endif
            // The system's button reads the clipboard without asking.
            PasteButton(payloadType: String.self) { strings in
                let text = strings.first ?? ""
                Task { @MainActor in onText(text) }
            }
            .labelStyle(.iconOnly)
            .tint(Theme.cardHi)
            .accessibilityLabel("Paste a link instead")
            .overlay(alignment: .leading) {
                Text("Paste a link instead")
                    .sessionFont(15, weight: .semibold)
                    .foregroundStyle(Theme.ink)
                    .fixedSize()
                    .offset(x: 56)
                    .accessibilityHidden(true)
                    .allowsHitTesting(false)
            }
            .frame(minHeight: 44)
        }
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
