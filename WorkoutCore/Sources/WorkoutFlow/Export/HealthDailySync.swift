import Foundation

/// What one run did.
public struct HealthDailyResult: Equatable, Sendable {
    public var sent = 0
    public var unchanged = 0
    /// Months the laptop refused; tried again next time.
    public var rejected = 0
    /// Months still to do when the run stopped early.
    public var remaining = 0
    /// Months the laptop holds as the phone last made them.
    public var held = 0
    /// Set when the athlete shared some of Health only from this date on.
    public var sharedFrom: Date?
    /// Why the run stopped early; `nil` when it reached the end.
    public var failure: String?

    public init() {}

    /// One line for the UI. Never guesses why there is no data: iOS does
    /// not say whether read access was refused.
    public var summary: String {
        guard let sharedFrom else { return outcome }
        return "\(outcome) iOS shares some Health data only from \(sharedFrom.formatted(date: .abbreviated, time: .omitted)) on."
    }

    private var outcome: String {
        var parts: [String] = []
        if sent > 0 { parts.append("Sent \(Self.months(sent))") }
        if rejected > 0 { parts.append("\(Self.months(rejected)) not taken by your computer") }
        if let failure {
            if remaining > 0 { parts.append("\(Self.months(remaining)) to go") }
            return (parts + ["Stopped: \(failure)"]).joined(separator: ". ")
        }
        if held == 0, rejected == 0 { return "No Apple Health data to send yet." }
        if rejected == 0 { parts.append("Up to date, \(Self.months(held)) on your computer") }
        return parts.joined(separator: ". ") + "."
    }

    static func months(_ count: Int) -> String { count == 1 ? "1 month" : "\(count) months" }
}

/// What the phone remembers between runs. Kept out of backups: a change
/// anchor only means something to the Health database it came from, so a
/// new phone has to start again.
struct HealthDailyState: Codable, Equatable {
    var server: String?
    /// Month to the hash of the bytes `server` acknowledged.
    var acknowledged: [String: String] = [:]
    /// Months to compute and, if their bytes changed, send.
    var pending: Set<String> = []
    /// Metric to its Health change anchor.
    var anchors: [String: Data] = [:]
    /// Metric to its earliest sample.
    var earliest: [String: Date] = [:]
    /// Metric to the date it is shared from; `nil` before the first run.
    var sharedFrom: [String: Date]?
    /// Metric to a month. Months up to it were sent when more of the metric
    /// was readable than now, so they are left as they are.
    var frozenThrough: [String: String] = [:]
    /// The first day with any data, where the files begin.
    var firstDay: String?
    /// The last day a run covered. Its month was made with that day still
    /// in progress, so it is always made again.
    var readThrough: String?
    /// Month, then metric, to a hash of what was last computed. Finds the
    /// month of a deleted sample, which Health does not name.
    var fingerprints: [String: [String: String]] = [:]
}

