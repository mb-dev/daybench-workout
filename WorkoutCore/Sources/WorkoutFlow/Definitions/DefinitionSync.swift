import Foundation
import Observation
import WorkoutCore

/// One definition the laptop offers, as its index lists it.
public struct DefinitionOffer: Equatable, Sendable, Decodable {
    /// "programs" or "packs" — the folder the file lives in on the laptop.
    public var kind: String
    public var id: String
    public var version: String
    public var sha256: String

    var definitionKind: DefinitionHeader.Kind? {
        switch kind {
        case "programs": .program
        case "packs": .pack
        default: nil
        }
    }

    var key: String? { definitionKind.map { "\($0.rawValue)/\(id)" } }
}

/// What one `DefinitionSync.check` did.
public struct DefinitionSyncResult: Equatable, Sendable {
    public enum Outcome: Equatable, Sendable {
        /// No laptop address is configured; nothing was attempted.
        case off
        /// Nothing the laptop offers is newer than what is active.
        case upToDate
        /// These definitions ("program/strength-conditioning-v3 1.1") are
        /// now active.
        case activated([String])
        /// A session is in progress; definitions never change under one.
        /// The next check (launch, foreground, publish) tries again.
        case deferred
        /// The check stopped and changed nothing.
        case failed(String)
    }

    public var outcome: Outcome
    /// Coach workouts the check did not take, each named with the reason.
    public var refusedWorkouts: [String] = []

    public init(_ outcome: Outcome, refusedWorkouts: [String] = []) {
        self.outcome = outcome
        self.refusedWorkouts = refusedWorkouts
    }

    /// One line for the UI.
    public var summary: String {
        ([outcomeSummary] + refusedWorkouts.map { $0.hasSuffix(".") ? $0 : "\($0)." }).joined(separator: " ")
    }

    private var outcomeSummary: String {
        switch outcome {
        case .off: "Not connected. Connect your computer to get programs from it."
        case .upToDate: "Up to date."
        case .activated(let names): "New: \(names.joined(separator: ", "))."
        case .deferred: "You are training. It checks again afterwards."
        case .failed(let reason): "Not updated: \(reason)"
        }
    }
}

/// Pulls newer program and exercise-pack editions from the owner's laptop
/// (`scripts/progress/server.py`, `GET /v1/definitions`), over the same
/// address and token as `ProgressPublisher`.
///
/// Rules, in the order they bite:
/// - A check is silent: unreachable, refused, a bad hash or a file that
///   fails validation all end as a `failed` result and leave the active
///   definitions untouched. There is no alert and no retry loop; the next
///   trigger simply checks again.
/// - Only a strictly higher `DefinitionVersion` than the active one is
///   downloaded. The built-in copy, a GitHub copy or an earlier laptop
///   copy of the same or a newer edition is never replaced (no downgrade).
/// - Nothing is applied while a session is in progress.
/// - Each download must hash to what the index promised and be the very
///   definition and edition it was offered as.
/// - The whole resulting content set validates all-or-nothing through
///   `ContentImporter` (`ContentActivation.activateOverlay`); one bad file
///   rejects every file of the check.
@MainActor
@Observable
public final class DefinitionSync {
    public static let shared = DefinitionSync()

    public private(set) var lastResult: DefinitionSyncResult?
    public private(set) var lastCheckAt: Date?
    public private(set) var isChecking = false

    /// A check was asked for while one ran, which may have read the laptop
    /// before whatever prompted the request.
    @ObservationIgnored private var askedAgain = false

    /// Whether a session is in progress or waiting to be resumed. Set by the
    /// app; checks defer while it answers true.
    @ObservationIgnored public var isSessionActive: @MainActor () -> Bool = { false }
    /// Called after new definitions became live, so views re-resolve.
    @ObservationIgnored public var onActivated: @MainActor () -> Void = {}

