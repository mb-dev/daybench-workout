import Foundation
import SwiftData

/// Everything the logbook can export, already shaped as documents.
public struct ExportBundle: Equatable, Sendable {
    public var sessions: [SessionExport]
    public var cardioLogs: [CardioLogExport]
    public var bodyWeights: [BodyWeightExport]

    public var isEmpty: Bool { sessions.isEmpty && cardioLogs.isEmpty && bodyWeights.isEmpty }

    /// Reads the logbook. Only CLOSED sessions (`isComplete == true`) are
    /// exported: an in-flight session is still changing on every logged
    /// set, so publishing it would ship a half-written record that the next
    /// publish immediately supersedes, and the reader could mistake the
    /// partial state for what happened. Cardio logs attached to a session
    /// travel inside it; only standalone logs get their own document.
    public static func fetch(from context: ModelContext) throws -> ExportBundle {
        let sessions = try context.fetch(FetchDescriptor<WorkoutSession>(
            predicate: #Predicate { $0.isComplete == true }
        ))
        let targetsBySession = Dictionary(
            grouping: try context.fetch(FetchDescriptor<SessionTargetSnapshot>()),
            by: \.sessionID
        )
        let cardio = try context.fetch(FetchDescriptor<CardioSessionLog>())
            .filter { $0.session == nil }
        let bodyWeights = try context.fetch(FetchDescriptor<BodyWeightEntry>())

        return ExportBundle(
            sessions: sessions
                .sorted { ($0.date, $0.id) < ($1.date, $1.id) }
                .map { SessionExport.make(session: $0, targets: targetsBySession[$0.id] ?? []) },
            cardioLogs: cardio
                .sorted { ($0.date, $0.id) < ($1.date, $1.id) }
                .map(CardioLogExport.init),
            bodyWeights: bodyWeights
                .sorted { ($0.date, $0.id) < ($1.date, $1.id) }
                .map(BodyWeightExport.init)
        )
    }

    /// Encoded documents, oldest first within each kind, so a batch that is
    /// cut short has shipped the oldest history.
    public func documents() throws -> [ExportDocument] {
        try sessions.map { ExportDocument(kind: .sessions, id: $0.id, date: $0.date, data: try ExportCoding.encode($0)) }
            + cardioLogs.map { ExportDocument(kind: .cardio, id: $0.id, date: $0.date, data: try ExportCoding.encode($0)) }
            + bodyWeights.map { ExportDocument(kind: .bodyweight, id: $0.id, date: $0.date, data: try ExportCoding.encode($0)) }
    }
}
