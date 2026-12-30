import Foundation
import SwiftData
import WidgetKit
import WorkoutCore
import WorkoutFlow

/// The one engine that runs real workouts, with everything that follows it:
/// Watch, Live Activity, alerts, widget and computer. It does not belong to a
/// screen, because the Watch can start a workout while the phone is locked in
/// a pocket and shows none.
@MainActor
final class PhoneSession {
    static let shared = PhoneSession()

    let engine = SessionEngine(announcer: PhoneWorkoutAudioCoordinator.shared)
    private let watch = HeartRateMirroringCoordinator.shared
    private var context: ModelContext?

    var isTraining: Bool { engine.phase != .notStarted && engine.phase != .complete }

    /// Called by the screens when they appear, and before a start from the
    /// Watch.
    func connect(context: ModelContext) {
        guard self.context !== context else { return }
        self.context = context
        engine.modelContext = context
        engine.heartRateProvider = watch
        engine.onSessionStateChanged = { [engine, watch] in
            WorkoutNotificationCoordinator.shared.sync(snapshot: engine.liveActivitySnapshot)
            watch.syncWatchHaptics(engine.watchHapticSchedule)
            watch.syncWatchSessionCard(engine.watchSessionCard)
        }
        engine.onWatchHapticCue = { [watch] cue in watch.sendWatchHapticCue(cue) }
        engine.onSessionStarted = { [engine, watch] in
            WorkoutNotificationCoordinator.shared.prepareForWorkoutAlerts()
            watch.launchWatchApp(for: engine.plan, sessionID: engine.state?.sessionRowID, startedAt: engine.startedAt)
            #if !targetEnvironment(macCatalyst)
            LiveActivityCoordinator.shared.sessionStarted(viewModel: engine)
            #endif
        }
        engine.onSessionEnded = { [watch, weak self] in
            WorkoutNotificationCoordinator.shared.cancel()
            watch.sendStopSignal()
            #if !targetEnvironment(macCatalyst)
            LiveActivityCoordinator.shared.sessionEnded()
            #endif
            // Runs after this synchronous end path, so the session is closed.
            // Sending is best effort: it never blocks or fails the workout.
            Task {
                self?.showToday()
                await PhonePairing.send(context: context)
            }
        }
    }

    /// Redraws what shows today outside the app: the widget and the Watch.
    func showToday() {
        WidgetCenter.shared.reloadTimelines(ofKind: "HomeWidget")
        guard let context, !SampleData.isActive else { return }
        watch.syncWatchToday(watchToday(context: context))
    }

    private func sessions(_ context: ModelContext) -> [WorkoutSession] {
        (try? context.fetch(FetchDescriptor<WorkoutSession>())) ?? []
    }

    /// Today and the six days after it, so that the Watch is right in the
    /// morning before the phone app was opened.
    func watchToday(context: ModelContext, calendar: Calendar = .mondayFirst) -> WatchToday {
        guard engine.programStore.activePlanID != nil,
              !ProgramLibrary.isWaitingForTraining(store: engine.programStore) else { return WatchToday(days: []) }
        let sessions = sessions(context)
        let reading = TodayReading(sessions: sessions, engine: engine)
        let done = reading.done.map { "\($0.displayName.components(separatedBy: " · ")[0]), \(HomeSessionDisplay.compactDetail(for: $0, showsHeartRate: false))" }
        let today = WatchToday.day(
            on: reading.today, start: reading.start, isOpen: reading.isWorkoutOpen, done: done,
            next: reading.offer?.nextText(from: reading.today)
        )
        let later = (1...6).compactMap { offset -> WatchToday.Day? in
            guard let date = calendar.date(byAdding: .day, value: offset, to: reading.today),
                  let offer = ProgramLibrary.todayOffer(
                      on: date, ledger: reading.ledger, store: engine.programStore, overrides: .shared
                  ) else { return nil }
            return WatchToday.day(
                on: date, start: offer.start, isOpen: !offer.isRestDay, done: [], next: offer.nextText(from: date)
            )
        }
        return WatchToday(days: [today] + later)
    }

    /// "Start" on the Watch: what Home's own Start button would run. A
    /// workout that already runs, or was cut off today, goes on.
    func startForWatch(context: ModelContext) -> WatchStartAnswer {
        guard !SampleData.isActive, engine.programStore.activePlanID != nil,
              !ProgramLibrary.isWaitingForTraining(store: engine.programStore) else {
            return .refused("Open Daybench on your iPhone first.")
        }
        connect(context: context)
        if isTraining {
            watch.expectWatchWorkout()
            return .running(engine.plan)
        }
        if resumeCutOffWorkout(watchStartsItself: true) { return .running(engine.plan) }
        let reading = TodayReading(sessions: sessions(context), engine: engine)
        guard reading.isWorkoutOpen, let plan = reading.start else {
            showToday()
            return .refused("There is no workout to start today. Pick one on your iPhone.")
        }
        watch.nextWorkoutStartsOnWatch = true
        defer { watch.nextWorkoutStartsOnWatch = false }
        guard engine.start(plan: plan) else { return .refused("The workout did not start. Start it on your iPhone.") }
        return .running(engine.plan)
    }

    /// "Reconnect" on the Watch after the iPhone closed the app.
    func resumeForWatch(context: ModelContext) {
        connect(context: context)
        resumeCutOffWorkout(watchStartsItself: false)
    }

    @discardableResult
    private func resumeCutOffWorkout(watchStartsItself: Bool) -> Bool {
        guard engine.phase == .notStarted, engine.checkForResumeOffer() != nil,
              engine.restoreActiveSessionIfNeeded() else { return false }
        watch.launchWatchApp(
            for: engine.plan, sessionID: engine.state?.sessionRowID, startedAt: engine.startedAt, startsItself: watchStartsItself
        )
        return true
    }
}
