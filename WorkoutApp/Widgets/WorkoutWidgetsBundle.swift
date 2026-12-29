import WidgetKit
import SwiftUI

/// The `WorkoutWidgets` extension's entry point: the Live Activity
/// widget and the home-screen widget (`Widgets/HomeWidget.swift`).
@main
struct WorkoutWidgetsBundle: WidgetBundle {
    var body: some Widget {
        SessionLiveActivityWidget()
        HomeWidget()
    }
}
