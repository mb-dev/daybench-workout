import Foundation
import Testing
@testable import WorkoutFlow

private final class Secrets: PairingSecrets, @unchecked Sendable {
    var data: Data?
    func load() -> Data? { data }
    func save(_ data: Data) { self.data = data }
    func delete() { data = nil }
}

/// A stand-in for the computer: pairs, keeps messages, and answers when told.
private final class Computer: ProgressTransport, @unchecked Sendable {
    struct Stored {
        var id: String
        var text: String
        var status = "queued"
        var reply: String?
        var error: String?
        var seq: Int
    }

    private let lock = NSLock()
    var isReachable = true
    var pairStatus = 200
    var chatStatus = 200
    private(set) var messages: [Stored] = []
    private(set) var posted: [String] = []
    private(set) var tokens: [String] = []
    private var seq = 0

    func settle(_ id: String, reply: String? = nil, error: String? = nil) {
        lock.withLock {
            guard let index = messages.firstIndex(where: { $0.id == id }) else { return }
            seq += 1
            messages[index].status = error == nil ? "done" : "failed"
            messages[index].reply = reply
            messages[index].error = error
            messages[index].seq = seq
        }
    }

    func forget() {
        lock.withLock {
            messages = []
            seq = 0
        }
    }

    func send(_ request: URLRequest) async throws -> ProgressResponse {
        try lock.withLock { try answer(request) }
    }

    private func json(_ message: Stored) -> [String: Any] {
        var object: [String: Any] = ["id": message.id, "text": message.text, "at": 0, "status": message.status]
        object["reply"] = message.reply ?? NSNull()
        object["error"] = message.error ?? NSNull()
        return object
    }

    private func reply(_ status: Int, _ object: Any = [String: String]()) throws -> ProgressResponse {
        ProgressResponse(statusCode: status, body: try JSONSerialization.data(withJSONObject: object))
    }

    private func answer(_ request: URLRequest) throws -> ProgressResponse {
        guard isReachable else { throw URLError(.cannotConnectToHost) }
        let url = request.url!
        if url.path == "/v1/pair" { return try reply(pairStatus, ["token": "token-\(url.host()!)"]) }
        tokens.append(request.value(forHTTPHeaderField: "Authorization") ?? "")
        guard chatStatus == 200 else { return try reply(chatStatus) }
        if request.httpMethod == "POST" {
            let body = try JSONSerialization.jsonObject(with: request.httpBody!) as! [String: Any]
            let id = body["id"] as! String
            posted.append(id)
            if let index = messages.firstIndex(where: { $0.id == id }) {
                if messages[index].status == "failed" {
                    seq += 1
                    messages[index].status = "queued"
                    messages[index].error = nil
                    messages[index].seq = seq
                }
                return try reply(200, json(messages[index]))
            }
            seq += 1
            messages.append(Stored(id: id, text: body["text"] as! String, seq: seq))
            return try reply(200, json(messages.last!))
        }
        let after = Int(URLComponents(url: url, resolvingAgainstBaseURL: false)!
            .queryItems!.first { $0.name == "after" }!.value!)!
        let from = after > seq ? 0 : after
        return try reply(200, ["cursor": seq, "messages": messages.filter { $0.seq > from }.map(json)] as [String: Any])
    }
}

private let code = String(repeating: "a1", count: 12)

@MainActor
private struct Setup {
    let secrets = Secrets()
    let computer = Computer()
    let file = FileManager.default.temporaryDirectory.appending(path: "coach-\(UUID().uuidString)/chat.json")
    let pairing: LaptopPairing

    init() {
        pairing = LaptopPairing(secrets: secrets, transport: computer)
    }

    func pair(_ host: String = "workout.example.ts.net") async {
        #expect(await pairing.pair(PairLink("https://\(host)/pair/\(code)")!, device: "iPhone"))
    }

    func chat() -> CoachChat {
        CoachChat(pairing: pairing, transport: computer, file: file, retryDelay: .milliseconds(10))
    }
}

private let context = CoachContext(date: "2026-12-28", dayName: "Priority")

@Suite struct PairLinkTests {
    @Test func bothFormsGiveTheServerAndCode() throws {
        let page = try #require(PairLink("  https://workout.example.ts.net/pair/\(code)\n"))
        let app = try #require(PairLink("workout://pair?url=https%3A%2F%2Fworkout.example.ts.net&code=\(code)"))
        #expect(page == app)
        #expect(page.server == "https://workout.example.ts.net")
        #expect(page.code == code)
        #expect(PairLink("https://mac.example.ts.net:8443/pair/\(code)")?.server == "https://mac.example.ts.net:8443")
        #expect(PairLink("http://127.0.0.1:8787/pair/\(code)")?.server == "http://127.0.0.1:8787")
    }

