import CoreData
import Foundation
import SwiftData
import WorkoutCore

/// The engine's ONE read path into logged history — last exposure, best
/// pattern candidate, last note, prior timed actuals, bodyweight for a
/// date. Collapses the five fetch sites the old view model grew.
@MainActor
public final class HistoryService {
    public var modelContext: ModelContext? { didSet { invalidate() } }
    /// The in-flight session's row id — its own freshly-persisted rounds
    /// are never "history", so targets and judgments stay frozen at what
    /// the session started from.
    public var excludedSessionID: String? { didSet { invalidate() } }
    /// Migration/as-of queries ignore facts from this instant onward.
    public var historyCutoffDate: Date? { didSet { invalidate() } }

    /// Answers already read from the store. The session screen asks the
    /// same questions for every row on every redraw, and the answers only
    /// change when stored rows change, so each is fetched once and kept
    /// until the store reports a change (or the scope above moves).
    private var lastExposureCache: [String: Cached<LoggedSet>] = [:]
    private var lastSessionExposuresCache: [String: [LoggedSet]] = [:]
    private var bestPatternCache: [String: Cached<PatternBest>] = [:]
    /// A remembered answer, including "there is none".
    private struct Cached<Value> { let value: Value? }
    private var bodyWeightLookup: BodyWeightLookup?
    nonisolated(unsafe) private var storeObservers: [NSObjectProtocol] = []

