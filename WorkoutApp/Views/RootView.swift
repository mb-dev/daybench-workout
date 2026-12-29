import SwiftUI
import SwiftData
import WidgetKit
import WorkoutCore
import WorkoutFlow

struct RootView: View {
    /// Whether these screens show the sample. They keep it while they are
    /// being replaced, when `SampleData` has already ended.
    var isSample = false
    /// A pairing link that arrived while the sample was showing.
    @Binding var openedLink: URL?
    let onLookAround: () -> Void
    let onLeaveSample: () -> Void
    @Environment(\.modelContext) private var modelContext
    @Environment(\.scenePhase) private var scenePhase
    @State private var navigator = AppNavigator()
    @State private var sessionVM = SessionEngine(announcer: PhoneWorkoutAudioCoordinator.shared)
    @State private var cardioMirroringCoordinator = HeartRateMirroringCoordinator.shared
    /// Non-nil when `checkForResumeOffer` found an in-flight session on
    /// launch; drives the resume offer's confirmation dialog below, with
    /// an explicit decline affordance ("Start Over").
    @State private var pendingResumeOffer: ResumeOffer?
    @State private var programStore = ProgramProgressStore.shared
    @State private var athleteProfile = AthleteProfileStore.shared
    @State private var githubAuth = GitHubAuth()
    /// The result of opening a pairing link, said once.
    @State private var pairingNotice: String?
    /// A link opened on the first screen, which shows how it went itself.
    @State private var firstScreenLink: URL?

    /// What stands between launch and the app: which program to run.
    private enum LaunchGate: String, Identifiable {
        case pickProgram
        var id: String { rawValue }
    }

    /// Automation runs (walks, screenshots) run the default program on a
    /// fresh container, so the gate does not apply to them.
    private var launchGate: LaunchGate? {
        guard !isAutomationRun else { return nil }
        return programStore.activePlanID == nil ? .pickProgram : nil
    }

    private var isAutomationRun: Bool {
        let env = ProcessInfo.processInfo.environment
        return env["UITEST_FAST_TIMERS"] != nil
            || env["SYNTHETIC_HEART_RATE_BPM"] != nil
            || env["SCREENSHOT_LIVE_ACTIVITY"] != nil
            || env["UITEST_BACKGROUND_TEMPO"] != nil
    }

    var body: some View {
        VStack(spacing: 0) {
            if isSample { SampleDataBar(onLeave: leaveSample) }
            tabs
        }
        .background(Theme.bg)
    }