    @Test func plainHTTPAndOtherThingsAreRefused() {
        for text in [
            "http://workout.example.ts.net/pair/\(code)",
            "http://100.64.0.1:8787/pair/\(code)",
            "workout://pair?url=http%3A%2F%2F100.64.0.1&code=\(code)",
            "workout://pair?url=https%3A%2F%2Fhost%2Fpath&code=\(code)",
            "workout://pair?url=https%3A%2F%2Fuser%40host&code=\(code)",
            "workout://pair?code=\(code)",
            "workout://other?url=https%3A%2F%2Fhost&code=\(code)",
            "https://workout.example.ts.net/pair/short",
            "https://workout.example.ts.net/\(code)",
            "hello",
        ] {
            #expect(PairLink(text) == nil, "\(text)")
        }
    }
}

@Suite @MainActor struct LaptopPairingTests {
    @Test func theTokenIsKeptAndGoesOnlyToItsServer() async {
        let setup = Setup()
        await setup.pair()
        let again = LaptopPairing(secrets: setup.secrets, transport: setup.computer)
        #expect(again.computer == "workout.example.ts.net")
        #expect(again.token(for: "https://workout.example.ts.net") == "token-workout.example.ts.net")
        #expect(again.token(for: "https://elsewhere.example") == nil)

        let defaults = UserDefaults(suiteName: "pairing-\(UUID().uuidString)")!
        let publisher = ProgressPublisher(defaults: defaults)
        publisher.pairedToken = { again.token(for: $0) }
        publisher.token = "typed"
        publisher.baseURLString = "https://workout.example.ts.net/"
        #expect(publisher.endpoint?.token == "token-workout.example.ts.net")
        publisher.baseURLString = "https://elsewhere.example"
        #expect(publisher.endpoint?.token == "typed")
    }

    @Test func disconnectingForgetsTheComputerAndItsToken() async {
        let setup = Setup()
        await setup.pair()
        let chat = setup.chat()
        await chat.refresh()
        #expect(chat.isAvailable)

        setup.pairing.forget()

        #expect(setup.secrets.data == nil)
        #expect(setup.pairing.computer == nil)
        #expect(setup.pairing.token(for: "https://workout.example.ts.net") == nil)
        #expect(!chat.isAvailable)
        let asked = setup.computer.tokens.count
        await chat.refresh()
        #expect(setup.computer.tokens.count == asked)
    }

    @Test func aUsedLinkSaysThePhoneIsStillConnected() async {
        let setup = Setup()
        let link = PairLink("https://workout.example.ts.net/pair/\(code)")!
        setup.computer.pairStatus = 403
        #expect(await setup.pairing.pair(link, device: "iPhone") == false)
        #expect(setup.pairing.failureTitle == "Not connected")
        #expect(setup.pairing.progress == .failed("That link was already used or is too old. Make a new one on your computer."))

        setup.computer.pairStatus = 200
        #expect(await setup.pairing.pair(link, device: "iPhone"))
        setup.computer.pairStatus = 403
        #expect(await setup.pairing.pair(link, device: "iPhone") == false)
        #expect(setup.pairing.failureTitle == "Link already used")
        #expect(setup.pairing.progress == .failed(
            "That link was already used or is too old. This phone is still connected to workout.example.ts.net."
        ))
    }

    @Test func aFailedPairingChangesNothingAndSaysWhy() async {
        let setup = Setup()
        await setup.pair()
        let link = PairLink("https://other.example/pair/\(code)")!
        setup.computer.pairStatus = 403
        #expect(await setup.pairing.pair(link, device: "iPhone") == false)
        #expect(setup.pairing.progress == .failed(
            "That link was already used or is too old. Make a new one on that computer. "
                + "This phone is still connected to workout.example.ts.net."
        ))
        #expect(setup.pairing.failureTitle == "Link already used")
        #expect(setup.pairing.linkToRetry == nil, "a refused link is of no more use")
        setup.computer.isReachable = false
        #expect(await setup.pairing.pair(link, device: "iPhone") == false)
        #expect(setup.pairing.computer == "workout.example.ts.net")
        #expect(setup.pairing.linkToRetry == link, "the code was not used, so it can be tried again")
        setup.computer.isReachable = true
        setup.computer.pairStatus = 200
        #expect(await setup.pairing.pair(link, device: "iPhone"))
        #expect(setup.pairing.linkToRetry == nil)
    }
}

@Suite @MainActor struct CoachChatTests {
    @Test func theCoachIsOfferedOnlyByAPairedServerThatHasOne() async {
        let setup = Setup()
        let chat = setup.chat()
        #expect(!chat.isAvailable)
        await chat.refresh()
        #expect(!chat.isAvailable)
        await setup.pair()
        setup.computer.chatStatus = 404
        await chat.refresh()
        #expect(!chat.isAvailable)
        setup.computer.chatStatus = 200
        await chat.refresh()
        #expect(chat.isAvailable)
        #expect(setup.computer.tokens.last == "Bearer token-workout.example.ts.net")
        // Still offered offline, and after a restart.
        setup.computer.isReachable = false
        await chat.refresh()
        #expect(chat.isAvailable)
        #expect(setup.chat().isAvailable)
    }

