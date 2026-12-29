import SwiftData
import SwiftUI
import WorkoutCore
import WorkoutFlow

/// How the connection to the person's own computer stands: paired, or with
/// an address typed in.
@MainActor
struct ComputerConnection: Equatable {
    /// What to call the computer; nil when there is none.
    var name: String?
    /// The computer no longer accepts this phone.
    var needsPairing = false
    var isUnreachable = false

    var isConnected: Bool { name != nil && !needsPairing }

    static var current: ComputerConnection {
        let pairing = LaptopPairing.shared
        let publisher = ProgressPublisher.shared
        let typed = publisher.endpoint.flatMap { URL(string: $0.baseURL)?.host() }
        return ComputerConnection(
            name: pairing.computer ?? typed,
            needsPairing: pairing.needsPairing,
            isUnreachable: publisher.lastResult?.isUnreachable == true
        )
    }
}

struct ComputerSettingsView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(GitHubAuth.self) private var github: GitHubAuth?
    private let pairing = LaptopPairing.shared
    private let publisher = ProgressPublisher.shared
    private let health = HealthDailyPublisher.shared
    private let definitions = DefinitionSync.shared
    @State private var resending = false
    @State private var hasChecked = false

    private var connection: ComputerConnection { .current }

    var body: some View {
        if let name = connection.name {
            connected(name)
        } else {
            SettingsPage(
                title: "Computer and coach",
                note: "Keep your program and log on your own computer, and let a coach there read them. The app works without it."
            ) {
                connect.padding(.top, 20)
                SettingsSection {
                    SettingsWebLink(title: "How to set up the computer", symbol: "questionmark.circle", url: WebPages.connect)
                    SettingsPageLink(title: "Type the address", symbol: "keyboard", route: .computerAddress)
                }
                githubSection
            }
        }
    }

    // MARK: Connecting

    private var connect: some View {
        VStack(alignment: .leading, spacing: 8) {
            PairingLinkButtons(onText: pair(with:))
                .disabled(pairing.progress == .pairing)
            switch pairing.progress {
            case .idle: SettingsNote("Your computer shows a code to scan and a link to paste.")
            case .pairing: SettingsNote("Connecting…")
            case .failed(let reason): SettingsNote(reason)
            }
        }
        .onDisappear { pairing.dismissFailure() }
    }

    private func pair(with text: String) {
        guard let link = PairLink(text) else {
            pairing.reject("That link does not connect a computer. Make a new one on your computer.")
            return
        }
        Task { await PhonePairing.pair(link, context: modelContext) }
    }

    // MARK: Connected

    private func connected(_ name: String) -> some View {
        SettingsPage(
            title: "Computer and coach",
            note: "Your workouts go to your own computer. Programs and coach messages come back."
        ) {
            SettingsSection {
                SettingsRow(
                    name, symbol: "desktopcomputer", detail: Text(status(name)),
                    state: connection.needsPairing ? "Connect again" : connection.isUnreachable ? nil : "Connected",
                    stateColor: connection.needsPairing ? Theme.dim : Theme.beat
                )
            }
            if connection.needsPairing {
                connect.padding(.top, 20)
            }
            SettingsSection("Sent to this computer", footer: healthStatus) {
                SettingsRow("Workouts and body weight", symbol: "dumbbell", state: "After each")
                SettingsSwitch(title: "Daily Health summary", symbol: "heart", isOn: Binding(
                    get: { health.isEnabled },
                    set: { enabled in Task { await health.setEnabled(enabled) } }
                ))
            }
            SettingsSection(footer: hasChecked ? definitions.lastResult?.summary : nil) {
                action("Send now", symbol: "arrow.up.circle", isBusy: publisher.isPublishing && !resending) {
                    resending = false
                    send()
                }
                action("Check for a new program", symbol: "arrow.clockwise", isBusy: definitions.isChecking && !publisher.isPublishing) {
                    Task {
                        await definitions.check()
                        hasChecked = true
                    }
                }
                action("Send everything again", symbol: "arrow.triangle.2.circlepath", isBusy: publisher.isPublishing && resending) {
                    resending = true
                    publisher.forgetAcknowledgements()
                    send(resendAll: true)
                }
            }
            githubSection
            SettingsSection {
                Button {
                    PhonePairing.disconnect()
                } label: {
                    SettingsRow("Disconnect", titleColor: Theme.missed)
                }
                .buttonStyle(SettingsRowStyle())
                .accessibilityIdentifier("pairing-disconnect")
            }
        }
    }

    private func action(_ title: String, symbol: String, isBusy: Bool, run: @escaping () -> Void) -> some View {
        Button(action: run) {
            SettingsRow(title: title, symbol: symbol) {
                if isBusy { SwiftUI.ProgressView() }
            }
        }
        .buttonStyle(SettingsRowStyle())
        .disabled(publisher.isPublishing || definitions.isChecking)
    }

    private func send(resendAll: Bool = false) {
        Task { await PhonePairing.send(context: modelContext, mayAsk: true, resendAll: resendAll) }
    }

    private func status(_ name: String) -> String {
        if connection.needsPairing {
            return "It no longer accepts this phone. Nothing here is lost. Make a new link there and open it here."
        }
        let last = publisher.lastSentAt.map(Self.lastSent) ?? "Nothing sent yet"
        guard let result = publisher.lastResult, !result.isOff else { return last }
        if result.isUnreachable { return "Could not reach \(name). \(last)." }
        return result.isComplete ? last : result.summary
    }

    static func lastSent(_ date: Date) -> String {
        "Last sent \(TodayOffer.dayWord(date, from: .now)) at \(date.formatted(date: .omitted, time: .shortened))"
    }

    private var healthStatus: String {
        let what = "Sleep, steps, resting heart rate and energy, once a day."
        guard health.isEnabled else { return what }
        if let progress = health.progress { return "Sending: \(progress.done) of \(progress.total) months done." }
        if health.isRunning { return "Reading Apple Health…" }
        if let result = health.lastResult, result.failure != nil || result.rejected > 0 || result.sharedFrom != nil { return result.summary }
        return what
    }

    private var githubSection: some View {
        SettingsSection("Programs from GitHub") {
            SettingsPageLink(
                title: "GitHub", symbol: "chevron.left.forwardslash.chevron.right",
                state: github?.phase == .signedIn ? "On" : "Off", route: .githubSettings
            )
        }
    }
}

/// For a computer that shows no code: its address, typed.
struct ComputerAddressView: View {
    @State private var address = ProgressPublisher.shared.baseURLString
    @State private var password = ProgressPublisher.shared.token
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext

    var body: some View {
        SettingsPage(title: "Type the address", note: "For a computer that shows no code.") {
            SettingsSection(footer: "The address begins with http:// or https://.") {
                SettingsField(title: "Address", text: $address)
                    .keyboardType(.URL)
                SettingsField(title: "Password", text: $password, isSecret: true)
            }
            CTAButton(title: "Connect") {
                ProgressPublisher.shared.baseURLString = address
                ProgressPublisher.shared.token = password
                Task { await PhonePairing.send(context: modelContext) }
                dismiss()
            }
            .disabled(URL(string: address.trimmingCharacters(in: .whitespacesAndNewlines))?.host() == nil)
            .padding(.top, 20)
        }
    }
}
