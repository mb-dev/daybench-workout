import SwiftUI
import SwiftData
import WorkoutCore
import WorkoutFlow

/// The Position card's drill-in — `09-program-children.html` rev 2, F1:
/// the 12 weeks as a week-by-week list with real dates and per-week
/// badges, grouped under each wave's own header line (its lineup, and
/// done/now/next status), grouped by concrete calendar dates rather than
/// abstract wave numbers. Macrocycle 2's content is deliberately never
/// precomputed — the note card names the date and stops there.
struct WaveTimelineDetailView: View {
    private var structure: PeriodizationStructure { ProgramLibrary.periodization() }
    let programStore: ProgramProgressStore
    @Query(sort: \WorkoutSession.date, order: .reverse) private var workoutSessions: [WorkoutSession]

    private var position: ProgramClock.Position { ProgramLibrary.clock(store: programStore).position(on: .now) }

    private var macrocycleStartDate: Date {
        Calendar.mondayFirst.date(byAdding: .day, value: -(position.weekInCycle - 1) * 7, to: Date.now.mondayWeekStart()) ?? .now
    }

    private enum WeekBadge { case done, you, deload, test, rotation, none }

    private struct WeekRow: Identifiable {
        var id: Int
        var weekInCycle: Int
        var startDate: Date
        var endDate: Date
        var note: String?
        var badge: WeekBadge
        var isPast: Bool
        var isNow: Bool
    }

    private struct WaveGroup: Identifiable {
        var id: Int
        var wave: Int
        var status: String
        var lineupVerb: String
        var lineup: String
        var weeks: [WeekRow]
    }

    private var waveGroups: [WaveGroup] {
        (1...structure.wavesPerCycle).map { wave in
            let absoluteWave = (position.macrocycle - 1) * structure.wavesPerCycle + (wave - 1)
            let syntheticPosition = ProgramClock.Position(
                macrocycle: position.macrocycle, wave: wave, weekInWave: 1,
                weekInCycle: (wave - 1) * structure.weeksPerWave + 1,
                absoluteWave: absoluteWave, isTestWeek: false, isMobilityDeloadWeek: false
            )
            let timelines = RotationTimeline.trackedTimelines(at: syntheticPosition, rotationOffsets: programStore.rotationOffsets)
            let mainLifts = ["mon-a1", "fri-a1", "wed-a1"].compactMap { id in
                timelines.first { $0.timeline.rotationID == id }?.timeline.currentName
            }

            let status: String
            let lineupVerb: String
            if wave < position.wave {
                status = "done"
                lineupVerb = "lifted"
            } else if wave == position.wave {
                status = "now"
                lineupVerb = "lifting"
            } else if wave == position.wave + 1 {
                status = "next"
                lineupVerb = "will lift"
            } else {
                status = "next"
                lineupVerb = "back to"
            }

            let weeks = (1...structure.weeksPerWave).map { weekInWave -> WeekRow in
                let weekInCycle = (wave - 1) * structure.weeksPerWave + weekInWave
                let weekStart = Calendar.mondayFirst.date(byAdding: .day, value: (weekInCycle - 1) * 7, to: macrocycleStartDate) ?? macrocycleStartDate
                let weekEnd = Calendar.mondayFirst.date(byAdding: .day, value: 6, to: weekStart) ?? weekStart
                let isTestWeek = structure.testWeeks.contains(weekInCycle)
                let isDeloadWeek = structure.deloadWeeks.contains(weekInCycle) && !isTestWeek
                let isRotationWeek = weekInWave == 1 && wave > 1 && weekInCycle >= position.weekInCycle
                let isNow = weekInCycle == position.weekInCycle
                let isPast = weekInCycle < position.weekInCycle

                let badge: WeekBadge
                let note: String?
                if isNow {
                    badge = .you
                    note = noteForCurrentWeek()
                } else if isTestWeek {
                    badge = .test
                    note = "chin/dip singles · rep maxes · 5 benchmarks"
                } else if isDeloadWeek {
                    badge = .deload
                    note = "mobility exercises drop to 2 rounds; everything else normal"
                } else if isRotationWeek {
                    badge = .rotation
                    note = "new exercises start this Monday"
                } else if isPast {
                    badge = .done
                    note = nil
                } else {
                    badge = .none
                    note = nil
                }

                return WeekRow(
                    id: weekInCycle, weekInCycle: weekInCycle, startDate: weekStart, endDate: weekEnd,
                    note: note, badge: badge, isPast: isPast, isNow: isNow
                )
            }

            return WaveGroup(id: wave, wave: wave, status: status, lineupVerb: lineupVerb, lineup: mainLifts.joined(separator: " · "), weeks: weeks)
        }
    }