    public init(modelContext: ModelContext? = nil) {
        self.modelContext = modelContext
        // SwiftData sits on Core Data, whose contexts announce every
        // insert, edit, delete and save. Any of them may change history.
        for name in [NSManagedObjectContext.didChangeObjectsNotification, NSManagedObjectContext.didSaveObjectsNotification] {
            storeObservers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: nil) { [weak self] note in
                // Reading also posts these, for scratch contexts being
                // thrown away. Only rows added, edited or removed matter.
                guard let info = note.userInfo,
                      Self.rowChangeKeys.contains(where: { info[$0] != nil }) else { return }
                // Posted on whichever thread changed the store.
                if Thread.isMainThread {
                    MainActor.assumeIsolated { self?.invalidate() }
                } else {
                    Task { @MainActor in self?.invalidate() }
                }
            })
        }
    }

    private nonisolated static let rowChangeKeys = [
        NSInsertedObjectsKey, NSUpdatedObjectsKey, NSDeletedObjectsKey, NSRefreshedObjectsKey,
    ]

    deinit {
        storeObservers.forEach(NotificationCenter.default.removeObserver)
    }

    /// Forget every cached answer. Called automatically when stored rows
    /// change; call it directly after changing rows the store has not yet
    /// been told about.
    public func invalidate() {
        lastExposureCache.removeAll(keepingCapacity: true)
        lastSessionExposuresCache.removeAll(keepingCapacity: true)
        bestPatternCache.removeAll(keepingCapacity: true)
        bodyWeightLookup = nil
    }

    private func isExcluded(_ set: LoggedSet) -> Bool {
        if let historyCutoffDate, set.date >= historyCutoffDate { return true }
        guard let excludedSessionID else { return false }
        return set.round?.session?.id == excludedSessionID
    }

    /// The most recent prior hard-set exposure of this exact exercise.
    public func lastExposure(exerciseID: String) -> LoggedSet? {
        if let cached = lastExposureCache[exerciseID] { return cached.value }
        let found = fetchLastExposure(exerciseID: exerciseID)
        lastExposureCache[exerciseID] = Cached(value: found)
        return found
    }

    private func fetchLastExposure(exerciseID: String) -> LoggedSet? {
        guard let modelContext else { return nil }
        var descriptor = FetchDescriptor<LoggedSet>(
            predicate: #Predicate { $0.exerciseID == exerciseID },
            sortBy: [SortDescriptor(\.date, order: .reverse)]
        )
        descriptor.fetchLimit = 30
        return (try? modelContext.fetch(descriptor))?.first { $0.contributesToHardSetVolume && !isExcluded($0) }
    }

    /// All hard sets from the most recent prior session containing this
    /// exercise. Progression chooses the hardest completed set from this
    /// group instead of assuming that the planned final round happened.
    public func lastSessionExposures(exerciseID: String) -> [LoggedSet] {
        if let cached = lastSessionExposuresCache[exerciseID] { return cached }
        let found = fetchLastSessionExposures(exerciseID: exerciseID)
        lastSessionExposuresCache[exerciseID] = found
        return found
    }

    private func fetchLastSessionExposures(exerciseID: String) -> [LoggedSet] {
        guard let modelContext else { return [] }
        var descriptor = FetchDescriptor<LoggedSet>(
            predicate: #Predicate { $0.exerciseID == exerciseID },
            sortBy: [SortDescriptor(\.date, order: .reverse)]
        )
        descriptor.fetchLimit = 60
        let eligible = ((try? modelContext.fetch(descriptor)) ?? [])
            .filter { $0.contributesToHardSetVolume && !isExcluded($0) }
        guard let mostRecent = eligible.first else { return [] }
        guard mostRecent.round?.session != nil else { return [mostRecent] }

        // Newest session first, each with its sets of this exercise.
        var order: [String] = []
        var bySession: [String: (session: WorkoutSession, sets: [LoggedSet])] = [:]
        for set in eligible {
            guard let session = set.round?.session else { continue }
            if bySession[session.id] == nil { order.append(session.id) }
            bySession[session.id, default: (session, [])].sets.append(set)
        }
        // A session that was cut short after a warm-up set or two is not
        // a reading of what the athlete can do. The reference is the most
        // recent session where the exercise got at least half its planned
        // sets, which is the same line the exposure ledger draws. When no
        // session reaches it, the most recent one is all there is.
        let reference = order.first { id in
            guard let entry = bySession[id] else { return false }
            let planned = entry.session.plan?.items
                .filter { $0.role == .work && $0.exerciseID == exerciseID }.count ?? 0
            return entry.sets.count * 2 >= planned
        } ?? order.first
        return reference.flatMap { bySession[$0]?.sets } ?? [mostRecent]
    }

    /// Prior rows of every kind, including duration and mobility entries.
    /// Achievement detection needs a broader ledger than strength targeting,
    /// but observes the same active-session exclusion boundary.
    public func priorSets(exerciseID: String, limit: Int = 250) -> [LoggedSet] {
        guard let modelContext else { return [] }
        var descriptor = FetchDescriptor<LoggedSet>(
            predicate: #Predicate { $0.exerciseID == exerciseID },
            sortBy: [SortDescriptor(\.date, order: .reverse)]
        )
        descriptor.fetchLimit = limit
        return ((try? modelContext.fetch(descriptor)) ?? []).filter { !isExcluded($0) }
    }

    public struct PatternBest {
        public let set: LoggedSet
        public let scoreKg: Double
        public let usesBodyWeight: Bool
    }

    /// The best e1RM any variant of this pattern has produced.
    public func bestPatternCandidate(patternID: String) -> PatternBest? {
        if let cached = bestPatternCache[patternID] { return cached.value }
        let found = fetchBestPatternCandidate(patternID: patternID)
        bestPatternCache[patternID] = Cached(value: found)
        return found
    }

    private func fetchBestPatternCandidate(patternID: String) -> PatternBest? {
        guard let modelContext else { return nil }
        var descriptor = FetchDescriptor<LoggedSet>(
            predicate: #Predicate { $0.patternID == patternID },
            sortBy: [SortDescriptor(\.date, order: .reverse)]
        )
        descriptor.fetchLimit = 250
        return (try? modelContext.fetch(descriptor))?
            .filter { !isExcluded($0) }
            .compactMap { set -> PatternBest? in
                let bodyWeight = set.requiresBodyWeightForStrengthProgress ? bodyWeight(for: set.date) : nil
                guard let score = set.estimatedProgress1RM(bodyWeight: bodyWeight) else { return nil }
                return PatternBest(set: set, scoreKg: score, usesBodyWeight: set.requiresBodyWeightForStrengthProgress)
            }
            .max { $0.scoreKg < $1.scoreKg }
    }

    /// The most recent note left on this exercise from a strictly PRIOR
    /// session — a repeating circuit drill must never treat its own
    /// round-1 note, logged moments ago, as "the reference."
    public func lastNote(exerciseID: String, excludingSessionID: String?) -> String? {
        guard let modelContext else { return nil }
        var descriptor = FetchDescriptor<LoggedSet>(
            predicate: #Predicate { $0.exerciseID == exerciseID },
            sortBy: [SortDescriptor(\.date, order: .reverse)]
        )
        descriptor.fetchLimit = 20
        guard let sets = try? modelContext.fetch(descriptor) else { return nil }
        for set in sets {
            if let excludingSessionID, set.round?.session?.id == excludingSessionID { continue }
            if let note = set.note?.trimmingCharacters(in: .whitespacesAndNewlines), !note.isEmpty {
                return note
            }
        }
        return nil
    }

    /// The most recent prior record for this exercise, as reference text.
    public func baselineText(for exercise: Exercise) -> String? {
        guard let modelContext else { return nil }
        let exerciseID = exercise.id

        if exercise.tracksWeight {
            var descriptor = FetchDescriptor<LoggedSet>(
                predicate: #Predicate { $0.exerciseID == exerciseID },
                sortBy: [SortDescriptor(\.date, order: .reverse)]
            )
            descriptor.fetchLimit = 1
            guard let last = try? modelContext.fetch(descriptor).first else { return nil }
            var text = "Last: \(last.displayResultText(unit: .current, decimals: 0))"
            if let entryText = latestEntryBaseline(exerciseID: exerciseID) {
                text += " — \(entryText)"
            }
            return text
        } else {
            var descriptor = FetchDescriptor<LoggedSet>(
                predicate: #Predicate { $0.exerciseID == exerciseID },
                sortBy: [SortDescriptor(\.date, order: .reverse)]
            )
            descriptor.fetchLimit = 1
            guard let last = try? modelContext.fetch(descriptor).first else { return nil }
            var text = "Last: \(last.displayResultText(unit: .current, decimals: 0))"
            if last.side != nil {
                text += " \(last.sideLabel)"
            }
            if let measurement = last.measurementDisplay {
                text += " — \(measurement)"
            }
            if let duration = last.averageRecordedDuration {
                text += " — avg \(duration.formatted(.number.precision(.fractionLength(0...1))))s"
            }
            if let note = last.note, !note.isEmpty {
                text += " — “\(note)”"
            }
            return text
        }
    }

    private func latestEntryBaseline(exerciseID: String) -> String? {
        guard let modelContext else { return nil }
        var descriptor = FetchDescriptor<LoggedSet>(
            predicate: #Predicate { $0.exerciseID == exerciseID },
            sortBy: [SortDescriptor(\.date, order: .reverse)]
        )
        descriptor.fetchLimit = 1
        guard let last = try? modelContext.fetch(descriptor).first else { return nil }
        var parts: [String] = []
        if last.side != nil {
            parts.append(last.sideLabel)
        }
        if let measurement = last.measurementDisplay {
            parts.append(measurement)
        }
        if let duration = last.averageRecordedDuration {
            parts.append("avg \(duration.formatted(.number.precision(.fractionLength(0...1))))s")
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    /// The nearest-entry bodyweight for a date.
    public func bodyWeight(for date: Date) -> LoggedWeight? {
        if let bodyWeightLookup { return bodyWeightLookup.weight(for: date) }
        guard let modelContext else { return nil }
        let descriptor = FetchDescriptor<BodyWeightEntry>(sortBy: [SortDescriptor(\.date)])
        guard let entries = try? modelContext.fetch(descriptor) else { return nil }
        let lookup = BodyWeightLookup(entries: entries)
        bodyWeightLookup = lookup
        return lookup.weight(for: date)
    }

    /// The most recent prior session's settled resistance/cadence/wattage
    /// for this exact timed exercise — a fresh block starts where the
    /// athlete actually left it last time, not at a hardcoded guess.
    public func mostRecentTimedActuals(forExerciseID exerciseID: String) -> TimedExerciseActuals? {
        guard let modelContext else { return nil }
        var descriptor = FetchDescriptor<CardioSessionLog>(sortBy: [SortDescriptor(\.date, order: .reverse)])
        descriptor.fetchLimit = 30
        guard let logs = try? modelContext.fetch(descriptor) else { return nil }
        for log in logs {
            if let reading = log.readings.last(where: { $0.phaseID == exerciseID }) {
                return TimedExerciseActuals(resistance: reading.resistance, cadence: reading.cadence, wattage: reading.wattage)
            }
        }
        return nil
    }

    /// This session's persisted sets for one storage round.
    public func sets(inSessionID sessionID: String, storageRound: Int) -> [LoggedSet] {
        guard let modelContext else { return [] }
        let descriptor = FetchDescriptor<LoggedSet>(sortBy: [SortDescriptor(\.date)])
        let all = (try? modelContext.fetch(descriptor)) ?? []
        return all.filter { $0.round?.session?.id == sessionID && $0.round?.roundNumber == storageRound }
    }

    public func workoutSession(id: String) -> WorkoutSession? {
        guard let modelContext else { return nil }
        var descriptor = FetchDescriptor<WorkoutSession>(
            predicate: #Predicate { $0.id == id }
        )
        descriptor.fetchLimit = 1
        return try? modelContext.fetch(descriptor).first
    }
}