    @ObservationIgnored private let endpoint: @MainActor () -> ProgressEndpoint?
    @ObservationIgnored private let transport: any ProgressTransport
    @ObservationIgnored private let registry: ContentRegistry
    @ObservationIgnored private let versionStore: ContentVersionStore
    @ObservationIgnored private let versionsRoot: URL?
    @ObservationIgnored private let weekPlans: WeekPlanStore
    @ObservationIgnored private let now: () -> Date
    @ObservationIgnored private let coachWorkouts: CoachWorkoutStore
    @ObservationIgnored private let gyms: GymStore
    @ObservationIgnored private let athlete: AthleteStore
    @ObservationIgnored private let programStore: ProgramProgressStore
    @ObservationIgnored private let activeProgramID: () -> String

    public init(
        endpoint: @escaping @MainActor () -> ProgressEndpoint? = { ProgressPublisher.shared.endpoint },
        transport: any ProgressTransport = URLSessionProgressTransport(),
        registry: ContentRegistry = .shared,
        versionStore: ContentVersionStore = .shared,
        versionsRoot: URL? = nil,
        weekPlans: WeekPlanStore = .shared,
        coachWorkouts: CoachWorkoutStore = .shared,
        gyms: GymStore = .shared,
        athlete: AthleteStore = .shared,
        programStore: ProgramProgressStore = .shared,
        activeProgramID: @escaping () -> String = { ProgramLibrary.activePlanID() },
        now: @escaping () -> Date = { .now }
    ) {
        self.weekPlans = weekPlans
        self.coachWorkouts = coachWorkouts
        self.gyms = gyms
        self.athlete = athlete
        self.programStore = programStore
        self.activeProgramID = activeProgramID
        self.endpoint = endpoint
        self.transport = transport
        self.registry = registry
        self.versionStore = versionStore
        self.versionsRoot = versionsRoot
        self.now = now
    }

    /// Where the active definitions came from, for Settings, Program.
    public var activeOriginDescription: String {
        guard case .directory(_, _, let origin) = registry.snapshot.source else { return "Comes with the app" }
        return origin.hasPrefix(Self.originPrefix) ? "From your computer" : "From GitHub"
    }

    static let originPrefix = "laptop:"

    /// Tells the laptop this app takes definitions that replaced built-in
    /// ones; an older app, which still has them built in, is not offered them.
    public static let contentHeader = "X-Workout-Content"
    public static let contentLevel = "2"

    // MARK: - Waiting for the training

    /// Whether the athlete's training still has to arrive: the phone's
    /// program is not in the app, or only part of what goes with it is.
    public var isWaitingForTraining: Bool {
        _ = lastResult
        return athlete.awaitingTraining || registry.snapshot.program(id: ProgramLibrary.activePlanID(store: programStore)) == nil
    }

    /// Notes at launch that the phone's program is not here. It stays noted
    /// until the program, its gym and the athlete file have all arrived.
    public func noteMissingTraining() {
        guard programStore.activePlanID != nil,
              registry.snapshot.program(id: ProgramLibrary.activePlanID(store: programStore)) == nil else { return }
        athlete.setAwaitingTraining(true)
    }

    @discardableResult
    public func check() async -> DefinitionSyncResult {
        guard !isChecking else {
            askedAgain = true
            return DefinitionSyncResult(.failed("a check is already running"))
        }
        var result = await checkOnce()
        while askedAgain {
            askedAgain = false
            result = await checkOnce()
        }
        return result
    }

    /// A check that began after this was called: one already running is
    /// waited for first.
    public func checkNow() async -> DefinitionSyncResult {
        while isChecking { try? await Task.sleep(for: .milliseconds(100)) }
        return await check()
    }

