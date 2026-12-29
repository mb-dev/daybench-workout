import Foundation
import WorkoutCore
import WorkoutFlow

enum HomeSessionDisplay {
    static func standaloneCardioLogs(from logs: [CardioSessionLog]) -> [CardioSessionLog] {
        logs.filter { $0.session == nil }
    }

    static func compactDetail(for session: WorkoutSession) -> String {
        let category = WorkoutCategory(rawValue: session.workoutCategoryRawValue) ?? .strength
        let heartRateDetail = session.averageHeartRate.map {
            "\($0.formatted(.number.precision(.fractionLength(0...0)))) bpm avg"
        }

        func includingHeartRate(_ detail: String) -> String {
            [detail, heartRateDetail].compactMap { $0 }.joined(separator: " · ")
        }

        if category == .cardio || !session.cardioLogs.isEmpty {
            let miles = session.cardioLogs.compactMap(\.distanceMiles).reduce(0, +)
            if miles > 0 {
                return includingHeartRate("\(miles.formatted(.number.precision(.fractionLength(1...2)))) mi")
            }
            let conditioningSeconds = session.cardioLogs.reduce(0) { $0 + $1.conditioningDurationSeconds }
            if conditioningSeconds > 0 {
                return includingHeartRate("\(conditioningSeconds.minutesText) conditioning")
            }
            if let heartRateDetail {
                return heartRateDetail
            }
        }

        if category == .mobility, session.mobilityExerciseCount > 0 {
            return includingHeartRate("\(session.mobilityExerciseCount) exercise\(session.mobilityExerciseCount == 1 ? "" : "s")")
        }

        if session.hardSetCount > 0 {
            return includingHeartRate("\(session.hardSetCount) hard set\(session.hardSetCount == 1 ? "" : "s")")
        }

        if session.mobilityExerciseCount > 0 {
            return includingHeartRate("\(session.mobilityExerciseCount) exercise\(session.mobilityExerciseCount == 1 ? "" : "s")")
        }

        if session.totalSets > 0 {
            return includingHeartRate("\(session.totalSets) logged set\(session.totalSets == 1 ? "" : "s")")
        }

        if session.durationSeconds > 0 {
            return includingHeartRate(session.durationSeconds.durationText)
        }

        return heartRateDetail ?? "-"
    }

    static func cardioLogDetail(for log: CardioSessionLog) -> String {
        if let miles = log.distanceMiles {
            let distance = "\(miles.formatted(.number.precision(.fractionLength(1...2)))) mi"
            if let pace = log.averagePaceSecondsPerMile {
                return "\(distance) · \(pace.paceText)/mi"
            }
            return distance
        }
        if log.conditioningDurationSeconds > 0 {
            return "\(log.conditioningDurationSeconds.minutesText) conditioning"
        }
        if let averageHeartRate = log.averageHeartRate {
            return "\(averageHeartRate.formatted(.number.precision(.fractionLength(0...0)))) bpm avg"
        }
        return log.source.rawValue
    }
}

private extension Double {
    var paceText: String {
        let seconds = max(Int(rounded()), 0)
        return "\(seconds / 60):\(String(format: "%02d", seconds % 60))"
    }
}
