import SwiftUI
import WorkoutCore
import WorkoutFlow

/// The athlete's own next target for one lift, judged against logged sets.
/// The number is typed in by the athlete; the card only links out to a
/// standards site for looking a level up, and stores nothing from it.
struct ExerciseGoalCard: View {
    let exercise: Exercise
    let loggedSets: [LoggedSet]
    var store: ExerciseGoalStore = .shared
    @State private var isEditing = false

    private var effortLabel: String { exercise.effortUnit.displaySuffix }

    var body: some View {
        let goal = store.goal(for: exercise.id)
        Card(.tile) {
            HStack(alignment: .top) {
                CardHeader(
                    title: "Goal",
                    subtitle: goal == nil ? "Your next target for this lift" : nil
                )
                Spacer()
                Button(goal == nil ? "Set goal" : "Edit") { isEditing = true }
                    .sessionFont(12, weight: .bold)
                    .foregroundStyle(Theme.ink)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 4)
                    .overlay { Capsule().stroke(Theme.edge, lineWidth: 1) }
                    .accessibilityIdentifier("exercise-goal-edit")
            }
            if let goal {
                ExerciseGoalSummary(
                    goal: goal,
                    status: goal.status(attempts: goal.attempts(from: loggedSets), effortLabel: effortLabel),
                    effortLabel: effortLabel
                )
            }
            StrengthStandardsLinkRow(exerciseID: exercise.id)
        }
        .sheet(isPresented: $isEditing) {
            ExerciseGoalEditor(exercise: exercise, existing: goal) { saved in
                if let saved { store.save(saved) } else { store.remove(exerciseID: exercise.id) }
            }
            .presentationDragIndicator(.visible)
        }
    }
}

