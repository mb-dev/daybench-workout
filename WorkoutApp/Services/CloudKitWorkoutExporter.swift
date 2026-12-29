import CloudKit
import Combine
import Foundation
import SwiftData
import WorkoutFlow

enum CloudKitWorkoutExportError: LocalizedError {
    case iCloudUnavailable(CKAccountStatus)
    case noExportableData
    case payloadNotValidUTF8

    var errorDescription: String? {
        switch self {
        case .iCloudUnavailable(let status):
            "iCloud is not available: \(status.exportDescription)"
        case .noExportableData:
            "No completed workout sessions or body-weight entries to export."
        case .payloadNotValidUTF8:
            "Encoded export payload was not valid UTF-8."
        }
    }
}

struct CloudWorkoutExportResult: Equatable {
    var exportedSessions: Int
    var exportedCardioLogs: Int
    var exportedBodyWeights: Int
    var exportedAt: Date
}

@MainActor
final class CloudKitWorkoutExporter: ObservableObject {
    static let containerIdentifier = "iCloud.com.moshechen.workoutapp.WorkoutApp"

    private let container: CKContainer
    private let database: CKDatabase

    init(container: CKContainer? = nil) {
        self.container = container ?? CKContainer(identifier: CloudKitWorkoutExporter.containerIdentifier)
        self.database = self.container.privateCloudDatabase
    }

    /// Uploads every closed session, standalone cardio log and body-weight
    /// entry as the same schema-versioned JSON the laptop publisher sends.
    func export(context: ModelContext) async throws -> CloudWorkoutExportResult {
        let bundle = try ExportBundle.fetch(from: context)
        guard !bundle.isEmpty else {
            throw CloudKitWorkoutExportError.noExportableData
        }

        let accountStatus = try await container.accountStatus()
        guard accountStatus == .available else {
            throw CloudKitWorkoutExportError.iCloudUnavailable(accountStatus)
        }

        let exportedAt = Date.now
        let manifest = CKRecord(recordType: "WorkoutExport", recordID: CKRecord.ID(recordName: "latest"))
        manifest["schemaVersion"] = NSNumber(value: ExportCoding.schemaVersion)
        manifest["exportedAt"] = exportedAt as NSDate
        manifest["sessionCount"] = NSNumber(value: bundle.sessions.count)
        manifest["bodyWeightCount"] = NSNumber(value: bundle.bodyWeights.count)
        manifest["standaloneCardioCount"] = NSNumber(value: bundle.cardioLogs.count)
        manifest["sessionIDs"] = bundle.sessions.map(\.id).joined(separator: ",") as NSString

        let sessionRecords = try bundle.sessions.map { try record(for: $0, exportedAt: exportedAt) }
        let bodyWeightRecord = try record(bodyWeights: bundle.bodyWeights, exportedAt: exportedAt)
        let cardioRecords = try bundle.cardioLogs.map { try record(for: $0, exportedAt: exportedAt) }

        let recordsToSave = [manifest, bodyWeightRecord] + sessionRecords + cardioRecords
        _ = try await database.modifyRecords(saving: recordsToSave, deleting: [])
        return CloudWorkoutExportResult(
            exportedSessions: bundle.sessions.count,
            exportedCardioLogs: bundle.cardioLogs.count,
            exportedBodyWeights: bundle.bodyWeights.count,
            exportedAt: exportedAt
        )
    }

    private func record(for cardioLog: CardioLogExport, exportedAt: Date) throws -> CKRecord {
        let record = CKRecord(recordType: "CardioLogExport", recordID: CKRecord.ID(recordName: cardioLog.id))
        record["schemaVersion"] = NSNumber(value: cardioLog.schemaVersion)
        record["exportedAt"] = exportedAt as NSDate
        record["sessionDate"] = cardioLog.date as NSDate
        record["planID"] = cardioLog.planID as NSString
        record["workoutName"] = cardioLog.workoutName as NSString
        record["durationSeconds"] = NSNumber(value: cardioLog.totalDurationSeconds)
        record["activityKind"] = cardioLog.activityKind as NSString
        record["distanceMeters"] = cardioLog.distanceMeters.map(NSNumber.init(value:))
        record["payload"] = try encodedPayloadString(for: cardioLog) as NSString
        return record
    }

    private func record(for session: SessionExport, exportedAt: Date) throws -> CKRecord {
        let record = CKRecord(recordType: "WorkoutSessionExport", recordID: CKRecord.ID(recordName: session.id))
        record["schemaVersion"] = NSNumber(value: session.schemaVersion)
        record["exportedAt"] = exportedAt as NSDate
        record["sessionDate"] = session.date as NSDate
        record["planID"] = session.dayID as NSString
        record["workoutName"] = session.dayName as NSString
        record["workoutCategory"] = session.category as NSString
        record["durationSeconds"] = NSNumber(value: session.durationSeconds)
        record["isComplete"] = NSNumber(value: session.isComplete)
        record["totalSets"] = NSNumber(value: session.sets.count)
        record["note"] = (session.note ?? "") as NSString
        record["payload"] = try encodedPayloadString(for: session) as NSString
        return record
    }

    private func record(bodyWeights: [BodyWeightExport], exportedAt: Date) throws -> CKRecord {
        let record = CKRecord(recordType: "WorkoutBodyWeightExport", recordID: CKRecord.ID(recordName: "latest"))
        record["schemaVersion"] = NSNumber(value: ExportCoding.schemaVersion)
        record["exportedAt"] = exportedAt as NSDate
        record["entryCount"] = NSNumber(value: bodyWeights.count)
        record["payload"] = try encodedPayloadString(for: bodyWeights) as NSString
        return record
    }

    /// A failable decode (never the lossy replacement-character behavior
    /// of `String(decoding:as:)`) — a `JSONEncoder`'s own output is always
    /// valid UTF-8, so this only ever throws if something upstream is
    /// badly broken, in which case the export should stop, not upload
    /// silently-corrupted text.
    private func encodedPayloadString<T: Encodable>(for value: T) throws -> String {
        guard let payload = String(bytes: try ExportCoding.encode(value), encoding: .utf8) else {
            throw CloudKitWorkoutExportError.payloadNotValidUTF8
        }
        return payload
    }
}

private extension CKAccountStatus {
    var exportDescription: String {
        switch self {
        case .available:
            "available"
        case .couldNotDetermine:
            "could not determine"
        case .noAccount:
            "no iCloud account"
        case .restricted:
            "restricted"
        case .temporarilyUnavailable:
            "temporarily unavailable"
        @unknown default:
            "unknown"
        }
    }
}
