import SwiftUI
import WorkoutCore
import WorkoutFlow
#if canImport(UIKit)
import UIKit
#endif

/// The app's one visual language, straight from
/// `design/exploration/01-logbook-rail.html`/`04-station-sheet.html` —
/// every screen renders in this dark palette unconditionally, regardless
/// of system theme. Every color the mockups define as a CSS custom
/// property has a token here with the same name and hex value.
enum Theme {
    static let bg = Color(hex: 0x14_15_18)
    /// The footer bar's background (`.fbar`) — one shade darker than
    /// `bg`, matching the mockup's phone-frame color.
    static let frame = Color(hex: 0x0B_0C_0E)
    static let card = Color(hex: 0x1D_1F_23)
    static let cardHi = Color(hex: 0x25_28_2E)
    /// Lines that only separate: cards, dividers.
    static let edge = Color(hex: 0x2C_2F_35)
    /// The outline of anything that can be tapped, about 3 to 1.
    static let outline = Color(hex: 0x6A_6F_78)
    static let ink = Color(hex: 0xF2_F0_EB)
    static let dim = Color(hex: 0x9B_A0_A8)
    static let faint = Color(hex: 0x8A_8F_98)

    // What kind of exercise it is. Never the hue of a status below, and
    // never a button.
    static let strength = Color(hex: 0xA9_8B_E8)
    static let cardio = Color(hex: 0x5B_93_E8)
    static let mobility = Color(hex: 0x3F_B0_AC)

    // How it went: done or better, matched or needs attention, missed or
    // removes something.

    static let beat = Color(hex: 0x46_C0_7A)
    static let matched = Color(hex: 0xE0_A9_3E)
    static let missed = Color(hex: 0xEA_6A_6A)

    static func categoryColor(_ category: WorkoutCategory) -> Color {
        switch category {
        case .strength: strength
        case .cardio: cardio
        case .mobility: mobility
        }
    }

    /// THE tri-state judgment coloring — every edge bar, outcome dot,
    /// and status label reads this one mapping; `nil` (not yet judged)
    /// renders as no color.
    static func color(for judgment: SlotJudgment?) -> Color {
        switch judgment {
        case .beat: beat
        case .matched: matched
        case .missed: missed
        case nil: .clear
        }
    }

    /// THE heart-rate zone coloring — amber below the prescribed band,
    /// green in it, red above it; plain ink when there's nothing to
    /// judge (no sample, or no prescribed range).
    static func color(forZone zone: HeartRateZoneState?) -> Color {
        switch zone {
        case .below: matched
        case .inZone: beat
        case .above: missed
        case nil: ink
        }
    }

    /// THE plan-vs-done day coloring — shared by the Progress tab's dots
    /// and the home-screen widget, so the two can never disagree about
    /// what a day's state looks like.
    static func color(forDay state: ShowingUpDayState) -> Color {
        switch state {
        case .done: beat
        case .skipped: matched
        case .missed: missed
        case .today: ink
        case .upcoming, .rest: faint
        case .beforeStart: faint.opacity(0.4)
        }
    }
}

private extension Color {
    init(hex: UInt32) {
        self.init(
            red: Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255
        )
    }
}

/// `scaledFont` makes the token system's font sizes grow with the
/// user's Dynamic Type setting: it takes the exact same
/// point size the token spec calls for, but runs it through
/// `UIFontMetrics` for whichever `Font.TextStyle` that size plays (a big
/// numeral reads as `.title`/`.largeTitle`, a label as `.caption`/
/// `.footnote`, body copy as `.body`/`.subheadline`) — so at the system
/// default content size ("Large") the scale factor is exactly 1.0 and
/// every pixel matches the original fixed-size render, while XL/XXXL content
/// sizes actually grow the text instead of clipping it at the original
/// design-mock point size forever.
extension Theme {
    static func scaledFont(
        size: CGFloat,
        weight: Font.Weight = .regular,
        design: Font.Design = .default,
        relativeTo style: Font.TextStyle = .body
    ) -> Font {
        #if canImport(UIKit)
        var uiFont = UIFont.systemFont(ofSize: size, weight: weight.uiFontWeight)
        if design != .default, let descriptor = uiFont.fontDescriptor.withDesign(design.uiFontDesign) {
            uiFont = UIFont(descriptor: descriptor, size: size)
        }
        let scaled = UIFontMetrics(forTextStyle: style.uiTextStyle).scaledFont(for: uiFont)
        return Font(scaled)
        #else
        return .system(size: size, weight: weight, design: design)
        #endif
    }

    /// Maps a raw point size to the `Font.TextStyle` whose Dynamic Type
    /// scaling curve it should ride, so call sites don't each have to
    /// pick one by hand. Boundaries chosen from the token sizes actually
    /// in use across the session surfaces (9pt micro-labels through
    /// 26pt stopwatch numerals).
    static func relativeStyle(forSize size: CGFloat) -> Font.TextStyle {
        switch size {
        case ..<10: .caption2
        case ..<12: .caption
        case ..<14: .footnote
        case ..<16: .subheadline
        case ..<20: .body
        case ..<24: .title3
        case ..<30: .title2
        default: .largeTitle
        }
    }
}

private extension Font.Weight {
    var uiFontWeight: UIFont.Weight {
        switch self {
        case .black: .black
        case .heavy: .heavy
        case .bold: .bold
        case .semibold: .semibold
        case .medium: .medium
        case .regular: .regular
        case .light: .light
        case .thin: .thin
        case .ultraLight: .ultraLight
        default: .regular
        }
    }
}

private extension Font.Design {
    var uiFontDesign: UIFontDescriptor.SystemDesign {
        switch self {
        case .monospaced: .monospaced
        case .rounded: .rounded
        case .serif: .serif
        default: .default
        }
    }
}

private extension Font.TextStyle {
    var uiTextStyle: UIFont.TextStyle {
        switch self {
        case .largeTitle: .largeTitle
        case .title: .title1
        case .title2: .title2
        case .title3: .title3
        case .headline: .headline
        case .subheadline: .subheadline
        case .body: .body
        case .callout: .callout
        case .footnote: .footnote
        case .caption: .caption1
        case .caption2: .caption2
        default: .body
        }
    }
}

/// The mockup's `--mono` stack — `ui-monospace` — for every numeric
/// readout (clock chip, pills, countdowns). Scales with Dynamic Type via
/// `Theme.scaledFont`.
extension View {
    func sessionMono(_ size: CGFloat, weight: Font.Weight = .regular) -> some View {
        font(Theme.scaledFont(size: size, weight: weight, design: .monospaced, relativeTo: Theme.relativeStyle(forSize: size)))
    }

    /// The sized, non-monospaced counterpart — every label/title token
    /// call site that used to write `.font(.system(size:weight:))`
    /// directly now goes through this so it scales the same way.
    func sessionFont(_ size: CGFloat, weight: Font.Weight = .regular) -> some View {
        font(Theme.scaledFont(size: size, weight: weight, relativeTo: Theme.relativeStyle(forSize: size)))
    }
}
