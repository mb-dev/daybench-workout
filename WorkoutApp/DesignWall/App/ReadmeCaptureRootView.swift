import SwiftUI
import SwiftData
import WorkoutCore
import WorkoutFlow

/// The screens behind the README pictures: production views over made-up
/// history of the bundled starter program, the bundled sample gym and a
/// made-up coach chat.
struct ReadmeCaptureRootView: View {
    enum Scene: String {
        case today
        case program
        case session
        case complete
        case progress
        case gym
        case coach
        case welcome

        var selectedTab: AppTab {
            switch self {
            case .today, .gym, .coach, .welcome: .home
            case .program: .program
            case .session, .complete: .session
            case .progress: .progress
            }
        }
    }

    let scene: Scene

    @Environment(\.modelContext) private var modelContext
    @State private var selectedTab: AppTab
    @State private var homeEngine: SessionEngine
    @State private var activeEngine: SessionEngine?
    @State private var completedEngine: SessionEngine?
    @State private var isReady = false
    private let programStore = ProgramProgressStore.shared
    private let today: Date

    init(scene: Scene) {
        self.scene = scene
        let today = DesignFixtures.readmeToday(programStore: .shared)
        self.today = today
        self._selectedTab = State(initialValue: scene.selectedTab)
        self._homeEngine = State(initialValue: SessionEngine(
            clock: ManualClock(now: today),
            announcer: SilentAnnouncer()
        ))
    }

    var body: some View {
        Group {
            if !isReady {
                Theme.bg.ignoresSafeArea()
            } else if scene == .complete, let completedEngine {
                NavigationStack {
                    SessionCompleteView(engine: completedEngine, selectedTab: $selectedTab)
                }
                .environment(completedEngine)
            } else if scene == .gym {
                NavigationStack {
                    GymDetailView(gymID: "sample-gym")
                }
            } else if scene == .welcome {
                WelcomeView(openedLink: .constant(nil), onPicked: { _ in }, onLookAround: {})
            } else if scene == .coach {
                CoachPanel(context: coachContext)
            } else {
                tabs
            }
        }
        .preferredColorScheme(.dark)
        .tint(Theme.ink)
        .environment(\.navigate, NavigateAction { _ in })
        .onAppear(perform: prepare)
    }

    private var displayedSessionEngine: SessionEngine {
        activeEngine ?? homeEngine
    }

    private var tabs: some View {
        TabView(selection: $selectedTab) {
            HomeView(sessionVM: homeEngine, selectedTab: $selectedTab)
                .tabItem { Label("Home", systemImage: AppTab.home.rawValue) }
                .tag(AppTab.home)

            ActiveSessionView(engine: displayedSessionEngine, selectedTab: $selectedTab)
                .tabItem { Label("Session", systemImage: AppTab.session.rawValue) }
                .tag(AppTab.session)

            ProgressView(selectedTab: $selectedTab)
                .tabItem { Label("Progress", systemImage: AppTab.progress.rawValue) }
                .tag(AppTab.progress)

            ProgramView(sessionVM: homeEngine, selectedTab: $selectedTab)
                .tabItem { Label("Program", systemImage: AppTab.program.rawValue) }
                .tag(AppTab.program)
        }
        .environment(displayedSessionEngine)
    }

    private func prepare() {
        guard !isReady else { return }
        switch scene {
        case .coach:
            // Written before the chat is first read.
            seedCoachChat()
        case .gym, .welcome:
            break
        case .complete:
            completedEngine = DesignFixtures.makeCompletedSessionVM(modelContext: modelContext)
        case .today, .session, .program, .progress:
            DesignFixtures.seedReadmeHistoryFixture(
                modelContext: modelContext,
                programStore: programStore,
                today: today,
                includingToday: scene == .program || scene == .progress
            )
        }
        homeEngine.modelContext = modelContext
        if scene == .session { startSession() }
        selectedTab = scene.selectedTab
        isReady = true
    }

    /// Part-way through today's session: two sets of the first lift logged.
    private func startSession() {
        let clock = ManualClock(now: today)
        let engine = SessionEngine(
            clock: clock,
            programStore: programStore,
            announcer: SilentAnnouncer()
        )
        engine.modelContext = modelContext
        engine.heartRateProvider = SyntheticHeartRateProvider(currentHeartRate: 124)
        guard let day = ProgramLibrary.scheduledDay(on: today, store: programStore),
              let plan = ProgramLibrary.plan(dayID: day.id, on: today, store: programStore),
              engine.start(plan: plan)
        else { return }
        DesignFixtures.walkReadmeSession(engine, clock: clock, week: 2, setLimit: 2)
        // The rest after the second set has run out.
        DesignFixtures.runOutRest(engine, clock: clock)
        activeEngine = engine
    }

    private func coachContext() -> CoachContext {
        CoachContext(
            date: today.formatted(.iso8601.year().month().day()),
            dayName: ProgramLibrary.scheduledDay(on: today, store: programStore)?.name
        )
    }

    /// A short made-up exchange, in the file the chat keeps its messages in.
    private func seedCoachChat() {
        struct Message: Encodable {
            var id: String
            var text: String
            var at: Date
            var state = CoachMessage.State.done
            var reply: String
        }
        struct Saved: Encodable {
            var available = true
            var cursor = 0
            var messages: [Message]
        }
        func message(_ id: String, _ text: String, _ reply: String, minutesAgo: Double) -> Message {
            Message(id: id, text: text, at: today.addingTimeInterval(-minutesAgo * 60), reply: reply)
        }
        let saved = Saved(messages: [
            message(
                "example-1",
                "I slept badly. Can today be shorter?",
                "Yes. I cut every lift to **3 sets** and left the triceps work out. Weights stay as they were. It should take about 25 minutes.",
                minutesAgo: 12
            ),
            message(
                "example-2",
                "My left shoulder pinched on the incline press last week.",
                "Then today's incline press is swapped for the machine chest press. Start light, and stop if it pinches again.",
                minutesAgo: 9
            ),
            message(
                "example-3",
                "Thanks. What should I beat on the bench?",
                "Last time you did **135 lb for 8 reps**. Keep the weight and aim for 9.",
                minutesAgo: 6
            ),
        ])
        let folder = URL.applicationSupportDirectory.appending(path: "Coach")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? JSONEncoder().encode(saved).write(to: folder.appending(path: "chat.json"))
    }
}