    @Test func messagesWaitOfflineAndAreSentOnceInOrder() async {
        let setup = Setup()
        await setup.pair()
        let chat = setup.chat()
        setup.computer.isReachable = false
        await chat.send("one", context: context)
        await chat.send("two", context: context)
        await chat.send("  ", context: context)
        #expect(chat.messages.map(\.state) == [.waiting, .waiting])
        #expect(chat.isOffline)
        chat.pause()

        setup.computer.isReachable = true
        let reopened = setup.chat()
        #expect(reopened.messages.map(\.text) == ["one", "two"])
        await reopened.refresh()
        await reopened.refresh()
        reopened.pause()
        #expect(setup.computer.messages.map(\.text) == ["one", "two"])
        #expect(setup.computer.posted == reopened.messages.map(\.id))
        #expect(reopened.messages.map(\.state) == [.queued, .queued])
        #expect(reopened.isWorking)
    }

    @Test func aReplyArrivesAndThePlansAreChecked() async {
        let setup = Setup()
        await setup.pair()
        let chat = setup.chat()
        var checks = 0
        chat.afterReply = { checks += 1 }
        await chat.send("change today", context: context)
        chat.pause()
        setup.computer.settle(chat.messages[0].id, reply: "Done.")
        await chat.refresh()
        await chat.refresh()
        #expect(chat.messages[0].state == .done)
        #expect(chat.messages[0].reply == "Done.")
        #expect(!chat.isWorking)
        #expect(checks == 1)
    }

    @Test func aReplyOfNoTextShowsNone() async {
        let setup = Setup()
        await setup.pair()
        let chat = setup.chat()
        await chat.send("ok", context: context)
        setup.computer.settle(chat.messages[0].id, reply: "")
        await chat.refresh()
        chat.pause()
        #expect(chat.messages[0].state == .done)
        #expect(chat.messages[0].reply == nil)
    }

    @Test func anOpenPanelFetchesTheReplyByItself() async throws {
        let setup = Setup()
        await setup.pair()
        let chat = setup.chat()
        await chat.send("hi", context: context)
        chat.open()
        setup.computer.settle(chat.messages[0].id, reply: "Hello.")
        for _ in 0..<200 where chat.messages[0].state != .done {
            try await Task.sleep(for: .milliseconds(10))
        }
        chat.close()
        chat.pause()
        #expect(chat.messages[0].reply == "Hello.")
    }

    @Test func aFailureCanBeRetriedUnderTheSameID() async {
        let setup = Setup()
        await setup.pair()
        let chat = setup.chat()
        await chat.send("hi", context: context)
        chat.pause()
        let id = chat.messages[0].id
        setup.computer.settle(id, error: "No open chat called Coach.")
        await chat.refresh()
        #expect(chat.messages[0].state == .failed)
        #expect(chat.messages[0].error == "No open chat called Coach.")
        await chat.retry(id)
        chat.pause()
        #expect(chat.messages[0].state == .queued)
        #expect(chat.messages[0].error == nil)
        #expect(setup.computer.posted == [id, id])
        #expect(setup.computer.messages.count == 1)
    }

    @Test func aChatStartedOverOnTheComputerIsSentWhatItOwed() async {
        let setup = Setup()
        await setup.pair()
        let chat = setup.chat()
        await chat.send("hi", context: context)
        await chat.refresh()
        chat.pause()
        setup.computer.forget()
        await chat.refresh()
        await chat.refresh()
        chat.pause()
        #expect(setup.computer.messages.map(\.text) == ["hi"])
    }

    @Test func aRemovedPhoneIsToldToPairAgainAndKeepsItsMessages() async {
        let setup = Setup()
        await setup.pair()
        let chat = setup.chat()
        await chat.refresh()
        setup.computer.chatStatus = 401
        await chat.send("hi", context: context)
        chat.pause()
        #expect(setup.pairing.needsPairing)
        #expect(chat.isAvailable)
        #expect(chat.messages.map(\.state) == [.waiting])

        setup.computer.chatStatus = 200
        await setup.pair()
        #expect(!setup.pairing.needsPairing)
        await chat.refresh()
        chat.pause()
        #expect(setup.computer.messages.map(\.text) == ["hi"])
    }

    @Test func anotherComputerHasItsOwnChat() async {
        let setup = Setup()
        await setup.pair()
        let chat = setup.chat()
        await chat.send("for the first", context: context)
        chat.pause()
        await setup.pair("second.example.ts.net")
        await chat.refresh()
        chat.pause()
        #expect(!chat.messages.contains { $0.state == .waiting })
    }
}
