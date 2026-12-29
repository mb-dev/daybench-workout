import SwiftUI
import VisionKit
import WorkoutCore
import WorkoutFlow

/// Scan the code the computer shows, or paste its link.
struct PairingLinkButtons: View {
    let onText: (String) -> Void
    @State private var isScanning = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            #if !targetEnvironment(macCatalyst)
            if DataScannerViewController.isSupported {
                Button("Scan the code") { isScanning = true }
                    .buttonStyle(.app(.main))
                    .accessibilityIdentifier("pairing-scan")
            }
            #endif
            PasteLinkButton(onText: onText)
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

/// The system's paste control in the look of a second button: it reads the
/// clipboard without a question. The words lie over it and take no taps.
private struct PasteLinkButton: View {
    let onText: (String) -> Void

    var body: some View {
        PasteControl(onText: onText)
            .frame(maxWidth: .infinity, minHeight: 50, maxHeight: 50)
            .overlay {
                Text("Paste a link instead")
                    .sessionFont(15, weight: .semibold)
                    .foregroundStyle(Theme.ink)
                    .accessibilityHidden(true)
                    .allowsHitTesting(false)
            }
            .clipShape(RoundedRectangle(cornerRadius: 12))
            .overlay {
                RoundedRectangle(cornerRadius: 12).strokeBorder(Theme.outline, lineWidth: 1)
                    .allowsHitTesting(false)
            }
    }
}

private struct PasteControl: UIViewRepresentable {
    let onText: (String) -> Void

    func makeCoordinator() -> Target { Target() }

    func makeUIView(context: Context) -> UIPasteControl {
        let look = UIPasteControl.Configuration()
        look.baseBackgroundColor = UIColor(Theme.bg)
        look.baseForegroundColor = UIColor(Theme.ink)
        look.displayMode = .iconOnly
        look.cornerStyle = .fixed
        look.cornerRadius = 12
        let control = UIPasteControl(configuration: look)
        control.contentHorizontalAlignment = .leading
        control.accessibilityLabel = "Paste a link instead"
        context.coordinator.onText = onText
        control.target = context.coordinator
        return control
    }

    func updateUIView(_ control: UIPasteControl, context: Context) {
        context.coordinator.onText = onText
    }

    final class Target: UIResponder {
        var onText: (String) -> Void = { _ in }

        override init() {
            super.init()
            pasteConfiguration = UIPasteConfiguration(forAccepting: NSString.self)
        }

        override func paste(itemProviders: [NSItemProvider]) {
            _ = itemProviders.first?.loadObject(ofClass: NSString.self) { [weak self] text, _ in
                let text = text as? String ?? ""
                Task { @MainActor in self?.onText(text) }
            }
        }
    }
}