/// The goal and where the athlete stands. Takes values only, so it renders
/// the same in the app, on the Wall and in tests.
struct ExerciseGoalSummary: View {
    let goal: ExerciseGoal
    let status: ExerciseGoalStatus
    let effortLabel: String

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let level = goal.level, !level.isEmpty {
                Chip(text: level, color: status.isReached ? Theme.beat : Theme.dim)
            }
            Text(goal.targetText(effortLabel: effortLabel))
                .sessionMono(22, weight: .bold)
                .foregroundStyle(Theme.ink)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
            if let fraction = status.fraction, !status.isReached {
                // Drawn, not the system control: it has to look the same
                // on the Wall and in rendered snapshots.
                GeometryReader { proxy in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Theme.edge)
                        Capsule().fill(Theme.matched)
                            .frame(width: proxy.size.width * min(max(fraction, 0), 1))
                    }
                }
                .frame(height: 5)
                .accessibilityLabel("\(Int((fraction * 100).rounded())) percent of the goal")
            }
            if let reachedOn = status.reachedOn {
                Label("Reached \(reachedOn.formatted(date: .abbreviated, time: .omitted))", systemImage: "checkmark.circle.fill")
                    .sessionFont(12, weight: .semibold)
                    .foregroundStyle(Theme.beat)
            } else {
                Text(status.detail)
                    .sessionFont(12)
                    .foregroundStyle(Theme.dim)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

/// Opens the lift's page on the standards site in the browser.
struct StrengthStandardsLinkRow: View {
    let exerciseID: String

    var body: some View {
        Link(destination: StrengthStandardsLink.url(exerciseID: exerciseID)) {
            HStack(spacing: 6) {
                Text(
                    StrengthStandardsLink.hasExercisePage(exerciseID)
                        ? "Look up your level on \(StrengthStandardsLink.siteName)"
                        : "Browse standards on \(StrengthStandardsLink.siteName)"
                )
                Image(systemName: "arrow.up.right")
            }
            .sessionFont(12, weight: .semibold)
            .foregroundStyle(Theme.dim)
        }
        .accessibilityIdentifier("exercise-goal-standards-link")
    }
}

private struct ExerciseGoalEditor: View {
    private enum BodyweightMode: String, CaseIterable, Identifiable {
        case assisted = "Assisted"
        case bodyweight = "Bodyweight"
        case added = "Added weight"
        var id: String { rawValue }
    }

    let exercise: Exercise
    let existing: ExerciseGoal?
    /// The goal to keep, or `nil` to remove it.
    let onFinish: (ExerciseGoal?) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var level: String
    @State private var loadText: String
    @State private var effortText: String
    @State private var mode: BodyweightMode
    private let kind: ExerciseGoal.Kind
    private let unit: WeightUnit

    init(exercise: Exercise, existing: ExerciseGoal?, onFinish: @escaping (ExerciseGoal?) -> Void) {
        self.exercise = exercise
        self.existing = existing
        self.onFinish = onFinish
        let kind = ExerciseGoal.Kind(exercise: exercise)
        self.kind = kind
        self.unit = existing?.unit ?? .current
        _level = State(initialValue: existing?.level ?? "")
        _effortText = State(initialValue: existing.map { "\($0.effort)" } ?? "")
        let load = existing?.load ?? 0
        _loadText = State(initialValue: load == 0 ? "" : Format.compact(abs(load)))
        _mode = State(initialValue: load < 0 ? .assisted : (load > 0 ? .added : .bodyweight))
    }

    private var effortLabel: String { exercise.effortUnit.displaySuffix }

    private var effortFieldTitle: String {
        switch exercise.effortUnit {
        case .reps: "Reps"
        case .seconds: "Seconds"
        case .meters: "Meters"
        }
    }

    private var enteredLoad: Double? {
        let trimmed = loadText.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".")
        if trimmed.isEmpty { return kind == .load ? nil : 0 }
        return Double(trimmed).flatMap { $0 >= 0 ? $0 : nil }
    }

    private var draft: ExerciseGoal? {
        guard let effort = Int(effortText.trimmingCharacters(in: .whitespaces)), effort > 0 else { return nil }
        let load: Double
        switch kind {
        case .effort:
            load = 0
        case .load:
            guard let entered = enteredLoad else { return nil }
            load = entered
        case .bodyweight:
            switch mode {
            case .bodyweight:
                load = 0
            case .assisted:
                guard let entered = enteredLoad, entered > 0 else { return nil }
                load = -entered
            case .added:
                guard let entered = enteredLoad, entered > 0 else { return nil }
                load = entered
            }
        }
        let name = level.trimmingCharacters(in: .whitespaces)
        return ExerciseGoal(
            exerciseID: exercise.id,
            kind: kind,
            load: load,
            unit: unit,
            effort: effort,
            level: name.isEmpty ? nil : name,
            setAt: existing?.setAt ?? .now
        )
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    StrengthStandardsLinkRow(exerciseID: exercise.id)
                } footer: {
                    Text("Find the level you want next, then enter its numbers here.")
                }
                Section("Target") {
                    if kind == .bodyweight {
                        Picker("Load", selection: $mode) {
                            ForEach(BodyweightMode.allCases) { Text($0.rawValue).tag($0) }
                        }
                        .pickerStyle(.segmented)
                    }
                    if kind == .load || (kind == .bodyweight && mode != .bodyweight) {
                        LabeledContent(kind == .load ? "Weight (\(unit.label))" : "\(mode.rawValue) (\(unit.label))") {
                            TextField("0", text: $loadText)
                                .keyboardType(.decimalPad)
                                .multilineTextAlignment(.trailing)
                                .accessibilityIdentifier("exercise-goal-load")
                        }
                    }
                    LabeledContent(effortFieldTitle) {
                        TextField("0", text: $effortText)
                            .keyboardType(.numberPad)
                            .multilineTextAlignment(.trailing)
                            .accessibilityIdentifier("exercise-goal-effort")
                    }
                    if exercise.equipment.contains(.dumbbell) {
                        Text("Dumbbell weight is one dumbbell.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                Section("Level name (optional)") {
                    TextField("Intermediate", text: $level)
                        .accessibilityIdentifier("exercise-goal-level")
                }
                if existing != nil {
                    Section {
                        Button("Remove goal", role: .destructive) {
                            onFinish(nil)
                            dismiss()
                        }
                    }
                }
            }
            .navigationTitle(exercise.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        if let draft { onFinish(draft) }
                        dismiss()
                    }
                    .disabled(draft == nil)
                    .accessibilityIdentifier("exercise-goal-save")
                }
            }
        }
        .preferredColorScheme(.dark)
    }
}
