import Foundation
#if canImport(Observation)
import Observation
#endif

public struct AthleteState: Codable, Equatable, Sendable {
    public var file = AthleteFile()
    /// Whether the computer's file has ever arrived.
    public var received = false
    /// Changed here and not yet accepted by the computer.
    public var unsent = false
    /// Program entries already put into effect, so a later choice on the
    /// phone stays.
    public var applied: Set<String> = []
    /// The phone's program is not in the app, and the computer has not yet
    /// given back everything it needs.
    public var awaitingTraining = false

    public init() {}
}

public protocol AthleteBacking: AnyObject, Sendable {
    func load() -> AthleteState
    func save(_ state: AthleteState)
}

public final class UserDefaultsAthleteBacking: AthleteBacking, @unchecked Sendable {
    static let key = "athlete.v1"
    /// Read by `WeightUnit.current`.
    static let unitsKey = "athleteUnits.v1"
    private let fixedDefaults: UserDefaults?
    private var defaults: UserDefaults { fixedDefaults ?? AppGroup.defaults }

    public init(defaults: UserDefaults? = nil) {
        fixedDefaults = defaults
    }

    public func load() -> AthleteState {
        defaults.data(forKey: Self.key)
            .flatMap { try? JSONDecoder().decode(AthleteState.self, from: $0) } ?? AthleteState()
    }

    public func save(_ state: AthleteState) {
        defaults.set(try? JSONEncoder().encode(state), forKey: Self.key)
        defaults.set(state.file.units?.rawValue, forKey: Self.unitsKey)
    }
}

public final class InMemoryAthleteBacking: AthleteBacking, @unchecked Sendable {
    private var state: AthleteState

    public init(_ state: AthleteState = AthleteState()) { self.state = state }
    public func load() -> AthleteState { state }
    public func save(_ state: AthleteState) { self.state = state }
}

/// The phone's copy of the athlete file.
@Observable
public final class AthleteStore: @unchecked Sendable {
    public static let shared = AthleteStore(backing: UserDefaultsAthleteBacking())

    /// Sent when the unit was changed here or arrived from the computer.
    public static let unitDidChange = Notification.Name("athleteUnitDidChange")

    private let backing: AthleteBacking
    private var revision = 0
    private var held: (generation: Int, state: AthleteState)?

    public init(backing: AthleteBacking = InMemoryAthleteBacking()) {
        self.backing = backing
    }

    public var state: AthleteState {
        _ = revision
        let generation = SampleData.generation
        if let held, held.generation == generation { return held.state }
        let state = backing.load()
        held = (generation, state)
        return state
    }

    private func update(_ change: (inout AthleteState) -> Void) {
        var state = state
        let before = state
        change(&state)
        guard state != before else { return }
        backing.save(state)
        held = (SampleData.generation, state)
        revision += 1
        if state.file.units != before.file.units {
            NotificationCenter.default.post(name: Self.unitDidChange, object: self)
        }
    }

    public var usualGymID: String? { state.file.usualGym }
    public var awaitingTraining: Bool { state.awaitingTraining }

    public func setAwaitingTraining(_ value: Bool) {
        update { $0.awaitingTraining = value }
    }

    // MARK: - Edits made on the phone

    public func setUsualGym(id: String?, at date: Date = .now) {
        update { state in
            guard state.file.usualGym != id else { return }
            state.file.usualGym = id
            state.file.updatedAt = EditStamp.text(date)
            state.unsent = true
        }
    }

    public func setUnits(_ units: WeightUnit, at date: Date = .now) {
        update { state in
            guard state.file.units != units else { return }
            state.file.units = units
            state.file.updatedAt = EditStamp.text(date)
            state.unsent = true
        }
    }

    /// Makes a view that shows weights follow a change of the unit.
    func observe() { _ = revision }