    private var tabs: some View {
        @Bindable var navigator = navigator
        return TabView(selection: $navigator.selectedTab) {
            HomeView(sessionVM: sessionVM, selectedTab: $navigator.selectedTab)
                .tabItem { Label("Home", systemImage: AppTab.home.rawValue) }
                .tag(AppTab.home)

            ActiveSessionView(engine: sessionVM, selectedTab: $navigator.selectedTab)
                .tabItem { Label("Session", systemImage: AppTab.session.rawValue) }
                .tag(AppTab.session)

            ProgressView(selectedTab: $navigator.selectedTab)
                .tabItem { Label("Progress", systemImage: AppTab.progress.rawValue) }
                .tag(AppTab.progress)

            ProgramView(sessionVM: sessionVM, selectedTab: $navigator.selectedTab)
                .tabItem { Label("Program", systemImage: AppTab.program.rawValue) }
                .tag(AppTab.program)
        }
        .environment(sessionVM)
        .environment(navigator)
        .environment(\.navigate, NavigateAction { [navigator] route in
            // A session link always means the specific workout. If that
            // row is the active or restorable in-flight session, switch
            // straight to the workout; completed rows continue to their
            // immutable history detail. Day links use `.workoutDayDetail`
            // and intentionally bypass this branch.
            if case .workoutSessionDetail(let sessionID) = route {
                if sessionVM.activeSessionRowID == sessionID {
                    navigator.selectedTab = .session
                    return
                }
                if sessionVM.restoreActiveSessionIfNeeded(sessionID: sessionID) {
                    pendingResumeOffer = nil
                    navigator.selectedTab = .session
                    LiveActivityCoordinator.shared.sessionResumed(viewModel: sessionVM)
                    relaunchWatchForResumedSession()
                    return
                }
            }
            navigator.navigate(to: route)
        })
        .environment(githubAuth)
        .fullScreenCover(item: Binding(get: { launchGate }, set: { _ in })) { _ in
            WelcomeView(openedLink: $firstScreenLink, onPicked: { pickedID in
                // The screens behind this one may have read a start date on
                // an earlier day.
                programStore.setStartDate(Calendar.current.startOfDay(for: sessionVM.clock.now()), for: pickedID)
                programStore.activePlanID = pickedID
                Task {
                    await refreshAthleteProgram()
                    await HealthKitCardioImporter.shared.sync(modelContext: modelContext)
                }
            }, onLookAround: onLookAround)
        }
        .task {
            guard !isAutomationRun, !isSample else { return }
            configureDefinitionSync()
            await refreshAthleteProgram()
            await DefinitionSync.shared.check()
        }
        .onAppear {
            sessionVM.modelContext = modelContext
            guard !isSample else {
                // A workout tried here stays on this screen: no Watch, no
                // Live Activity, no alerts and nothing to publish.
                sessionVM.heartRateProvider = SyntheticHeartRateProvider(currentHeartRate: 124)
                return
            }
            sessionVM.onSessionStateChanged = { [weak sessionVM, cardioMirroringCoordinator] in
                guard let sessionVM else { return }
                let snapshot = sessionVM.liveActivitySnapshot
                WorkoutNotificationCoordinator.shared.sync(snapshot: snapshot)
                cardioMirroringCoordinator.syncWatchHaptics(sessionVM.watchHapticSchedule)
                cardioMirroringCoordinator.syncWatchSessionCard(sessionVM.watchSessionCard)
            }
            sessionVM.onWatchHapticCue = { [cardioMirroringCoordinator] cue in
                cardioMirroringCoordinator.sendWatchHapticCue(cue)
            }
            // `BodyWeightHealthKitCoordinator` is an independent HealthKit
            // consumer scoped to bodyMass only (the HR mirroring
            // coordinator above is untouched). Skipped under the same
            // screenshot envs as `prepareForMirroring()` in
            // `WorkoutApp.swift` so an automated screenshot run never
            // triggers a HealthKit authorization dialog either.
            if ProcessInfo.processInfo.environment["SYNTHETIC_HEART_RATE_BPM"] == nil,
               ProcessInfo.processInfo.environment["SCREENSHOT_LIVE_ACTIVITY"] == nil,
               BodyWeightHealthKitCoordinator.isSyncEnabled {
                BodyWeightHealthKitCoordinator.shared.start(modelContext: modelContext)
            }
            Task { await HealthKitCardioImporter.shared.sync(modelContext: modelContext) }
            // Screenshot/UI-test hook when
            // `SYNTHETIC_HEART_RATE_BPM` is set, `WorkoutApp.init()`
            // already skipped `prepareForMirroring()` (no HealthKit
            // dialog), so substitute a `SyntheticHeartRateProvider`
            // driven by that fixed value — the only way to get a
            // deterministic below/in/above-zone screenshot without a
            // real watch broadcasting.
            if ProcessInfo.processInfo.environment["UITEST_BACKGROUND_TEMPO"] != nil {
                sessionVM.heartRateProvider = SyntheticHeartRateProvider(currentHeartRate: 120)
                let plan = ProgramBlueprints.tuesday.plan(
                    at: ProgramLibrary.clock(store: sessionVM.programStore).position(on: sessionVM.clock.now())
                )
                _ = sessionVM.start(plan: plan)
                if sessionVM.phase == .timed { sessionVM.skipCurrentStep() }
                if let item = sessionVM.currentItem { sessionVM.toggleTempo(for: item) }
                navigator.selectedTab = .session
                LiveActivityCoordinator.shared.sessionStarted(viewModel: sessionVM)
            } else if let bpmString = ProcessInfo.processInfo.environment["SYNTHETIC_HEART_RATE_BPM"], let bpm = Double(bpmString) {
                sessionVM.heartRateProvider = SyntheticHeartRateProvider(currentHeartRate: bpm)
                // Drive straight to a timed exercise so the zone-color
                // screenshot doesn't also need UI automation to tap
                // through "Start Workout" — the ride plan begins on the
                // easy-start block, which has no HR target (only cadence),
                // so skip once onto the Main Set block, the one with the
                // `heartRateRange` the zone coloring reads.
                _ = sessionVM.start(plan: ridePlan(for: sessionVM))
                sessionVM.skipCurrentStep()
                navigator.selectedTab = .session
            } else if ProcessInfo.processInfo.environment["SCREENSHOT_LIVE_ACTIVITY"] != nil {
                // Same no-tap-automation constraint as the synthetic-HR
                // branch above — start a real session and start the Live Activity
                // directly (bypassing the closure wiring in the `else`
                // branch below, which only fires for the real HealthKit
                // path) so backgrounding the app puts a real
                // system-rendered Live Activity in the Dynamic Island for
                // `xcrun simctl io ... screenshot` to capture.
                sessionVM.heartRateProvider = SyntheticHeartRateProvider(currentHeartRate: 128)
                _ = sessionVM.start(plan: ridePlan(for: sessionVM))
                navigator.selectedTab = .session
                LiveActivityCoordinator.shared.sessionStarted(viewModel: sessionVM)
            } else {
                sessionVM.heartRateProvider = cardioMirroringCoordinator
                // The real path — every actual workout launches the
                // watch broadcaster, with a HealthKit activity matching
                // the plan. This is best-effort; the watch's manual Start
                // button remains the fallback.
                sessionVM.onSessionStarted = { [sessionVM, cardioMirroringCoordinator] in
                    WorkoutNotificationCoordinator.shared.prepareForWorkoutAlerts()
                    cardioMirroringCoordinator.launchWatchApp(for: sessionVM.plan, sessionID: sessionVM.state?.sessionRowID)
                    LiveActivityCoordinator.shared.sessionStarted(viewModel: sessionVM)
                }
                let context = modelContext
                sessionVM.onSessionEnded = { [cardioMirroringCoordinator, context] in
                    WorkoutNotificationCoordinator.shared.cancel()
                    cardioMirroringCoordinator.sendStopSignal()
                    LiveActivityCoordinator.shared.sessionEnded()
                    // Otherwise the home-screen widget's adherence dots go
                    // stale — nudge WidgetKit to re-run the timeline
                    // provider now rather than waiting for its own
                    // budgeted refresh. No-ops harmlessly while the widget
                    // lacks the App Group entitlement (nothing is
                    // listening yet).
                    WidgetCenter.shared.reloadTimelines(ofKind: "HomeWidget")
                    // Best-effort and off unless the owner set a laptop
                    // address: never blocks or fails the workout. Runs after
                    // this synchronous end path, so the session is closed.
                    // Apple Health goes after it, on its own.
                    Task {
                        await ProgressPublisher.shared.publishPending(context: context)
                        await HealthDailyPublisher.shared.run(mayAsk: false)
                    }
                }
                // A lingering in-flight session is OFFERED (the dialog
                // below), never just dropped the athlete back into.
                // `checkForResumeOffer` itself still silently reaps a
                // genuinely stale (not today) session on the spot, so
                // only a real, worth-asking-about offer ever reaches
                // `pendingResumeOffer`.
                pendingResumeOffer = sessionVM.checkForResumeOffer()
            }
        }
        .onOpenURL { url in
            if isSample { leaveSample(opening: url) } else { openPairingLink(url) }
        }
        .task(id: openedLink) {
            guard !isSample, let url = openedLink else { return }
            openedLink = nil
            openPairingLink(url)
        }
        .alert(
            "Pairing",
            isPresented: Binding(get: { pairingNotice != nil }, set: { if !$0 { pairingNotice = nil } })
        ) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(pairingNotice ?? "")
        }
        .onChange(of: scenePhase, initial: true) { _, newPhase in
            guard !isAutomationRun else { return }
            if newPhase == .active {
                Task { await CoachChat.shared.refresh() }
            } else if newPhase == .background {
                CoachChat.shared.pause()
            }
        }
        .onChange(of: scenePhase) { _, newPhase in
            switch newPhase {
            case .active:
                PhoneWorkoutAudioCoordinator.shared.returnToForeground()
                sessionVM.applicationDidBecomeActive()
                applyScheduledProgram()
                if !isAutomationRun { Task { await DefinitionSync.shared.check() } }
                Task { await HealthKitCardioImporter.shared.sync(modelContext: modelContext) }
                // A new day may have started, e.g. a completed workout
                // yesterday, while the app was backgrounded/closed.
                WidgetCenter.shared.reloadTimelines(ofKind: "HomeWidget")
            case .inactive, .background:
                // The engine persists its whole state on every mutation —
                // nothing extra to flush here.
                break
            @unknown default:
                break
            }
        }
        // `initial` covers a launch that starts out active. iOS's access
        // sheet never appears over a workout.
        .onChange(of: scenePhase, initial: true) { _, newPhase in
            guard newPhase == .active, !isAutomationRun else { return }
            let isTraining = pendingResumeOffer != nil
                || (sessionVM.phase != .notStarted && sessionVM.phase != .complete)
            Task { await HealthDailyPublisher.shared.run(mayAsk: !isTraining) }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.significantTimeChangeNotification)) { _ in
            // External surfaces and persisted state use absolute Dates. If
            // the wall clock changes, reconcile once and republish every
            // deadline so audio, Live Activity, notifications, and Watch all
            // move together instead of retaining different epochs.
            sessionVM.applicationDidBecomeActive()
            applyScheduledProgram()
        }
        .onChange(of: sessionVM.phase) { _, phase in
            if phase == .notStarted || phase == .complete {
                applyScheduledProgram()
            }
        }
        .onChange(of: athleteProfile.githubLogin) { _, _ in
            // Signing in to GitHub can bring the program.
            Task { await refreshAthleteProgram() }
        }
        .confirmationDialog(
            "Resume \(pendingResumeOffer?.workoutName ?? "today's workout")?",
            isPresented: Binding(
                get: { pendingResumeOffer != nil },
                set: { if !$0 { pendingResumeOffer = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button("Resume") {
                if sessionVM.restoreActiveSessionIfNeeded() {
                    navigator.selectedTab = .session
                    // Resumes whatever Live Activity ActivityKit kept
                    // alive across the app's termination, not a new one.
                    LiveActivityCoordinator.shared.sessionResumed(viewModel: sessionVM)
                    relaunchWatchForResumedSession()
                }
                pendingResumeOffer = nil
            }
            Button("Start Over", role: .destructive) {
                // The decline path reaps by content rather than an
                // unconditional discard, so real logged work from the
                // in-flight session survives as a finalized partial
                // workout instead of vanishing.
                sessionVM.declineResumeOffer()
                pendingResumeOffer = nil
            }
        } message: {
            Text("You still have this in progress from earlier today.")
        }
        .alert(
            "Watch Cardio Error",
            isPresented: Binding(
                get: { cardioMirroringCoordinator.errorMessage != nil },
                set: { if !$0 { cardioMirroringCoordinator.errorMessage = nil } }
            )
        ) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(cardioMirroringCoordinator.errorMessage ?? "Try again.")
        }
    }

    /// Newer program and pack editions come from the owner's laptop (the
    /// address `ProgressPublisher` already holds) on launch, on returning
    /// to the foreground and right after every publish. A check never runs
    /// while a session is in progress or waiting to be resumed, and a
    /// failed one changes nothing.
    /// A resumed session never goes through `onSessionStarted`, so the
    /// watch broadcaster has to be launched here too; otherwise heart rate
    /// stays off and Reconnect has nothing to retry.
    private func relaunchWatchForResumedSession() {
        guard !isAutomationRun else { return }
        cardioMirroringCoordinator.launchWatchApp(for: sessionVM.plan, sessionID: sessionVM.state?.sessionRowID)
    }

    private func configureDefinitionSync() {
        let sync = DefinitionSync.shared
        sync.isSessionActive = {
            pendingResumeOffer != nil || (sessionVM.phase != .notStarted && sessionVM.phase != .complete)
        }
        sync.onActivated = { [programStore] in
            // ContentRegistry swaps atomically but is not observable; see
            // `refreshAthleteProgram` for why re-saving bumps every view.
            programStore.activePlanID = programStore.activePlanID
            WidgetCenter.shared.reloadTimelines(ofKind: "HomeWidget")
        }
        ProgressPublisher.shared.afterPublish = { await DefinitionSync.shared.check() }
        // "Change today" reaches Home as soon as the coach has answered.
        CoachChat.shared.afterReply = { await DefinitionSync.shared.check() }
    }

    private func leaveSample() { leaveSample(opening: nil) }

    private func leaveSample(opening url: URL?) {
        // Stopped first: a running engine keeps saving where it is.
        sessionVM.reset()
        openedLink = url
        onLeaveSample()
    }

    private func openPairingLink(_ url: URL) {
        guard url.scheme == "workout" else { return }
        guard launchGate == nil else {
            firstScreenLink = url
            return
        }
        guard let link = PairLink(url) else {
            pairingNotice = "That is not a pairing link."
            return
        }
        Task {
            if await PhonePairing.pair(link, context: modelContext) {
                pairingNotice = "Paired with \(LaptopPairing.shared.computer ?? "your computer")."
            } else if case .failed(let reason) = LaptopPairing.shared.progress {
                pairingNotice = reason
            }
        }
    }

    /// Athlete-owned JSON is refreshed opportunistically. The previously
    /// activated immutable version (or the bundled fallback on first run)
    /// remains live when the network or GitHub authorization is unavailable.
    private func refreshAthleteProgram() async {
        applyScheduledProgram()
        if athleteProfile.githubLogin == nil {
            // Signed in before the app recorded the account name.
            await githubAuth.refreshAccountName()
        }
        let result = try? await AthleteProgramRemoteLoader().refresh(activePlanID: programStore.activePlanID)
        if result == .activated {
            if ProgramLibrary.activeProgram(store: programStore) != nil {
                AthleteStore.shared.setAwaitingTraining(false)
            }
            // ContentRegistry swaps atomically but is intentionally not an
            // observable UI object. Re-saving the same selection bumps the
            // program store revision so every plan-derived view re-resolves
            // against the newly activated JSON immediately.
            programStore.activePlanID = programStore.activePlanID
        }
    }

    /// A program the athlete file starts on a later day takes over then.
    private func applyScheduledProgram() {
        guard !isAutomationRun else { return }
        let busy = pendingResumeOffer != nil
            || (sessionVM.phase != .notStarted && sessionVM.phase != .complete)
        guard !busy else { return }
        if AthleteStore.shared.apply(to: programStore, on: sessionVM.clock.now()) {
            WidgetCenter.shared.reloadTimelines(ofKind: "HomeWidget")
        }
    }
}

/// The Sunday ride resolved at today's periodization position — the
/// screenshot branches start it regardless of weekday.
@MainActor
private func ridePlan(for engine: SessionEngine) -> SessionPlan {
    ProgramBlueprints.sunday.plan(
        at: ProgramLibrary.clock(store: engine.programStore).position(on: engine.clock.now())
    )
}

#Preview {
    RootView(openedLink: .constant(nil), onLookAround: {}, onLeaveSample: {})
        .modelContainer(makePreviewContainer())
}