/// Turns Apple Health into one file per month and keeps the laptop's copies
/// current. An actor, so none of it runs on the main thread. Call `run`
/// from one place at a time.
actor HealthDailySync {
    private let source: any HealthDailySource
    private let transport: any ProgressTransport
    private let stateURL: URL
    private let now: @Sendable () -> Date
    private let timeZone: @Sendable () -> TimeZone
    private var state: HealthDailyState

    /// Days before today that every run computes again.
    static let recentDays = 7

    init(
        source: any HealthDailySource,
        transport: any ProgressTransport,
        stateURL: URL,
        now: @escaping @Sendable () -> Date,
        timeZone: @escaping @Sendable () -> TimeZone
    ) {
        self.source = source
        self.transport = transport
        self.stateURL = stateURL
        self.now = now
        self.timeZone = timeZone
        state = (try? Data(contentsOf: stateURL)).flatMap { try? JSONDecoder().decode(HealthDailyState.self, from: $0) }
            ?? HealthDailyState()
    }

    /// - Parameters:
    ///   - rereadAll: read the whole history again, as when the switch is
    ///     turned on. What the laptop already has is still not re-sent.
    ///   - resendAll: forget what the laptop has.
    ///   - keepGoing: asked before each month with (done, total); `false`
    ///     stops the run.
    func run(
        endpoint: ProgressEndpoint,
        rereadAll: Bool = false,
        resendAll: Bool = false,
        keepGoing: @Sendable (Int, Int) async -> Bool = { _, _ in true }
    ) async -> HealthDailyResult {
        var result = HealthDailyResult()
        let calendar = HealthDailyCalendar(timeZone: timeZone())
        let today = calendar.day(of: now())
        do {
            if rereadAll { state.anchors = [:] }
            if resendAll || state.server != endpoint.baseURL {
                state.server = endpoint.baseURL
                state.acknowledged = [:]
                if let first = state.firstDay { state.pending.formUnion(calendar.months(from: first, through: today)) }
            }
            try save()
            try await findWork(calendar: calendar, today: today)

            let months = state.pending.sorted(by: >)
            for (index, month) in months.enumerated() {
                guard await keepGoing(index, months.count) else {
                    result.failure = "the switch or the address changed"
                    break
                }
                let readings = try await readings(HealthDailyMetric.allCases, days: calendar.days(inMonth: month), calendar: calendar)
                let document = document(month, readings, calendar: calendar, today: today)
                state.fingerprints[month] = try fingerprints(HealthDailyMetric.allCases, month, readings, calendar: calendar, today: today)

                let data = try document.encoded()
                let hash = ExportCoding.sha256Hex(of: data)
                if state.acknowledged[month] == hash {
                    result.unchanged += 1
                } else if !document.days.isEmpty || state.acknowledged[month] != nil {
                    let outcome = await endpoint.store(
                        data, sha256: hash, path: "/v1/health/daily/\(month)", name: month, over: transport
                    )
                    switch outcome {
                    case .stored:
                        state.acknowledged[month] = hash
                        result.sent += 1
                    case .rejected(404):
                        result.failure = "your computer does not take Apple Health yet"
                    case .rejected:
                        result.rejected += 1
                        try save()
                        continue
                    case .unreachable:
                        result.failure = endpoint.unreachable
                    case .stopped(let reason):
                        result.failure = reason
                    }
                }
                if result.failure != nil { break }
                state.pending.remove(month)
                try save()
            }
        } catch HealthDailyReadError.locked {
            result.failure = "Apple Health can't be read while the phone is locked"
        } catch HealthDailyReadError.failed(let reason) {
            result.failure = "Apple Health could not be read (\(reason))"
        } catch {
            result.failure = error.localizedDescription
        }
        result.remaining = state.pending.count
        result.held = state.acknowledged.count
        result.sharedFrom = state.sharedFrom?.values.max()
        return result
    }

    // MARK: - Which months need work

    /// Adds every month that may have changed to `pending`. The new anchors
    /// are saved together with the months they produced, so stopping at any
    /// point loses nothing.
    private func findWork(calendar: HealthDailyCalendar, today: String) async throws {
        var next = state
        try await findSharedRange(in: &next, calendar: calendar, today: today)
        var deletedFrom: Set<HealthDailyMetric> = []
        let isFresh = HealthDailyMetric.allCases.contains { next.anchors[$0.rawValue] == nil }
        if isFresh {
            // Taken before anything is read, so a change made while the
            // history is being read shows up in the next run.
            for metric in HealthDailyMetric.allCases {
                next.anchors[metric.rawValue] = try await source.currentAnchor(of: metric)
            }
            next.earliest = [:]
        } else {
            for metric in HealthDailyMetric.allCases {
                guard let anchor = next.anchors[metric.rawValue] else { continue }
                let changes = try await source.changes(of: metric, since: anchor)
                next.anchors[metric.rawValue] = changes.anchor
                if changes.hasDeletions { deletedFrom.insert(metric) }
                for span in changes.added {
                    var first = calendar.day(of: span.start)
                    var last = calendar.day(of: span.end)
                    if metric == .sleep {
                        // A new stretch can join sleep on either side of it
                        // and move the whole night to another day.
                        first = calendar.day(first, adding: -1)
                        last = calendar.day(last, adding: 1)
                    }
                    next.pending.formUnion(calendar.months(from: first, through: last))
                }
            }
        }

        try await findFirstDay(in: &next, isFresh: isFresh, deletedFrom: deletedFrom, calendar: calendar, today: today)

        if let first = next.firstDay {
            let recent = calendar.day(today, adding: -Self.recentDays)
            next.pending.formUnion(calendar.months(from: max(first, min(next.readThrough ?? today, recent)), through: today))
            next.readThrough = today

            let months = calendar.months(from: first, through: today)
            let days = calendar.days(from: first, through: today)
            for metric in HealthDailyMetric.allCases where deletedFrom.contains(metric) {
                let readings = try await readings([metric], days: days, calendar: calendar)
                for month in months where !next.pending.contains(month) {
                    let print = try fingerprints([metric], month, readings, calendar: calendar, today: today, firstDay: first)
                    if print[metric.rawValue] != next.fingerprints[month]?[metric.rawValue] { next.pending.insert(month) }
                }
            }
        }
        next.pending = next.pending.filter {
            $0 > (next.frozenThrough.values.max() ?? "") && $0 <= HealthDailyCalendar.month(ofDay: today)
        }
        state = next
        try save()
    }

    /// History that stops being shared must not empty months the laptop
    /// already has, so they are frozen until it is shared again.
    private func findSharedRange(in next: inout HealthDailyState, calendar: HealthDailyCalendar, today: String) async throws {
        let shared = Dictionary(uniqueKeysWithValues: try await source.sharedFrom().map { ($0.key.rawValue, $0.value) })
        for metric in HealthDailyMetric.allCases.map(\.rawValue) {
            let (before, start) = (next.sharedFrom?[metric], shared[metric])
            guard next.sharedFrom != nil, before != start else { continue }
            if let start, start > (before ?? .distantPast) {
                // Going from no access to some hides nothing.
                guard let earliest = next.earliest[metric], earliest < start else { continue }
                next.frozenThrough[metric] = HealthDailyCalendar.month(ofDay: calendar.day(of: start))
            } else {
                next.frozenThrough[metric] = nil
                if let first = next.firstDay { next.pending.formUnion(calendar.months(from: first, through: today)) }
            }
        }
        next.sharedFrom = shared
        // Read by `readings` while the rest of the work is being found.
        state.sharedFrom = shared
    }

    /// The first day a metric can be read in full. The day sharing starts
    /// is cut short, and so is the night before it.
    private func firstFullDay(of metric: HealthDailyMetric, calendar: HealthDailyCalendar) -> String? {
        guard let start = state.sharedFrom?[metric.rawValue] else { return nil }
        let day = calendar.day(of: start)
        return metric != .sleep && calendar.start(ofDay: day) == start ? day : calendar.day(day, adding: 1)
    }

    /// Where the files begin. It moves later only when samples were really
    /// deleted: withdrawing read access makes history vanish without a
    /// deletion, and that must not empty the laptop's older months.
    private func findFirstDay(
        in next: inout HealthDailyState,
        isFresh: Bool,
        deletedFrom: Set<HealthDailyMetric>,
        calendar: HealthDailyCalendar,
        today: String
    ) async throws {
        // Data from before the shared range is hidden, not deleted.
        let movesLater = deletedFrom.filter { metric in
            guard let known = next.earliest[metric.rawValue], let start = next.sharedFrom?[metric.rawValue] else { return true }
            return known >= start
        }
        var changed = isFresh
        for metric in HealthDailyMetric.allCases {
            let found = try await source.earliestSample(of: metric)
            let known = next.earliest[metric.rawValue]
            if let found, known.map({ found < $0 }) ?? true {
                // Either new old samples, or access that was granted later;
                // the second never shows up as a change.
                let day = calendar.day(of: found)
                if day <= today { next.pending.formUnion(calendar.months(from: day, through: today)) }
            } else if found == known || !movesLater.contains(metric) {
                continue
            }
            next.earliest[metric.rawValue] = found
            changed = true
        }
        guard changed else { return }

        var first: String?
        for (key, date) in next.earliest.sorted(by: { $0.value < $1.value }) {
            let day = calendar.day(of: date)
            guard let metric = HealthDailyMetric(rawValue: key), day <= (first ?? today) else { break }
            let days = calendar.days(from: day, through: calendar.day(day, adding: 2))
            if let found = try await readings([metric], days: days, calendar: calendar).firstDay, found <= (first ?? today) {
                first = found
            }
        }
        let known = next.firstDay
        guard first != known, first.map({ $0 < (known ?? "9") }) ?? false || !movesLater.isEmpty else { return }
        let bounds = [first, known].compactMap(\.self)
        if let start = bounds.min() {
            next.pending.formUnion(calendar.months(from: start, through: bounds.count == 2 ? bounds.max()! : today))
        }
        next.firstDay = first
    }

    // MARK: - Reading and building

    private func readings(
        _ metrics: [HealthDailyMetric], days: [String], calendar: HealthDailyCalendar
    ) async throws -> HealthDailyReadings {
        guard let first = days.first, let last = days.last else { return HealthDailyReadings() }
        var readings = HealthDailyReadings()
        for metric in metrics {
            let firstFull = max(first, firstFullDay(of: metric, calendar: calendar) ?? first)
            if metric == .sleep {
                // Whole sleeps are needed to know which day each one ended,
                // including those that run over either edge.
                let interval = DateInterval(
                    start: calendar.start(ofDay: calendar.day(first, adding: -2)),
                    end: calendar.start(ofDay: calendar.day(last, adding: 2))
                )
                let asleep = try await source.asleepIntervals(in: interval)
                readings.sleep = HealthDailySleep.byWakeDay(asleep: asleep, calendar: calendar)
                    .filter { firstFull <= $0.key && $0.key <= last }
            } else {
                let interval = DateInterval(
                    start: calendar.start(ofDay: first), end: calendar.start(ofDay: calendar.day(last, adding: 1))
                )
                let values = try await source.dailyValues(of: metric, in: interval, calendar: calendar.calendar)
                readings.values[metric] = Dictionary(values.map { (calendar.day(of: $0.key), $0.value) }) { $1 }
                    .filter { firstFull <= $0.key && $0.key <= last }
            }
        }
        return readings
    }

    private func document(
        _ month: String, _ readings: HealthDailyReadings, calendar: HealthDailyCalendar, today: String, firstDay: String? = nil
    ) -> HealthDailyDocument {
        let first = firstDay ?? state.firstDay
        let days = calendar.days(inMonth: month).filter { day in first.map { $0 <= day } ?? false && day <= today }
        return HealthDailyDocument(month: month, days: days, today: today, readings: readings, timeZone: calendar.timeZone)
    }

    private func fingerprints(
        _ metrics: [HealthDailyMetric], _ month: String, _ readings: HealthDailyReadings,
        calendar: HealthDailyCalendar, today: String, firstDay: String? = nil
    ) throws -> [String: String] {
        var prints: [String: String] = [:]
        for metric in metrics {
            let only = HealthDailyReadings(
                sleep: metric == .sleep ? readings.sleep : [:],
                values: readings.values.filter { $0.key == metric }
            )
            let data = try document(month, only, calendar: calendar, today: today, firstDay: firstDay).encoded()
            prints[metric.rawValue] = String(ExportCoding.sha256Hex(of: data).prefix(16))
        }
        return prints
    }

    private func save() throws {
        try FileManager.default.createDirectory(at: stateURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(state).write(to: stateURL, options: .atomic)
        // An atomic write makes a new file, so the flag is set every time.
        var url = stateURL
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try url.setResourceValues(values)
    }
}
