import WidgetKit
import SwiftUI
import SwiftData
import WorkoutCore
import WorkoutFlow

/// The home-screen widget — today's workout name/patterns plus
/// the same week-activity dots the Progress tab renders,
/// reusing `WorkoutFlow.showingUpDays` so the judgment can never drift
/// between the two surfaces.
///
/// This reads the shared SwiftData store and `ProgramProgressStore`
/// directly, instead of the app pushing a hand-rolled snapshot through
/// some other shared channel. Both genuinely require the
/// `WorkoutWidgets` extension to hold the
/// `group.com.moshechen.workoutapp` App Group entitlement — there is no
/// sandbox-safe way for an extension process to read data an app
/// process wrote without one (ActivityKit's `Activity.update` is a
/// special system-delivered channel that doesn't generalize to
/// WidgetKit's timeline provider). That entitlement requires a one-time
/// Xcode GUI step (signed-in account, App Groups capability registered
/// for this target) that a headless `xcodegen generate` can't do, so it
/// may be off in `project.yml`'s `WorkoutWidgets` target. While it is
/// off: `makeSharedModelContainerIfAvailable()` returns `nil`, and this widget
/// renders `HomeWidgetPlaceholderView` instead of crashing or showing
/// stale/wrong data. The moment the entitlement is restored, this file
/// needs zero changes — the provider starts reading real rows.
struct HomeWidgetEntry: TimelineEntry {
    let date: Date
    let content: HomeWidgetContent?
}

/// `nil` sub-fields mean "couldn't resolve a workout for today" (never
/// happens in practice — `ProgramLibrary.workout(on:)` always resolves
/// something — but keeps the view honest rather than force-unwrapping).
struct HomeWidgetContent {
    let todaysWorkoutName: String
    let todaysWorkoutPatterns: String
    let weekDayStates: [ShowingUpDayState] // always 7, Monday-first
}

struct HomeWidgetProvider: TimelineProvider {
    func placeholder(in context: Context) -> HomeWidgetEntry {
        HomeWidgetEntry(
            date: .now,
            content: HomeWidgetContent(
                todaysWorkoutName: "Hinge Day",
                todaysWorkoutPatterns: "Deadlift · Row · Carry",
                weekDayStates: [.done, .done, .today, .upcoming, .upcoming, .upcoming, .upcoming]
            )
        )
    }

    func getSnapshot(in context: Context, completion: @escaping (HomeWidgetEntry) -> Void) {
        completion(Self.computeEntry())
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<HomeWidgetEntry>) -> Void) {
        let entry = Self.computeEntry()
        // Data changes at most once a day (today's workout) or whenever a
        // session is logged; the app also calls
        // `WidgetCenter.shared.reloadTimelines(ofKind: HomeWidget.kind)`
        // on session start/end for a near-immediate refresh, so this
        // periodic fallback just covers the case where the app never
        // reopens (e.g. a missed day) — refresh at the next local midnight.
        let nextMidnight = Calendar.mondayFirst.startOfDay(
            for: Calendar.mondayFirst.date(byAdding: .day, value: 1, to: .now) ?? .now.addingTimeInterval(86_400)
        )
        completion(Timeline(entries: [entry], policy: .after(nextMidnight)))
    }

    /// Real read path: opens the shared store read-only, fetches this
    /// week's sessions, and reuses the exact same day-judgment function
    /// the Progress tab uses. Returns a `nil` `content` (→ placeholder
    /// view) when the App Group container isn't reachable yet.
    static func computeEntry() -> HomeWidgetEntry {
        guard let container = makeSharedModelContainerIfAvailable() else {
            return HomeWidgetEntry(date: .now, content: nil)
        }
        let context = ModelContext(container)
        let weekStart = Date.now.mondayWeekStart()
        let weekEnd = Calendar.mondayFirst.date(byAdding: .day, value: 7, to: weekStart) ?? weekStart
        let descriptor = FetchDescriptor<WorkoutSession>(
            predicate: #Predicate { $0.date >= weekStart && $0.date < weekEnd }
        )
        let sessions = (try? context.fetch(descriptor)) ?? []
        // The programs the app fetched, not only the ones it ships.
        ContentActivation.restoreActiveVersion()
        let today = Date.now
        let days = showingUpDays(for: weekStart, sessions: sessions)
        guard !ProgramLibrary.isWaitingForTraining(),
              let offer = ProgramLibrary.todayOffer(
                  on: today,
                  ledger: TrainingLog(sessions: sessions).ledger,
                  hasTrained: hasTrained(in: context),
                  overrides: .shared
              )
        else {
            return HomeWidgetEntry(date: today, content: HomeWidgetContent(
                todaysWorkoutName: "Open the app",
                todaysWorkoutPatterns: "To get your training",
                weekDayStates: days.map(\.state)
            ))
        }
        let done = TrainingLog(sessions: sessions).workouts(on: today).first { session in
            ProgramLibrary.activeProgram().flatMap { program in program.day(id: session.planID).map { !program.isRestDay($0) } } ?? true
        }
        let (name, detail) = text(for: offer, done: done?.displayName, on: today)
        return HomeWidgetEntry(
            date: today,
            content: HomeWidgetContent(
                todaysWorkoutName: name, todaysWorkoutPatterns: detail, weekDayStates: days.map(\.state)
            )
        )
    }

    private static func hasTrained(in context: ModelContext) -> Bool {
        let descriptor = FetchDescriptor<WorkoutSession>(predicate: #Predicate { $0.isComplete })
        return ((try? context.fetch(descriptor)) ?? []).contains(where: \.isPrimaryProgramSession)
    }

    /// The same answer Home gives, in two lines.
    static func text(for offer: TodayOffer, done: String?, on today: Date) -> (name: String, detail: String) {
        let next = offer.nextText(from: today)
        if let done { return ("\(done) done", next ?? "") }
        switch offer.kind {
        case .workout, .firstWorkout:
            let plan = offer.start ?? offer.today
            return (plan.dayTitle, plan.lineupNames.joined(separator: " · "))
        case .rest, .chosenRest:
            return ("Rest day", next ?? "")
        }
    }
}

