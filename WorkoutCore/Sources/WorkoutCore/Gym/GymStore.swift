import Foundation
#if canImport(Observation)
import Observation
#endif

/// The gyms added or changed on this phone, or taken from the computer.
/// A gym the app ships is used until the phone holds its own copy.
public struct GymState: Codable, Equatable, Sendable {
    public var gyms: [Gym] = []
    /// Changed here and not yet accepted by the computer.
    public var unsent: Set<String> = []
    public var movedHomeEquipment = false
    /// Set where the app was installed after the shipped gym got the name
    /// "My gym". Phones from before keep what they show.
    public var startedWithMyGym: Bool?

    public init() {}
}

public protocol GymBacking: AnyObject, Sendable {
    func load() -> GymState
    func save(_ state: GymState)
}

public final class UserDefaultsGymBacking: GymBacking, @unchecked Sendable {
    static let key = "gyms.v1"
    /// Where the home-equipment switches were kept before gyms.
    static let homeEquipmentKey = "equipmentInventory.v1"
    private let fixedDefaults: UserDefaults?
    private var defaults: UserDefaults { fixedDefaults ?? AppGroup.defaults }

    public init(defaults: UserDefaults? = nil) {
        fixedDefaults = defaults
    }

    public func load() -> GymState {
        var state = defaults.data(forKey: Self.key)
            .flatMap { try? JSONDecoder().decode(GymState.self, from: $0) } ?? newState()
        if !state.movedHomeEquipment {
            state.movedHomeEquipment = true
            let owned = (defaults.array(forKey: Self.homeEquipmentKey) as? [String] ?? [])
                .compactMap(Equipment.init(rawValue:))
            if !owned.isEmpty, !state.gyms.contains(where: { $0.id == Gym.homeID }) {
                // No edit time: a home gym already on the computer wins.
                state.gyms.append(Gym(id: Gym.homeID, name: "Home", equipment: owned.sorted { $0.rawValue < $1.rawValue }))
                state.unsent.insert(Gym.homeID)
            }
            save(state)
        }
        return state
    }

    private func newState() -> GymState {
        var state = GymState()
        state.startedWithMyGym = true
        return state
    }

    public func save(_ state: GymState) {
        defaults.set(try? JSONEncoder().encode(state), forKey: Self.key)
    }
}

public final class InMemoryGymBacking: GymBacking, @unchecked Sendable {
    private var state: GymState

    public init(_ state: GymState = GymState()) { self.state = state }
    public func load() -> GymState { state }
    public func save(_ state: GymState) { self.state = state }
}

/// Every gym this phone knows. Everything works with the computer out of
/// reach; changes are sent when it is back.
@Observable
public final class GymStore: @unchecked Sendable {
    public static let shared = GymStore(athlete: .shared)

    private let backing: GymBacking
    private let builtIn: @Sendable () -> [Gym]
    /// Holds which gym is the usual one.
    private let athlete: AthleteStore
    private var revision = 0
    /// The last state read: what a set can be loaded with is asked often.
    private var held: (generation: Int, state: GymState)?

    public init(
        backing: GymBacking = UserDefaultsGymBacking(),
        builtIn: @escaping @Sendable () -> [Gym] = { ContentRegistry.shared.snapshot.gyms },
        athlete: AthleteStore = AthleteStore()
    ) {
        self.backing = backing
        self.builtIn = builtIn
        self.athlete = athlete
    }

    private var state: GymState {
        _ = revision
        let generation = SampleData.generation
        if let held, held.generation == generation { return held.state }
        let state = backing.load()
        held = (generation, state)
        return state
    }

    private func update(_ change: (inout GymState) -> Void) {
        var state = state
        let before = state
        change(&state)
        guard state != before else { return }
        backing.save(state)
        held = (SampleData.generation, state)
        revision += 1
    }

