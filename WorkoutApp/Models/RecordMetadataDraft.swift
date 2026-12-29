import Foundation
import WorkoutCore
import WorkoutFlow

/// The ONE metadata draft behind the edit sheet for both editable record
/// types — a workout session and a standalone cardio log. Same fields,
/// same validation; the conditioning split only exists for a cardio log
/// (`nil` hides the section and skips its validation).
struct RecordMetadataDraft: Equatable {
    var workoutName: String
    var date: Date
    var durationMinutes: Int
    var durationRemainderSeconds: Int
    var conditioningMinutes: Int?
    var conditioningRemainderSeconds: Int?
    var averageHeartRateText: String
    var distanceMilesText: String?
    var note: String

    init(session: WorkoutSession) {
        self.workoutName = session.displayName
        self.date = session.date
        self.durationMinutes = max(0, session.durationSeconds / 60)
        self.durationRemainderSeconds = max(0, session.durationSeconds % 60)
        self.conditioningMinutes = nil
        self.conditioningRemainderSeconds = nil
        self.averageHeartRateText = session.averageHeartRate.map { Format.compact($0) } ?? ""
        self.distanceMilesText = nil
        self.note = session.note ?? ""
    }

    init(log: CardioSessionLog) {
        self.workoutName = log.displayName
        self.date = log.date
        self.durationMinutes = max(0, log.totalDurationSeconds / 60)
        self.durationRemainderSeconds = max(0, log.totalDurationSeconds % 60)
        self.conditioningMinutes = max(0, log.conditioningDurationSeconds / 60)
        self.conditioningRemainderSeconds = max(0, log.conditioningDurationSeconds % 60)
        self.averageHeartRateText = log.averageHeartRate.map { Format.compact($0) } ?? ""
        self.distanceMilesText = log.distanceMiles.map { Format.compact($0) } ?? ""
        self.note = log.note ?? ""
    }

    var trimmedWorkoutName: String {
        workoutName.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// The name to store: a name nobody edited keeps its stored form.
    private func storedName(replacing stored: String) -> String {
        SessionPlan.displayName(ofStored: stored) == trimmedWorkoutName ? stored : trimmedWorkoutName
    }

    var trimmedNote: String {
        note.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var trimmedAverageHeartRateText: String {
        averageHeartRateText.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var trimmedDistanceMilesText: String {
        distanceMilesText?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    }

    var totalDurationSeconds: Int {
        max(0, durationMinutes) * 60 + min(max(0, durationRemainderSeconds), 59)
    }

    var hasConditioningSplit: Bool { conditioningMinutes != nil }

    var conditioningDurationSeconds: Int {
        max(0, conditioningMinutes ?? 0) * 60 + min(max(0, conditioningRemainderSeconds ?? 0), 59)
    }

    var parsedAverageHeartRate: Double? {
        let text = trimmedAverageHeartRateText
        guard !text.isEmpty else { return nil }
        return Double(text)
    }

    var averageHeartRateIsValid: Bool {
        let text = trimmedAverageHeartRateText
        guard !text.isEmpty else { return true }
        guard let value = parsedAverageHeartRate else { return false }
        return (30...240).contains(value)
    }

    var parsedDistanceMiles: Double? {
        let text = trimmedDistanceMilesText
        guard !text.isEmpty else { return nil }
        return Double(text)
    }

    var distanceMilesIsValid: Bool {
        guard distanceMilesText != nil else { return true }
        let text = trimmedDistanceMilesText
        guard !text.isEmpty else { return true }
        guard let value = parsedDistanceMiles else { return false }
        return value > 0 && value < 1_000
    }

    var conditioningDurationIsValid: Bool {
        !hasConditioningSplit || conditioningDurationSeconds <= totalDurationSeconds
    }

    var canSave: Bool {
        !trimmedWorkoutName.isEmpty
            && averageHeartRateIsValid
            && distanceMilesIsValid
            && conditioningDurationIsValid
            && (!hasConditioningSplit || totalDurationSeconds > 0)
    }

    func apply(to session: WorkoutSession) {
        let originalDate = session.date
        let dateShift = date.timeIntervalSince(originalDate)
        session.workoutName = storedName(replacing: session.workoutName)
        session.date = date
        session.isComplete = true
        session.durationSeconds = totalDurationSeconds
        session.averageHeartRate = parsedAverageHeartRate
        session.note = trimmedNote.isEmpty ? nil : trimmedNote
        shiftChildDates(in: session, by: dateShift)

        guard !session.cardioLogs.isEmpty, session.isCardioOnlySummary else { return }
        for log in session.cardioLogs {
            log.workoutName = storedName(replacing: log.workoutName)
            log.totalDurationSeconds = totalDurationSeconds
            log.pausedDurationSeconds = min(log.pausedDurationSeconds, totalDurationSeconds)
            log.mainPhaseDurationSeconds = min(log.mainPhaseDurationSeconds, totalDurationSeconds)
            log.averageHeartRate = parsedAverageHeartRate
            log.note = trimmedNote.isEmpty ? nil : trimmedNote
        }
    }

    func apply(to log: CardioSessionLog) {
        let name = storedName(replacing: log.workoutName)
        let noteText = trimmedNote.isEmpty ? nil : trimmedNote

        log.workoutName = name
        log.date = date
        log.totalDurationSeconds = totalDurationSeconds
        log.pausedDurationSeconds = min(log.pausedDurationSeconds, totalDurationSeconds)
        log.mainPhaseDurationSeconds = conditioningDurationSeconds
        log.averageHeartRate = parsedAverageHeartRate
        log.distanceMiles = parsedDistanceMiles
        log.note = noteText

        if let session = log.session, session.isCardioOnlySummary {
            session.workoutName = name
            session.date = date
            session.durationSeconds = totalDurationSeconds
            session.averageHeartRate = parsedAverageHeartRate
            session.note = noteText
            session.isComplete = true
        }
    }

    private func shiftChildDates(in session: WorkoutSession, by interval: TimeInterval) {
        guard interval != 0 else { return }

        for round in session.rounds {
            round.startedAt = round.startedAt.addingTimeInterval(interval)
            round.completedAt = round.completedAt?.addingTimeInterval(interval)
            for set in round.sets {
                set.date = set.date.addingTimeInterval(interval)
            }
        }

        for log in session.cardioLogs {
            log.date = log.date.addingTimeInterval(interval)
        }

        for timing in session.activityTimings {
            timing.startedAt = timing.startedAt.addingTimeInterval(interval)
            timing.endedAt = timing.endedAt?.addingTimeInterval(interval)
        }
    }
}