    private func checkOnce() async -> DefinitionSyncResult {
        guard let endpoint = endpoint() else { return record(.init(.off)) }
        isChecking = true
        defer { isChecking = false }

        noteMissingTraining()
        // Fetching what is missing only adds to what there is, so a running
        // session does not hold it back.
        if isSessionActive(), !isWaitingForTraining { return record(.init(.deferred)) }
        do {
            // Asked first, so that nothing is put into effect half way.
            let file = await pullAthlete(from: endpoint)
            let definitions = try await pull(from: endpoint)
            guard definitions.outcome != .deferred else { return record(definitions) }
            // A refused week plan does not hold back the coach's workouts.
            var installed: [String] = []
            var weekPlanFailure: Failure?
            do {
                installed = try await pullWeekPlans(from: endpoint)
            } catch let failure as Failure {
                weekPlanFailure = failure
            }
            // Before the workouts, which may name a gym.
            let gymSync = await syncGyms(with: endpoint)
            if gymSync.changed { installed.append("gyms") }
            if athlete.apply(to: programStore, on: now(), isInstalled: { registry.snapshot.program(id: $0) != nil }) {
                onActivated()
            }
            await pushAthlete(to: endpoint)
            if athlete.awaitingTraining {
                if let missing = missingTraining(athlete: file, gyms: gymSync.ok) {
                    return record(.init(.failed(missing)))
                }
                athlete.setAwaitingTraining(false)
                onActivated()
                installed.append("your training")
            }
            let workouts = await pullWorkouts(from: endpoint)
            var result = weekPlanFailure.map { DefinitionSyncResult(.failed($0.reason)) }
                ?? merge(definitions, installed: installed + (workouts.changed ? ["coach workouts"] : []))
            result.refusedWorkouts = workouts.refused
            return record(result)
        } catch let error as ContentValidationError {
            return record(.init(.failed("refused, \(error.description)")))
        } catch let failure as Failure {
            return record(.init(.failed(failure.reason)))
        } catch {
            return record(.init(.failed("could not reach your computer (\(error.localizedDescription))")))
        }
    }

    // MARK: - Internals

    private struct Failure: Error {
        var reason: String
    }

    private enum AthleteAnswer {
        case received, none, unpaired, unreachable
    }

    /// Why the wait is not over, or `nil` when everything is here.
    private func missingTraining(athlete answer: AthleteAnswer, gyms reached: Bool) -> String? {
        switch answer {
        case .unpaired: return "pair this phone with your computer"
        case .unreachable: return "could not reach your computer"
        case .none: return "your computer has no athlete file"
        case .received: break
        }
        if !reached { return "your gyms did not arrive" }
        if registry.snapshot.program(id: ProgramLibrary.activePlanID(store: programStore)) == nil {
            return "your computer did not offer your program"
        }
        if let gym = athlete.usualGymID, gyms.gym(id: gym) == nil { return "your usual gym is not on your computer" }
        return nil
    }

    private func pullAthlete(from endpoint: ProgressEndpoint) async -> AthleteAnswer {
        guard let request = endpoint.request(path: "/v1/athlete"),
              let response = try? await transport.send(request) else { return .unreachable }
        switch response.statusCode {
        case 200:
            guard let file = try? JSONDecoder().decode(AthleteFile.self, from: response.body),
                  file.kind == AthleteFile.kind, file.schemaVersion <= AthleteFile.currentSchemaVersion else {
                return .unreachable
            }
            athlete.noteStartDates(of: programStore, at: now())
            if athlete.adopt(file, programStore: programStore) { onActivated() }
            return .received
        case 401: return .unpaired
        case 404: return .none
        default: return .unreachable
        }
    }

    /// Sends a gym choice or start date changed on the phone.
    private func pushAthlete(to endpoint: ProgressEndpoint) async {
        athlete.noteStartDates(of: programStore, at: now())
        let state = athlete.state
        guard state.unsent,
              var request = endpoint.request(path: "/v1/athlete", method: "PUT"),
              let data = try? JSONEncoder().encode(state.file) else { return }
        request.httpBody = data
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        guard let response = try? await transport.send(request), response.statusCode == 200,
              let current = try? JSONDecoder().decode(AthleteFile.self, from: response.body) else { return }
        athlete.accepted(state.file)
        if current != state.file, athlete.adopt(current, programStore: programStore) { onActivated() }
    }

