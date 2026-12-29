import SwiftUI
import UIKit
import XCTest
@testable import WorkoutApp

/// Text in every color the app writes with stays readable on every surface
/// it is written on (docs/design-decisions.md, "Color").
final class ContrastTests: XCTestCase {
    private let surfaces: [(String, Color)] = [("bg", Theme.bg), ("card", Theme.card), ("cardHi", Theme.cardHi)]

    func testTextColorsReachFourAndAHalfToOneOnEverySurface() {
        let text: [(String, Color)] = [
            ("ink", Theme.ink), ("dim", Theme.dim), ("faint", Theme.faint),
            ("strength", Theme.strength), ("cardio", Theme.cardio), ("mobility", Theme.mobility),
            ("beat", Theme.beat), ("matched", Theme.matched), ("missed", Theme.missed),
        ]
        for (name, color) in text {
            for (surface, background) in surfaces {
                XCTAssertGreaterThanOrEqual(contrast(color, background), 4.5, "\(name) on \(surface)")
            }
        }
    }

    /// Badges and filled buttons write dark on the color.
    func testDarkGlyphsReadOnFilledColors() {
        for (name, color) in [
            ("ink", Theme.ink), ("strength", Theme.strength), ("cardio", Theme.cardio), ("mobility", Theme.mobility),
        ] {
            XCTAssertGreaterThanOrEqual(contrast(Theme.frame, color), 4.5, name)
        }
    }

    func testButtonOutlineIsVisibleOnThePageAndOnCards() {
        XCTAssertGreaterThanOrEqual(contrast(Theme.outline, Theme.bg), 3)
        XCTAssertGreaterThanOrEqual(contrast(Theme.outline, Theme.card), 3)
    }

    private func contrast(_ first: Color, _ second: Color) -> Double {
        let (a, b) = (luminance(first), luminance(second))
        return (max(a, b) + 0.05) / (min(a, b) + 0.05)
    }

    private func luminance(_ color: Color) -> Double {
        var (r, g, b, a) = (CGFloat(0), CGFloat(0), CGFloat(0), CGFloat(0))
        UIColor(color).getRed(&r, green: &g, blue: &b, alpha: &a)
        func linear(_ value: CGFloat) -> Double {
            value <= 0.03928 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linear(r) + 0.7152 * linear(g) + 0.0722 * linear(b)
    }
}