    /// Takes up a start date changed on the phone, so it reaches the
    /// computer like any other edit.
    public func noteStartDates(of programStore: ProgramProgressStore, at date: Date = .now, calendar: Calendar = .current) {
        let recorded = programStore.recordedStartDates
        update { state in
            guard state.received else { return }
            for (index, entry) in state.file.programs.enumerated() where state.applied.contains(entry.key) {
                guard let start = recorded[entry.program] else { continue }
                let text = AthleteFile.Entry.dayText(start, calendar: calendar)
                guard text != entry.startDate else { continue }
                state.file.programs[index].startDate = text
                state.applied.insert(state.file.programs[index].key)
                state.file.updatedAt = EditStamp.text(date)
                state.unsent = true
            }
        }
    }

    // MARK: - The computer's file

    /// Takes the computer's copy unless the phone's is the later edit.
    ///
    /// The first time, what the phone already knows about its own history
    /// wins: a start date it recorded is kept, and so are a gym and a unit
    /// chosen here.
    @discardableResult
    public func adopt(_ remote: AthleteFile, programStore: ProgramProgressStore, calendar: Calendar = .current) -> Bool {
        var changed = false
        update { state in
            guard !state.received || remote.edited >= state.file.edited else {
                state.unsent = true
                return
            }
            var file = remote
            var unsent = false
            let recorded = programStore.recordedStartDates
            if !state.received {
                if state.unsent, let chosen = state.file.usualGym, chosen != file.usualGym {
                    file.usualGym = chosen
                    unsent = true
                }
                if state.unsent, let chosen = state.file.units, chosen != file.units {
                    file.units = chosen
                    unsent = true
                }
                for (index, entry) in file.programs.enumerated() {
                    guard let start = recorded[entry.program] else { continue }
                    let text = AthleteFile.Entry.dayText(start, calendar: calendar)
                    if text != entry.startDate {
                        file.programs[index].startDate = text
                        unsent = true
                    }
                }
            } else {
                // A start date moved on the computer.
                for entry in file.programs where !state.file.programs.contains(entry) {
                    if recorded[entry.program] != nil, let start = entry.start(calendar: calendar) {
                        programStore.setStartDate(start, for: entry.program)
                        changed = true
                    }
                }
            }
            if unsent { file.updatedAt = EditStamp.text(.now) }
            changed = changed || file != state.file
            state.file = file
            state.received = true
            state.unsent = unsent
        }
        return changed
    }

    /// The computer now holds what was sent.
    public func accepted(_ sent: AthleteFile) {
        update { state in
            if state.file == sent { state.unsent = false }
        }
    }

    // MARK: - Programs

    private func entries(calendar: Calendar) -> [(entry: AthleteFile.Entry, start: Date)] {
        state.file.programs
            .compactMap { entry in entry.start(calendar: calendar).map { (entry, $0) } }
            .sorted { ($0.1, $0.0.program) < ($1.1, $1.0.program) }
    }

    /// The next program that has not started.
    public func upcoming(on now: Date, calendar: Calendar = .current) -> (program: String, start: Date)? {
        entries(calendar: calendar).first { $0.start > now }.map { ($0.entry.program, $0.start) }
    }

    /// Puts each entry that has come due into effect, once: its start date
    /// is recorded, and the newest one becomes the active program.
    @discardableResult
    public func apply(
        to programStore: ProgramProgressStore,
        on now: Date,
        calendar: Calendar = .current,
        isInstalled: (String) -> Bool = { ContentRegistry.shared.snapshot.program(id: $0) != nil }
    ) -> Bool {
        let due = entries(calendar: calendar).filter { $0.start <= now }
        var appliedAny = false
        for (index, item) in due.enumerated() where !state.applied.contains(item.entry.key) {
            let isNewest = index == due.count - 1
            // Not to be switched to before it can run.
            if isNewest, !isInstalled(item.entry.program) { continue }
            if programStore.recordedStartDates[item.entry.program] == nil {
                programStore.setStartDate(item.start, for: item.entry.program)
            }
            if isNewest { programStore.activePlanID = item.entry.program }
            update { $0.applied.insert(item.entry.key) }
            appliedAny = true
        }
        return appliedAny
    }
}