    private func pull(from endpoint: ProgressEndpoint) async throws -> DefinitionSyncResult {
        let active = ContentActivation.activeDefinitions(versionStore: versionStore)
        let wanted = try await fetchIndex(from: endpoint).filter { offer in
            guard let key = offer.key, let offered = DefinitionVersion(offer.version) else { return false }
            return active[key].map { offered > $0 } ?? true
        }
        guard !wanted.isEmpty else { return DefinitionSyncResult(.upToDate) }

        var files: [ContentActivation.File] = []
        for offer in wanted {
            files.append((name: "\(offer.kind)-\(offer.id).json", data: try await download(offer, from: endpoint)))
        }

        // A session may have started while the files were in flight.
        if isSessionActive(), !isWaitingForTraining { return DefinitionSyncResult(.deferred) }
        guard try ContentActivation.activateOverlay(
            files: files,
            origin: Self.originPrefix + endpoint.baseURL,
            registry: registry,
            versionStore: versionStore,
            versionsRoot: versionsRoot,
            now: now()
        ) != nil else { return DefinitionSyncResult(.upToDate) }
        onActivated()
        return DefinitionSyncResult(.activated(wanted.map { "\($0.definitionKind?.rawValue ?? $0.kind)/\($0.id) \($0.version)" }))
    }

    /// Week plans ride the same address: the laptop serves every plan in
    /// its `week-plans` folder and the store decides what installs (a plan
    /// for a program that is not installed, or one that would change a
    /// begun week's picks, is refused). Runs after definitions so a plan
    /// can name an exercise that arrived in the same check. A laptop that
    /// does not know the route yet (404) simply has no plans.
    private func pullWeekPlans(from endpoint: ProgressEndpoint) async throws -> [String] {
        guard let request = endpoint.request(path: "/v1/week-plans") else {
            throw Failure(reason: "the address of your computer is not valid")
        }
        let response = try await transport.send(request)
        if response.statusCode == 404 { return [] }
        guard response.statusCode == 200 else {
            throw Failure(reason: "your computer answered \(response.statusCode) to the week plans")
        }
        guard let plans = try? JSONDecoder().decode([WeekPlan].self, from: response.body) else {
            throw Failure(reason: "the week plans are not readable")
        }
        var installed: [String] = []
        for plan in plans.sorted(by: { $0.id < $1.id }) {
            do {
                let program = registry.snapshot.programs.first { $0.id == plan.programID }
                if try weekPlans.install(plan, program: program, now: now()) {
                    installed.append("week plan \(plan.weekStart)")
                }
            } catch {
                throw Failure(reason: "week plan \(plan.weekStart) refused. \(error)")
            }
        }
        if !installed.isEmpty { onActivated() }
        return installed
    }