struct HomeWidgetEntryView: View {
    var entry: HomeWidgetEntry

    var body: some View {
        if let content = entry.content {
            VStack(alignment: .leading, spacing: 8) {
                Text("Today")
                    .font(.caption2)
                    .foregroundStyle(Theme.dim)
                Text(content.todaysWorkoutName)
                    .font(.headline)
                    .foregroundStyle(Theme.ink)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                Text(content.todaysWorkoutPatterns)
                    .font(.caption)
                    .foregroundStyle(Theme.dim)
                    .lineLimit(2)
                Spacer(minLength: 4)
                HStack(spacing: 5) {
                    ForEach(Array(content.weekDayStates.enumerated()), id: \.offset) { _, state in
                        Circle()
                            .fill(Theme.color(forDay: state))
                            .frame(width: 8, height: 8)
                    }
                }
            }
            .padding(12)
            .containerBackground(Theme.bg, for: .widget)
        } else {
            HomeWidgetPlaceholderView()
        }
    }

}

/// Shown whenever the shared App Group container isn't reachable — the
/// current, honest state of this widget until the owner re-registers the
/// App Groups capability (see the doc comment on `HomeWidgetEntry` above).
struct HomeWidgetPlaceholderView: View {
    var body: some View {
        VStack(spacing: 6) {
            Image(systemName: "figure.strengthtraining.traditional")
                .font(.title2)
                .foregroundStyle(Theme.ink)
            Text("Open Daybench")
                .font(.caption)
                .foregroundStyle(Theme.dim)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .containerBackground(Theme.bg, for: .widget)
    }
}

struct HomeWidget: Widget {
    static let kind = "HomeWidget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: Self.kind, provider: HomeWidgetProvider()) { entry in
            HomeWidgetEntryView(entry: entry)
        }
        .configurationDisplayName("Today's workout")
        .description("Today's workout and what you did this week.")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

#Preview(as: .systemSmall) {
    HomeWidget()
} timeline: {
    HomeWidgetEntry(
        date: .now,
        content: HomeWidgetContent(
            todaysWorkoutName: "Hinge Day",
            todaysWorkoutPatterns: "Deadlift · Row · Carry",
            weekDayStates: [.done, .skipped, .missed, .today, .upcoming, .upcoming, .upcoming]
        )
    )
    HomeWidgetEntry(date: .now, content: nil)
}
