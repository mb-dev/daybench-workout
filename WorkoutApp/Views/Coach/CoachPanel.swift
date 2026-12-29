import SwiftUI
import WorkoutCore
import WorkoutFlow

/// Opens the chat with the coach. Shown only when the paired computer has one.
struct CoachButton<Content: View>: View {
    /// Read when a message is sent, so it says what is true then.
    let context: () -> CoachContext
    @ViewBuilder let label: () -> Content

    @State private var isPresented = false
    private let chat = CoachChat.shared

    var body: some View {
        if chat.isAvailable {
            Button {
                isPresented = true
            } label: {
                label()
            }
            .accessibilityLabel("Coach")
            .accessibilityIdentifier("coach-button")
            .sheet(isPresented: $isPresented) {
                CoachPanel(context: context)
            }
        }
    }
}

struct CoachPanel: View {
    let context: () -> CoachContext

    @Environment(\.dismiss) private var dismiss
    @State private var draft = ""
    private let chat = CoachChat.shared
    private let pairing = LaptopPairing.shared
    private static let bottom = "bottom"

    private var canSend: Bool {
        !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        NavigationStack {
            ScrollViewReader { scroll in
                ScrollView {
                    LazyVStack(spacing: 12) {
                        if chat.messages.isEmpty {
                            VStack(spacing: 12) {
                                Text("Ask your coach about today, or ask for a change to it.")
                                    .font(.subheadline)
                                Text("Messages go to your computer. The coach you connected there may send them, and your training log, to the AI service you chose. Its answers are not medical advice.")
                                    .font(.footnote)
                                PrivacyPolicyLink()
                            }
                            .foregroundStyle(Theme.dim)
                            .multilineTextAlignment(.center)
                            .padding(.top, 40)
                        }
                        ForEach(chat.messages) { message in
                            CoachExchange(message: message) {
                                Task { await chat.retry(message.id) }
                            }
                        }
                        if chat.isWorking {
                            HStack(spacing: 8) {
                                SwiftUI.ProgressView()
                                Text("Coach is working")
                                    .font(.subheadline)
                                    .foregroundStyle(Theme.dim)
                                Spacer()
                            }
                            .accessibilityElement(children: .combine)
                        }
                        Color.clear.frame(height: 1).id(Self.bottom)
                    }
                    .padding(16)
                }
                // Starts at the newest and stays there as it grows.
                .defaultScrollAnchor(.bottom, for: .initialOffset)
                .defaultScrollAnchor(.bottom, for: .sizeChanges)
                .scrollDismissesKeyboard(.interactively)
                .onChange(of: chat.messages) {
                    withAnimation { scroll.scrollTo(Self.bottom) }
                }
                .safeAreaInset(edge: .bottom) { composer }
            }
            .background(Theme.bg)
            .navigationTitle("Coach")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .preferredColorScheme(.dark)
        .onAppear { chat.open() }
        .onDisappear { chat.close() }
    }

    private var composer: some View {
        VStack(alignment: .leading, spacing: 8) {
            if pairing.needsPairing {
                Label("Pair this phone again, under Progress, Export.", systemImage: "exclamationmark.triangle")
                    .font(.subheadline)
                    .foregroundStyle(Theme.matched)
            } else if chat.isOffline {
                Label("Can't reach your computer. Messages will be sent when it can.", systemImage: "wifi.slash")
                    .font(.footnote)
                    .foregroundStyle(Theme.matched)
            }
            // Two lines at most, so large text leaves the chat its room.
            Text("Includes: \(context().summary)")
                .font(.caption)
                .foregroundStyle(Theme.dim)
                .lineLimit(2)
                .accessibilityLabel("Includes: \(context().summary)")
            HStack(alignment: .bottom, spacing: 8) {
                TextField("Message", text: $draft, axis: .vertical)
                    .font(.body)
                    .lineLimit(1...5)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(Theme.card, in: RoundedRectangle(cornerRadius: 18))
                    .overlay { RoundedRectangle(cornerRadius: 18).stroke(Theme.edge, lineWidth: 1) }
                    .accessibilityIdentifier("coach-field")
                Button {
                    send()
                } label: {
                    Image(systemName: "arrow.up.circle.fill")
                        .font(.title)
                        .foregroundStyle(canSend ? Theme.ink : Theme.faint)
                }
                .disabled(!canSend)
                .accessibilityLabel("Send")
                .accessibilityIdentifier("coach-send")
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.frame)
    }

    private func send() {
        let text = draft
        let included = context()
        draft = ""
        Task { await chat.send(text, context: included) }
    }
}

/// One of the owner's messages and what came of it.
private struct CoachExchange: View {
    let message: CoachMessage
    let onRetry: () -> Void

    var body: some View {
        VStack(spacing: 8) {
            HStack {
                Spacer(minLength: 40)
                bubble(Text(message.text), fill: Theme.cardHi)
                    .accessibilityLabel("You: \(message.text)")
            }
            if message.state == .waiting {
                note("Waiting to send", color: Theme.dim)
            }
            if message.state == .failed {
                VStack(alignment: .trailing, spacing: 6) {
                    note("Not answered. \(message.error ?? "Try again.")", color: Theme.missed)
                    Button("Retry", systemImage: "arrow.clockwise", action: onRetry)
                        .font(.subheadline.weight(.semibold))
                        .buttonStyle(.bordered)
                        .accessibilityIdentifier("coach-retry")
                }
                .frame(maxWidth: .infinity, alignment: .trailing)
            }
            if let reply = message.reply {
                HStack {
                    bubble(Text(formatted(reply)), fill: Theme.card)
                        .accessibilityLabel("Coach: \(reply)")
                    Spacer(minLength: 40)
                }
            }
        }
    }

    private func bubble(_ text: Text, fill: Color) -> some View {
        text
            .font(.body)
            .foregroundStyle(Theme.ink)
            .textSelection(.enabled)
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(fill, in: RoundedRectangle(cornerRadius: 14))
            .overlay { RoundedRectangle(cornerRadius: 14).stroke(Theme.edge, lineWidth: 1) }
    }

    private func note(_ text: String, color: Color) -> some View {
        Text(text)
            .font(.caption)
            .foregroundStyle(color)
            .multilineTextAlignment(.trailing)
            .frame(maxWidth: .infinity, alignment: .trailing)
    }

    /// Bold, links and code as written; line breaks kept.
    private func formatted(_ reply: String) -> AttributedString {
        (try? AttributedString(
            markdown: reply,
            options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        )) ?? AttributedString(reply)
    }
}