    /// Takes the laptop's gyms and sends it the ones changed here; the later
    /// edit of each wins. The laptop only talks gyms to a paired phone, and
    /// anything else leaves them as they are, to be tried again.
    private func syncGyms(with endpoint: ProgressEndpoint) async -> (ok: Bool, changed: Bool) {
        guard let request = endpoint.request(path: "/v1/gyms"),
              let response = try? await transport.send(request),
              response.statusCode == 200,
              let body = try? JSONSerialization.jsonObject(with: response.body) as? [String: Any],
              let files = body["gyms"] as? [[String: Any]] else { return (false, false) }
        var changed = gyms.adopt(files.compactMap { file in
            (try? JSONSerialization.data(withJSONObject: file)).flatMap { try? JSONDecoder().decode(Gym.self, from: $0) }
        })
        for gym in gyms.unsent {
            let id = gym.id.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed.subtracting(CharacterSet(charactersIn: "/"))) ?? gym.id
            guard var request = endpoint.request(path: "/v1/gyms/\(id)", method: "PUT"),
                  let data = try? JSONEncoder().encode(gym) else { continue }
            request.httpBody = data
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            guard let response = try? await transport.send(request), response.statusCode == 200,
                  let current = try? JSONDecoder().decode(Gym.self, from: response.body) else { continue }
            if gyms.adopt([current]) { changed = true }
        }
        if changed { onActivated() }
        return (true, changed)
    }

    /// Coach workouts, from the same address. Each is checked on its own,
    /// so this never fails the check: a laptop that does not answer, or has
    /// no workouts folder (404), changes nothing.
    private func pullWorkouts(from endpoint: ProgressEndpoint) async -> CoachWorkoutStore.SyncResult {
        var unchanged = CoachWorkoutStore.SyncResult()
        guard let request = endpoint.request(path: "/v1/workouts"),
              let response = try? await transport.send(request),
              response.statusCode == 200 else { return unchanged }
        guard let body = try? JSONSerialization.jsonObject(with: response.body) as? [String: Any],
              let files = body["workouts"] as? [[String: Any]] else {
            unchanged.refused = ["The workouts on your computer are not readable"]
            return unchanged
        }
        // A session may have started while the request was in flight.
        guard !isSessionActive() else { return unchanged }
        let programID = activeProgramID()
        let result = coachWorkouts.sync(
            offered: files.compactMap { try? JSONSerialization.data(withJSONObject: $0) },
            skipped: body["skipped"] as? [String] ?? [],
            program: registry.snapshot.programs.first { $0.id == programID },
            now: now(),
            lookup: { [snapshot = registry.snapshot] in snapshot.exercisesByID[$0] },
            gyms: { [gyms] in gyms.gym(id: $0) }
        )
        if result.changed { onActivated() }
        return result
    }

    private func merge(_ definitions: DefinitionSyncResult, installed: [String]) -> DefinitionSyncResult {
        guard !installed.isEmpty else { return definitions }
        if case .activated(let names) = definitions.outcome {
            return DefinitionSyncResult(.activated(names + installed))
        }
        return DefinitionSyncResult(.activated(installed))
    }

    private func fetchIndex(from endpoint: ProgressEndpoint) async throws -> [DefinitionOffer] {
        guard var request = endpoint.request(path: "/v1/definitions") else {
            throw Failure(reason: "the address of your computer is not valid")
        }
        request.setValue(Self.contentLevel, forHTTPHeaderField: Self.contentHeader)
        let response = try await transport.send(request)
        guard response.statusCode == 200 else {
            if response.statusCode == 401 { throw Failure(reason: "connect this phone again (your computer answered 401)") }
            throw Failure(reason: "your computer answered \(response.statusCode) to the definitions index")
        }
        guard let offers = try? JSONDecoder().decode([DefinitionOffer].self, from: response.body) else {
            throw Failure(reason: "the definitions index is not readable")
        }
        return offers
    }

    private func download(_ offer: DefinitionOffer, from endpoint: ProgressEndpoint) async throws -> Data {
        let id = offer.id.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed.subtracting(CharacterSet(charactersIn: "/"))) ?? offer.id
        guard let request = endpoint.request(path: "/v1/definitions/\(offer.kind)/\(id)") else {
            throw Failure(reason: "the address of your computer is not valid")
        }
        let response = try await transport.send(request)
        guard response.statusCode == 200 else {
            throw Failure(reason: "your computer answered \(response.statusCode) for \(offer.kind)/\(offer.id)")
        }
        guard ContentHash.hex(response.body) == offer.sha256.lowercased() else {
            throw Failure(reason: "\(offer.kind)/\(offer.id) does not match the hash the index promised")
        }
        guard let header = try DefinitionHeader(data: response.body, fileName: offer.id),
              header.key == offer.key, header.version == DefinitionVersion(offer.version) else {
            throw Failure(reason: "\(offer.kind)/\(offer.id) is not the definition and edition it was offered as")
        }
        return response.body
    }

    private func record(_ result: DefinitionSyncResult) -> DefinitionSyncResult {
        lastResult = result
        lastCheckAt = now()
        return result
    }
}
