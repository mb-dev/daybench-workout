import SwiftUI
import WorkoutCore
import WorkoutFlow

/// The one configuration screen for a program day, dated. Opened for
/// today it assembles the workout about to start (recovery preference,
/// Start). Opened for an upcoming date the same picker saves a
/// `WorkoutOccurrenceOverride` for that occurrence instead.
struct WorkoutConfigureView: View {
    let date: Date
    var sessionVM: SessionEngine
    @Binding var selectedTab: AppTab
    @State private var configuration: WorkoutOccurrenceConfigurationModel
    @State private var expandedVideoOptionID: String?
    @Environment(\.dismiss) private var dismiss

    /// `baseline` is the rotation's own resolution for `date`,
    /// override-free: the picker seeds from it plus any saved override,
    /// and saving diffs against it, so re-opening a configured day
    /// shows the saved picks without re-encoding them as new ones.
    init(
        date: Date,
        sessionVM: SessionEngine,
        selectedTab: Binding<AppTab>,
        overrideStore: WorkoutOccurrenceOverrideStore = .shared
    ) {
        self.date = date
        self.sessionVM = sessionVM
        self._selectedTab = selectedTab
        let baseline = ProgramLibrary.rotationPlan(on: date, store: sessionVM.programStore)
        let day = ProgramLibrary.activeProgram(store: sessionVM.programStore)?.day(id: baseline.dayID)
        self._configuration = State(initialValue: WorkoutOccurrenceConfigurationModel(
            date: date,
            baseline: baseline,
            regularRestSeconds: sessionVM.regularRestSeconds,
            day: day,
            store: overrideStore
        ))
    }

    private var isToday: Bool {
        Calendar.mondayFirst.isDate(date, inSameDayAs: sessionVM.clock.now())
    }

    private var dateText: String {
        date.formatted(.dateTime.weekday(.wide).month(.abbreviated).day())
    }

    /// Every tempo exercise the configured day carries — circuit drills
    /// plus the between-round stretch.
    private var tempoExercises: [Exercise] {
        var ids = configuration.plan.circuitDrillIDs
        if let stretchID = configuration.plan.restStretchID {
            ids.append(stretchID)
        }
        return ids.compactMap { Catalog.exercise(id: $0) }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                // Left-aligned pushed-screen header.
                ScreenHeader(title: configuration.baseline.name)
                HStack(spacing: 10) {
                    Chip(text: configuration.baseline.category.rawValue, color: Theme.categoryColor(configuration.baseline.category))
                    if !isToday {
                        Text(dateText)
                            .sessionFont(13, weight: .semibold)
                            .foregroundStyle(Theme.dim)
                    }
                }
                WorkoutSlotPickerSection(
                    configuredPlan: Binding(
                        get: { configuration.plan },
                        set: { configuration.updatePlan($0) }
                    ),
                    expandedVideoOptionID: $expandedVideoOptionID,
                    onSelect: { exerciseID, slotID in
                        configuration.selectExercise(exerciseID, forSlot: slotID)
                    },
                    onSelectGym: { gym in
                        configuration.selectGym(gym, isUsual: gym.id == GymStore.shared.gymInUse(configuration.baseline).id)
                    }
                )
                tempoExerciseSection
                if isToday {
                    recoveryPreferenceToggle
                    WorkoutStartButton(
                        plan: configuredPlan,
                        engine: sessionVM,
                        selectedTab: $selectedTab,
                        title: "Start"
                    )
                } else {
                    saveButton
                    if configuration.hasSavedOccurrence {
                        removeButton
                    }
                }
            }
            .padding()
        }
        .background(Theme.bg)
        .preferredColorScheme(.dark)
        .navigationTitle("")
    }

    /// An unchanged picker captures as an empty override, which `save`
    /// treats as removal — so the button only enables once there's
    /// either a difference to keep or a saved override this save would
    /// clear.
    private var saveButton: some View {
        CTAButton(title: "Done") {
            configuration.save()
            dismiss()
        }
        .disabled(
            configuration.pendingOccurrence.isEmpty
                && !configuration.hasSavedOccurrence
        )
    }

    private var removeButton: some View {
        Button {
            configuration.remove()
            dismiss()
        } label: {
            Text("Remove Customization")
                .sessionFont(13, weight: .semibold)
                .frame(maxWidth: .infinity)
        }
        .buttonStyle(.bordered)
        .tint(Theme.dim)
    }

    @ViewBuilder
    private var tempoExerciseSection: some View {
        if !tempoExercises.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                Text("Tempo Exercises").sessionFont(17, weight: .bold).foregroundStyle(Theme.ink)
                ForEach(tempoExercises) { exercise in
                    ExerciseDetailLink(
                        exerciseID: exercise.id,
                        exerciseName: exercise.name,
                        pattern: exercise.pattern,
                        usesLoggedSets: exercise.tracksWeight
                    ) {
                        TempoExerciseConfigurationRow(exercise: exercise)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    @ViewBuilder
    private var recoveryPreferenceToggle: some View {
        if configuration.baseline.category == .strength && configuration.baseline.restStretchID != nil {
            Card {
                Toggle(
                    isOn: Binding(
                        get: { configuration.usesRegularRest },
                        set: { configuration.setUsesRegularRest($0) }
                    )
                ) {
                    Label("Use \(sessionVM.regularRestSeconds)s rests instead", systemImage: "pause.circle")
                        .sessionFont(13)
                        .foregroundStyle(Theme.ink)
                }
            }
        }
    }

    /// The plan Start actually serves: the configured picks with the
    /// recovery preference applied — derived, so it can never drift from
    /// what the picker shows.
    private var configuredPlan: SessionPlan {
        configuration.resolvedPlan
    }
}

private struct TempoExerciseConfigurationRow: View {
    let exercise: Exercise

    var body: some View {
        Card {
            HStack(spacing: 10) {
                Chip(text: exercise.category.rawValue, color: Theme.categoryColor(exercise.category))
                VStack(alignment: .leading, spacing: 2) {
                    Text(exercise.name)
                        .sessionFont(14, weight: .semibold)
                        .foregroundStyle(Theme.ink)
                    Text(exercise.pattern)
                        .sessionFont(11)
                        .foregroundStyle(Theme.dim)
                }
                Spacer()
                Image(systemName: "chevron.right")
                    .sessionFont(11)
                    .foregroundStyle(Theme.faint)
            }
        }
    }
}
