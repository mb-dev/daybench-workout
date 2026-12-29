import SwiftData
import SwiftUI
import WorkoutCore
import WorkoutFlow

/// Pairing before there is a program, and what the computer turned out to
/// have. The first screen goes away by itself once a program is chosen.
struct ConnectComputerView: View {
    private static let setupURL = URL(string: "https://github.com/mb-dev/daybench-workout#add-your-computer-and-a-coach")!

    @Binding var openedLink: URL?
    let onPicked: (String) -> Void
    let onReadyMade: () -> Void

    private enum Step: Equatable {
        case pairing
        case loading
        case failed(String)
        case noProgram
        case startsLater(name: String, on: Date)
        case choose
    }

    @Environment(\.modelContext) private var modelContext
    @State private var step = Step.pairing
    private let pairing = LaptopPairing.shared

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                Text("Connect my computer")
                    .sessionFont(24, weight: .bold)
                    .foregroundStyle(Theme.ink)
                content
            }
            .padding(20)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(Theme.bg)
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(Theme.bg, for: .navigationBar)
        .onChange(of: openedLink, initial: true) { _, link in
            guard let link else { return }
            openedLink = nil
            pair(with: link.absoluteString)
        }
        .onAppear {
            // Paired on an earlier try, with no program there yet.
            if openedLink == nil, step == .pairing, ProgressPublisher.shared.endpoint != nil { load() }
        }
        .onDisappear { pairing.dismissFailure() }
    }

    @ViewBuilder
    private var content: some View {
        switch step {
        case .pairing:
            introduction
            switch pairing.progress {
            case .idle:
                EmptyView()
            case .pairing:
                waiting("Connecting…")
            case .failed(let reason):
                failure(reason, retry: pairing.linkToRetry.map { link in { pair(link) } })
            }
        case .loading:
            waiting("Connected to \(computer). Getting your program…")
        case .failed(let reason):
            failure("Connected to \(computer), but the program did not arrive: \(reason)", retry: load)
        case .noProgram:
            result("Connected. There is no program on \(computer) yet.",
                   note: "Start with the ready-made one now, or add one on the computer and check again.")
        case .startsLater(let name, let date):
            result("Connected. \(name) starts \(date.formatted(.dateTime.weekday(.wide).month().day())).",
                   note: "It takes over by itself that day. Until then you can train on the ready-made one.")
        case .choose:
            Text("Connected. Which program do you want to run?")
                .sessionFont(14)
                .foregroundStyle(Theme.ink)
            ForEach(FirstRun.addedPrograms()) { program in
                CTAButton(title: program.name, isProminent: false) { onPicked(program.id) }
            }
        }
    }

    private var computer: String { pairing.computer ?? "your computer" }

    private var introduction: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Your computer runs a small free program that keeps your training plan and log. The phone and the computer both need Tailscale, a free private network, signed in to the same account. When it is set up, the computer shows a pairing code and a link.")
                .sessionFont(14)
                .foregroundStyle(Theme.ink)
                .fixedSize(horizontal: false, vertical: true)
            Link("How to set up the computer", destination: Self.setupURL)
                .sessionFont(14, weight: .semibold)
                .underline()
                .foregroundStyle(Theme.ink)
                .accessibilityIdentifier("connect-setup")
            PairingLinkButtons(onText: pair(with:))
            .padding(.top, 6)
            .disabled(pairing.progress == .pairing)
        }
    }

    private func waiting(_ text: String) -> some View {
        HStack(spacing: 10) {
            SwiftUI.ProgressView()
            Text(text)
                .sessionFont(14)
                .foregroundStyle(Theme.dim)
        }
    }

    private func failure(_ reason: String, retry: (() -> Void)?) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(reason)
                .sessionFont(14, weight: .semibold)
                .foregroundStyle(Theme.missed)
                .fixedSize(horizontal: false, vertical: true)
            if let retry {
                Text("Check that:\n• the computer is on, awake and running the program\n• Tailscale is on, on both, with the same account")
                    .sessionFont(13)
                    .foregroundStyle(Theme.ink)
                    .fixedSize(horizontal: false, vertical: true)
                CTAButton(title: "Try again", action: retry)
                    .accessibilityIdentifier("connect-retry")
            }
        }
    }

    private func result(_ title: String, note: String) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(title)
                .sessionFont(16, weight: .semibold)
                .foregroundStyle(Theme.ink)
            Text(note)
                .sessionFont(13)
                .foregroundStyle(Theme.dim)
            CTAButton(title: "Start the ready-made program", action: onReadyMade)
                .accessibilityIdentifier("connect-ready-made")
            CTAButton(title: "Check again", isProminent: false, action: load)
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private func pair(with text: String) {
        guard let link = PairLink(text) else {
            step = .pairing
            return pairing.reject("That is not a pairing link.")
        }
        pair(link)
    }

    private func pair(_ link: PairLink) {
        step = .pairing
        Task {
            if await PhonePairing.pair(link, context: modelContext) { await fetch() }
        }
    }

    private func load() {
        Task { await fetch() }
    }

    private func fetch() async {
        step = .loading
        let outcome = await DefinitionSync.shared.checkNow()
        guard ProgramProgressStore.shared.activePlanID == nil else { return }
        if case .failed(let reason) = outcome.outcome {
            step = .failed(reason)
            return
        }
        let added = FirstRun.addedPrograms()
        if let next = AthleteStore.shared.upcoming(on: .now) {
            let name = ContentRegistry.shared.snapshot.program(id: next.program)?.name ?? "Your program"
            step = .startsLater(name: name, on: next.start)
        } else if added.count == 1 {
            onPicked(added[0].id)
        } else {
            step = added.isEmpty ? .noProgram : .choose
        }
    }
}
