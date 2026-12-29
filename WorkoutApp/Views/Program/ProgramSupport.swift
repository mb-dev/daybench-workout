import SwiftUI
import WorkoutCore

extension ProgramClock.Position {
    /// "Macrocycle 1 · Wave 2 · Week 4" — the one shared position string
    /// every tab's header subtitle uses (`06`/`07`'s `.sub` line), so
    /// Progress and Program can never quietly drift into naming the same
    /// position two different ways.
    var headerSubtitle: String {
        "Macrocycle \(macrocycle) · Wave \(wave) · Week \(weekInCycle)"
    }
}

extension WorkoutCategory {
    var programIconName: String {
        switch self {
        case .strength: "dumbbell.fill"
        case .mobility: "figure.flexibility"
        case .cardio: "heart"
        }
    }
}
