import Foundation
@testable import WorkoutFlow

/// A made-up Health database: samples with a change log, answering as
/// HealthKit does (a deletion says only that something went).
actor FakeHealth: HealthDailySource {
    struct Sample {
        let id: Int
        let metric: HealthDailyMetric
        let span: DateInterval
        let value: Double
    }

    private var samples: [Sample] = []
    private var log: [(metric: HealthDailyMetric, added: DateInterval?)] = []
    private var nextID = 0

    /// Metrics iOS shows nothing of, as when read access is refused.
    private(set) var hidden: Set<HealthDailyMetric> = []
    /// Set when only samples from this moment on are shared.
    private var shared: [HealthDailyMetric: Date] = [:]
    private var failure: HealthDailyReadError?
    private var failsAfterReads: Int?
    private var isUnanswered = false
    private(set) var asked = 0
    /// Value reads, one per metric and range.
    private(set) var reads = 0
    /// Runs in the middle of the first value read.
    private var duringFirstRead: (@Sendable (FakeHealth) async -> Void)?

    @discardableResult
    func add(_ metric: HealthDailyMetric, _ start: Date, _ end: Date? = nil, _ value: Double = 1) -> Int {
        nextID += 1
        let span = DateInterval(start: start, end: end ?? start)
        samples.append(Sample(id: nextID, metric: metric, span: span, value: value))
        log.append((metric, span))
        return nextID
    }

    func delete(_ id: Int) {
        guard let index = samples.firstIndex(where: { $0.id == id }) else { return }
        log.append((samples.remove(at: index).metric, nil))
    }

    func hide(_ metrics: Set<HealthDailyMetric>) { hidden = metrics }
    func fail(_ error: HealthDailyReadError?, afterReads count: Int = 0) {
        failure = error
        failsAfterReads = error == nil ? nil : reads + count
    }
    func share(_ metrics: [HealthDailyMetric] = HealthDailyMetric.allCases, from date: Date?) {
        for metric in metrics { shared[metric] = date }
    }
    func leaveUnanswered() { isUnanswered = true }
    func duringFirstRead(_ action: @escaping @Sendable (FakeHealth) async -> Void) { duringFirstRead = action }
    func resetReads() { reads = 0 }

    private func check() throws {
        if let failure, let failsAfterReads, reads >= failsAfterReads { throw failure }
    }

    func needsToAsk() async throws -> Bool { isUnanswered }
    func ask() async throws {
        asked += 1
        isUnanswered = false
    }

    func sharedFrom() async throws -> [HealthDailyMetric: Date] {
        try check()
        return shared
    }

    func currentAnchor(of metric: HealthDailyMetric) async throws -> Data {
        try check()
        return Data("\(log.count)".utf8)
    }

    func changes(of metric: HealthDailyMetric, since anchor: Data) async throws -> HealthDailyChanges {
        try check()
        let from = Int(String(bytes: anchor, encoding: .utf8) ?? "") ?? 0
        let entries = hidden.contains(metric) ? [] : log[from...].filter { $0.metric == metric }
        return HealthDailyChanges(
            anchor: Data("\(log.count)".utf8),
            added: entries.compactMap(\.added),
            hasDeletions: entries.contains { $0.added == nil }
        )
    }

    private func visible(_ metric: HealthDailyMetric) -> [Sample] {
        hidden.contains(metric) ? [] : samples.filter { $0.metric == metric && $0.span.start >= shared[metric] ?? .distantPast }
    }

    func earliestSample(of metric: HealthDailyMetric) async throws -> Date? {
        try check()
        return visible(metric).map(\.span.start).min()
    }

    func dailyValues(
        of metric: HealthDailyMetric, in interval: DateInterval, calendar: Calendar
    ) async throws -> [Date: Double] {
        try check()
        reads += 1
        if let action = duringFirstRead {
            duringFirstRead = nil
            await action(self)
        }
        let isTotal = [.steps, .exerciseMinutes, .activeEnergy].contains(metric)
        let inside = visible(metric).filter { interval.start <= $0.span.start && $0.span.start < interval.end }
        return Dictionary(grouping: inside) { calendar.startOfDay(for: $0.span.start) }.mapValues { day in
            let sum = day.reduce(0) { $0 + $1.value }
            return isTotal ? sum : sum / Double(day.count)
        }
    }

    func asleepIntervals(in interval: DateInterval) async throws -> [DateInterval] {
        try check()
        reads += 1
        return visible(.sleep).map(\.span).filter { $0.start < interval.end && $0.end > interval.start }
    }
}

/// A made-up laptop: keeps the last bytes per path and echoes their hash.
actor FakeHealthLaptop: ProgressTransport {
    private(set) var sent: [String] = []
    private(set) var files: [String: Data] = [:]
    private(set) var hosts: Set<String> = []
    private var status = 201
    private var failsAfter: Int?

    func answer(_ status: Int) { self.status = status }
    func goOffline(after count: Int) { failsAfter = sent.count + count }
    func comeBack() { failsAfter = nil }
    func resetSent() { sent = [] }

    func send(_ request: URLRequest) async throws -> ProgressResponse {
        if let failsAfter, sent.count >= failsAfter { throw URLError(.cannotConnectToHost) }
        let month = request.url?.lastPathComponent ?? ""
        sent.append(month)
        hosts.insert(request.url?.host ?? "")
        if status < 300 { files[month] = request.httpBody }
        let hash = request.value(forHTTPHeaderField: "X-Content-SHA256") ?? ""
        return ProgressResponse(statusCode: status, body: Data("{\"sha256\":\"\(hash)\"}".utf8))
    }

    /// The stored month's days by date.
    func days(_ month: String) throws -> sending [String: [String: Any]] {
        guard let data = files[month] else { return [:] }
        let document = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        let days = document?["days"] as? [[String: Any]] ?? []
        return Dictionary(uniqueKeysWithValues: days.map { ($0["date"] as? String ?? "", $0) })
    }

    func value(_ field: String, on day: String) throws -> Double? {
        try days(String(day.prefix(7)))[day]?[field] as? Double
    }

    func listedDays(_ month: String) throws -> [String] { try days(month).keys.sorted() }
}
