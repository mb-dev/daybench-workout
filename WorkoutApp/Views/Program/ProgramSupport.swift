import SwiftUI
import WorkoutCore

extension WorkoutCategory {
    var programIconName: String {
        switch self {
        case .strength: "dumbbell.fill"
        case .mobility: "figure.flexibility"
        case .cardio: "heart"
        }
    }
}
