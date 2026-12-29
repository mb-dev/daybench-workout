import Foundation

/// The four root tabs. Pulled out of `RootView` into its own file so the
/// dozens of other screens that take `@Binding var selectedTab: AppTab`
/// don't need `RootView` itself in scope — `RootView` is the real app's
/// tab-hosting entry point (`WindowGroup { RootView() }`), which
/// `DesignWall` (entry: `DesignWallApp` → `DesignWallRootView`) never
/// uses. `DesignWall` excludes `RootView.swift` from its sources
/// entirely (see project.yml) rather than platform-gating it, since
/// `RootView` pulls in app-only wiring (`WidgetCenter`, the HealthKit/
/// watch-mirroring coordinators, the Live Activity hooks) that has no
/// reason to exist in the Wall's build at all, Catalyst or not. Splitting
/// `Tab` out here is what makes that exclusion possible without breaking
/// every other screen's tab binding.
enum AppTab: String, CaseIterable, Codable {
    case home    = "house"
    case session = "play.circle"
    case progress = "chart.line.uptrend.xyaxis"
    case program  = "calendar"

    var label: String {
        switch self {
        case .home:     "Home"
        case .session:  "Session"
        case .progress: "Progress"
        case .program:  "Program"
        }
    }
}
