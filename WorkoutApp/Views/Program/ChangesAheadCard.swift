import SwiftUI
import WorkoutCore
import WorkoutFlow

/// Concept C's "Changes ahead" — `07-program-tab.html` rev 4's CHOSEN
/// note, slimmed scope: rows stay one-liners, the card never grows. A
/// rotation row navigates to the existing `WorkoutDetailView` resolved
/// for the new wave's first day (no rotation detail/diff screen — owner
/// decision); deload/test rows navigate nowhere, their sub-line is the
/// whole story. Stall visibility moved to Progress (the pattern row's
/// "stalled ×N" marker); the manual early-rotate action lives in the
/// session row's swap menu now, not here.
struct ChangesAheadCard: View {
    let position: ProgramClock.Position
    let programStore: ProgramProgressStore
    var referenceDate: Date = .now
    var overrideStore: WorkoutOccurrenceOverrideStore = .shared

    @Environment(\.navigate) private var navigate

    private var events: [ProgramTimelineEvent] {
        ProgramEventsTimeline.upcomingEvents(
            from: referenceDate,
            anchorDate: ProgramLibrary.anchorDate(store: programStore),
            structure: ProgramLibrary.periodization(store: programStore),
            horizonWeeks: 16,
            rotationOffsets: programStore.rotationOffsets
        )
    }

    var body: some View {
        Card(.tile) {
            SectionLabel(text: "Changes ahead")
            if events.isEmpty {
                Text("Nothing scheduled in the next few months.")
                    .font(.caption)
                    .foregroundStyle(Theme.dim)
            } else {
                ForEach(Array(events.enumerated()), id: \.element.id) { index, event in
                    eventRow(event)
                    if index < events.count - 1 {
                        Divider().background(Theme.edge)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func eventRow(_ event: ProgramTimelineEvent) -> some View {
        switch event.kind {
        case .rotation:
            Button {
                navigate(.upcomingWorkoutDay(date: event.date))
            } label: {
                rowContent(event, showsChevron: true)
            }
            .buttonStyle(.plain)
        case .deload, .testWeek:
            rowContent(event, showsChevron: false)
        }
    }

    private func rowContent(_ event: ProgramTimelineEvent, showsChevron: Bool) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Text(event.date.formatted(.dateTime.month(.abbreviated).day()))
                .sessionMono(11)
                .foregroundStyle(Theme.faint)
                .frame(width: 46, alignment: .leading)
                .padding(.top, 2)
            VStack(alignment: .leading, spacing: 1) {
                Text(title(for: event)).sessionFont(13, weight: .semibold).foregroundStyle(Theme.ink)
                if let subtitle = subtitle(for: event) {
                    Text(subtitle)
                        .sessionFont(10)
                        .foregroundStyle(Theme.faint)
                        .lineLimit(2)
                }
            }
            Spacer()
            if overrideStore.occurrence(for: event.date) != nil {
                Image(systemName: "slider.horizontal.3")
                    .sessionFont(10)
                    .foregroundStyle(Theme.dim)
            }
            Chip(text: tagText(for: event), color: tagColor(for: event))
            if showsChevron {
                Image(systemName: "chevron.right").sessionFont(10).foregroundStyle(Theme.faint)
            }
        }
        .padding(.vertical, 8)
        .contentShape(Rectangle())
    }

    /// Plain-words copy, per `09-program-children.html` rev 2's note:
    /// "New exercises" not "Wave rotation," "Swap Early"-style language
    /// stays out of Program entirely now — the jargon lives in the
    /// engine, not the UI.
    private func title(for event: ProgramTimelineEvent) -> String {
        switch event.kind {
        case .deload: "Mobility deload week"
        case .rotation: "New exercises — Wave \(waveNumber(for: event))"
        case .testWeek: "Test week"
        }
    }

    private func waveNumber(for event: ProgramTimelineEvent) -> Int {
        ProgramLibrary.clock(store: programStore).position(on: event.date).wave
    }

    /// The one line each event is allowed — never grows past this even
    /// when tapped (the rotation event has no expand state left at all;
    /// tapping navigates straight to the resolved workout).
    private func subtitle(for event: ProgramTimelineEvent) -> String? {
        switch event.kind {
        case .deload:
            return "exercises drop to 2 rounds for one week"
        case .rotation(let diffs):
            let changedCount = diffs.filter(\.changes).count
            guard changedCount > 0 else { return nil }
            return "\(changedCount) slot\(changedCount == 1 ? "" : "s") rotate · tap to see the new lineup"
        case .testWeek:
            return "measure everything · then the next macrocycle"
        }
    }

    private func tagText(for event: ProgramTimelineEvent) -> String {
        switch event.kind {
        case .deload: "deload"
        case .rotation: "rotate"
        case .testWeek: "test"
        }
    }

    private func tagColor(for event: ProgramTimelineEvent) -> Color {
        switch event.kind {
        case .deload: Theme.mobility
        case .rotation: Theme.strength
        case .testWeek: Theme.matched
        }
    }
}