    /// The app's sample gym is shown only until there is a real one.
    private func gyms(in state: GymState) -> [Gym] {
        let held = Set(state.gyms.map(\.id))
        var shipped = builtIn().filter { !held.contains($0.id) }
        if state.startedWithMyGym == true, let index = shipped.firstIndex(where: { $0.id == Gym.sampleID }) {
            shipped[index].name = "My gym"
        }
        if !state.gyms.isEmpty || shipped.contains(where: { $0.id != Gym.sampleID }) {
            let chosen = athlete.usualGymID
            shipped.removeAll { $0.id == Gym.sampleID && $0.id != chosen }
        }
        return (state.gyms + shipped)
            .filter { $0.deleted != true }
            .sorted { ($0.name.localizedLowercase, $0.id) < ($1.name.localizedLowercase, $1.id) }
    }

    public var all: [Gym] { gyms(in: state) }

    public func gym(id: String?) -> Gym? {
        guard let id else { return nil }
        return all.first { $0.id == id }
    }

    /// The gym a day uses unless it, the athlete or the coach names another:
    /// the athlete's usual one, else any gym. The sample is never assumed.
    public var usualGym: Gym {
        let gyms = gyms(in: state)
        if let chosen = athlete.usualGymID, let gym = gyms.first(where: { $0.id == chosen }) { return gym }
        let shipped = Set(builtIn().map(\.id)).subtracting([Gym.sampleID])
        return gyms.first { shipped.contains($0.id) } ?? .standard
    }

    /// The gym a plan runs at.
    public func gymInUse(_ plan: SessionPlan?) -> Gym {
        gym(id: plan?.gymID) ?? usualGym
    }

    public func setUsualGym(id: String?) {
        athlete.setUsualGym(id: id)
        // Reading `usualGym` through this store has to notice.
        revision += 1
    }

    // MARK: - Editing

    public func save(_ gym: Gym, at date: Date = .now) {
        var gym = gym
        gym.updatedAt = EditStamp.text(date)
        // The first gym a person describes is the one they train at.
        let isFirst = state.startedWithMyGym == true && gym.deleted != true
            && athlete.usualGymID == nil && !state.gyms.contains { $0.deleted != true }
        update { state in
            state.gyms.removeAll { $0.id == gym.id }
            state.gyms.append(gym)
            state.unsent.insert(gym.id)
        }
        if isFirst { setUsualGym(id: gym.id) }
    }

    public func delete(id: String, at date: Date = .now) {
        guard var gym = gym(id: id) else { return }
        gym.deleted = true
        save(gym, at: date)
        if athlete.usualGymID == id { setUsualGym(id: nil) }
    }

    /// An id no gym, removed ones included, already has.
    public func newID(for name: String) -> String {
        let slug = name.lowercased()
            .map { $0.isASCII && ($0.isLetter || $0.isNumber) ? $0 : "-" }
        let base = String(slug).split(separator: "-").joined(separator: "-")
        let start = base.isEmpty ? "gym" : String(base.prefix(40))
        let taken = Set(state.gyms.map(\.id) + builtIn().map(\.id))
        return (1...).lazy.map { $0 == 1 ? start : "\(start)-\($0)" }.first { !taken.contains($0) } ?? start
    }

    // MARK: - Sync

    /// Takes the computer's copies wherever they are the later edit.
    /// Returns whether anything here changed.
    @discardableResult
    public func adopt(_ remote: [Gym]) -> Bool {
        var changed = false
        update { state in
            for gym in remote {
                if let index = state.gyms.firstIndex(where: { $0.id == gym.id }) {
                    let held = state.gyms[index]
                    guard Self.edited(gym) >= Self.edited(held) else { continue }
                    state.unsent.remove(gym.id)
                    guard held != gym else { continue }
                    state.gyms[index] = gym
                } else {
                    state.gyms.append(gym)
                }
                changed = true
            }
        }
        return changed
    }

    /// Gyms the computer has not accepted yet.
    public var unsent: [Gym] {
        let state = state
        return state.gyms.filter { state.unsent.contains($0.id) }.sorted { $0.id < $1.id }
    }

    public static func edited(_ gym: Gym) -> Date { EditStamp.date(gym.updatedAt) }
}