    private func noteForCurrentWeek() -> String {
        let doneCount = TrainingLog(sessions: workoutSessions).trainedDayCount(inWeekOf: .now)
        return "\(doneCount) of 7 done so far this week"
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                ScreenHeader(title: "Macrocycle \(position.macrocycle)")
                ForEach(waveGroups) { group in
                    waveSection(group)
                }
                Card(.tile) {
                    SectionLabel(text: "Macrocycle \(position.macrocycle + 1) · begins \(nextMacrocycleStart.formatted(.dateTime.month(.abbreviated).day().year()))")
                    Text("Same wave grammar; variant pools continue rotating — preview resolves once this macrocycle's test results are in.")
                        .sessionFont(12)
                        .foregroundStyle(Theme.dim)
                }
            }
            .padding()
        }
        .background(Theme.bg)
        .preferredColorScheme(.dark)
        .navigationTitle("")
    }

    private var nextMacrocycleStart: Date {
        Calendar.mondayFirst.date(byAdding: .day, value: structure.weeksPerCycle * 7, to: macrocycleStartDate) ?? .now
    }

    /// Glyph sweep the "done" checkmark composes as an SF
    /// Symbol glued onto the Text via `Text(Image(systemName:))`
    /// concatenation, rather than a raw ✓ character — same single-`Text`
    /// tracking/tinting as the rest of this label.
    private func waveTitle(_ group: WaveGroup) -> Text {
        let base = Text("Wave \(group.wave)")
        switch group.status {
        case "done": return base + Text(" ") + Text(Image(systemName: "checkmark"))
        case "now": return base + Text(" · now")
        default: return base
        }
    }

    private func waveSection(_ group: WaveGroup) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .firstTextBaseline) {
                waveTitle(group)
                    .sessionFont(11, weight: .heavy)
                    .tracking(0.5)
                    .foregroundStyle(group.status == "done" ? Theme.beat : (group.status == "now" ? Theme.ink : Theme.dim))
                Spacer()
                if !group.lineup.isEmpty {
                    Text("\(group.lineupVerb): \(group.lineup)")
                        .sessionFont(10)
                        .foregroundStyle(Theme.faint)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
            }
            ForEach(group.weeks) { week in
                weekRow(week)
            }
        }
    }

    private func weekRow(_ week: WeekRow) -> some View {
        HStack(spacing: 10) {
            Text("wk \(week.weekInCycle)")
                .sessionMono(11)
                .foregroundStyle(week.isNow ? Theme.ink : Theme.faint)
                .frame(width: 42, alignment: .leading)
            VStack(alignment: .leading, spacing: 1) {
                Text("\(week.startDate.formatted(.dateTime.month(.abbreviated).day())) – \(week.endDate.formatted(.dateTime.month(.abbreviated).day()))")
                    .sessionFont(13)
                    .foregroundStyle(Theme.ink)
                if let note = week.note {
                    Text(note).sessionFont(10).foregroundStyle(Theme.faint)
                }
            }
            Spacer()
            badgeView(week.badge)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(week.isNow ? Theme.cardHi : Theme.card)
        .overlay { RoundedRectangle(cornerRadius: 10).stroke(week.isNow ? Theme.ink : Theme.edge, lineWidth: 1) }
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .opacity(week.isPast ? 0.5 : 1)
    }

    @ViewBuilder
    private func badgeView(_ badge: WeekBadge) -> some View {
        switch badge {
        case .done: Chip(text: "done", color: Theme.beat)
        case .you: Chip(text: "you are here", color: Theme.ink)
        case .deload: Chip(text: "deload", color: Theme.mobility)
        case .test: Chip(text: "test week", color: Theme.matched)
        case .rotation: Chip(text: "rotation", color: Theme.strength)
        case .none: EmptyView()
        }
    }
}
