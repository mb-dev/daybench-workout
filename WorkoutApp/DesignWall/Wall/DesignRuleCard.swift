import SwiftUI

/// One of the six standing design-rule annotation cards (Entry, Rest,
/// Measurement, Navigation, one-word-per-concept, no-auto-start) placed
/// near the section that demonstrates it. Text is single-sourced from
/// `docs/design-decisions.md`'s "Standing design rules" section — kept
/// here as plain string constants rather than parsed from the markdown at
/// runtime (no markdown parser dependency for six short paragraphs); a
/// change to one must be mirrored in the other by hand, and both a code
/// comment here and one in that file point at each other so an editor
/// sees both.
struct DesignRuleCard: View {
    enum Rule: String, CaseIterable, Identifiable {
        case entry = "Entry rule"
        case rest = "Rest rule"
        case measurement = "Measurement rule"
        case navigation = "Navigation rule"
        case oneWord = "One word per concept"
        case noAutoStart = "No-auto-start"

        var id: String { rawValue }

        /// Verbatim from `docs/design-decisions.md` § Standing design rules.
        var body: String {
            switch self {
            case .entry:
                "Layer 1: the row checkmark opens the editor and requires every displayed numeric field before logging. Layer 2: tap a load/reps pill for inline ±quick-steps sized from the field's own step quantum. Layer 3: long-press/the pencil opens the editor sheet — the only editing surface; rows never reflow."
            case .rest:
                "Nothing the athlete performs auto-starts. Rest is the one exception — it auto-runs (countdown + prescribed stretch + skip), because a strength day's between-round limbering stretch is structurally an exercise activity rendered inline as rest: \"the rest is the mobility work.\""
            case .measurement:
                "No inline measurement entry in regular sessions — on-demand via the pencil sheet only. Test week is the one context that presents it directly. Optional-pass rows render \"optional,\" never \"skipped,\" and are excluded from adherence/skip lists."
            case .navigation:
                "Name-tap on any row → the exercise page, always, one implementation. A tab's landing screen renders headlines/sparklines only — every chart is exactly one tap deep. A rotation/wave-change event never gets its own detail screen — it routes to the existing WorkoutDetailView at the new wave's first affected day."
            case .oneWord:
                "exercise, station, round, rest, block — the same noun means the same thing everywhere. Program-tab copy is plain words; periodization jargon (\"A1 anchor\", \"M4 emphasis\") stays in the engine, never in copy."
            case .noAutoStart:
                "Restated as its own card because it's the rule most tempting to break for \"smoothness\" — every regression to date has come from re-adding an auto-start somewhere (a cooldown, the next station)."
            }
        }
    }

    let rule: Rule

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(rule.rawValue.uppercased())
                .font(.system(size: 10, weight: .bold))
                .tracking(0.8)
                .foregroundStyle(Theme.matched)
            Text(rule.body)
                .font(.system(size: 12))
                .foregroundStyle(Theme.ink)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(12)
        .frame(width: 300, alignment: .topLeading)
        .background(Theme.card)
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(Theme.edge, lineWidth: 1))
        .clipShape(RoundedRectangle(cornerRadius: 12))
    }
}
