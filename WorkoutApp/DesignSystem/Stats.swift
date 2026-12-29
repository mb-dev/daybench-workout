import SwiftUI

/// A boxed mini stat — uppercase label over a bold monospaced value,
/// optional trend arrow tinting the value.
struct StatTile: View {
    let label: String
    let value: String
    let trend: Double?

    private var valueColor: Color {
        guard let trend else { return Theme.ink }
        return trend > 0 ? Theme.beat : (trend < 0 ? Theme.matched : Theme.ink)
    }

    var body: some View {
        VStack(spacing: 1) {
            Text(label.uppercased())
                .sessionFont(11, weight: .semibold)
                .tracking(0.4)
                .foregroundStyle(Theme.faint)
            HStack(spacing: 2) {
                Text(value)
                    .sessionMono(14, weight: .bold)
                    .foregroundStyle(valueColor)
                    .lineLimit(1)
                    .minimumScaleFactor(0.55)
                if let trend, trend != 0 {
                    Text(trend > 0 ? "▲" : "▼")
                        .sessionFont(11, weight: .bold)
                        .foregroundStyle(valueColor)
                }
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 6)
        .background(Theme.bg)
        .overlay { RoundedRectangle(cornerRadius: 10).stroke(Theme.edge, lineWidth: 1) }
        .clipShape(RoundedRectangle(cornerRadius: 10))
    }
}

struct StatTileRow: View {
    let minis: [(label: String, value: String, trend: Double?)]

    var body: some View {
        AdaptiveRow(spacing: 6) {
            ForEach(Array(minis.enumerated()), id: \.offset) { _, mini in
                StatTile(label: mini.label, value: mini.value, trend: mini.trend)
            }
        }
        .padding(.top, 2)
    }
}

/// A card's big number + unit + optional delta line.
struct HeadlineRow: View {
    let value: String
    let unit: String
    let delta: Double?
    let deltaSuffix: String?

    private var deltaColor: Color {
        guard let delta else { return Theme.dim }
        return delta > 0 ? Theme.beat : (delta < 0 ? Theme.matched : Theme.dim)
    }

    private var deltaText: String? {
        guard let delta else { return nil }
        let arrow = delta > 0 ? "▲" : (delta < 0 ? "▼" : "•")
        let sign = delta > 0 ? "+" : ""
        let number = "\(sign)\(delta.formatted(.number.precision(.fractionLength(0...1))))"
        return "\(arrow) \(number)\(deltaSuffix.map { " \($0)" } ?? "")"
    }

    var body: some View {
        HStack(alignment: .lastTextBaseline) {
            // `Text` concatenation (`+`) requires both operands to stay
            // `Text` — call `Theme.scaledFont` directly (same Dynamic
            // Type scaling, preserves the concrete `Text` type).
            (Text(value).font(Theme.scaledFont(size: 26, weight: .bold, design: .monospaced, relativeTo: Theme.relativeStyle(forSize: 26)))
                + Text(" \(unit)").font(Theme.scaledFont(size: 12, relativeTo: Theme.relativeStyle(forSize: 12))).foregroundStyle(Theme.dim))
                .foregroundStyle(Theme.ink)
            Spacer()
            if let deltaText {
                Text(deltaText)
                    .sessionMono(13, weight: .bold)
                    .foregroundStyle(deltaColor)
            }
        }
    }
}

/// A minimal inline trend line — no axes, just shape.
struct Sparkline: View {
    let values: [Double]
    var tint: Color = Theme.ink

    var body: some View {
        GeometryReader { geo in
            if values.count > 1, let min = values.min(), let max = values.max() {
                let range = max - min
                Path { path in
                    for (index, value) in values.enumerated() {
                        let x = geo.size.width * CGFloat(index) / CGFloat(values.count - 1)
                        let normalized = range > 0 ? (value - min) / range : 0.5
                        let y = geo.size.height * (1 - normalized)
                        if index == 0 {
                            path.move(to: CGPoint(x: x, y: y))
                        } else {
                            path.addLine(to: CGPoint(x: x, y: y))
                        }
                    }
                }
                .stroke(tint, style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
            }
        }
        .frame(height: 34)
        .padding(.top, 4)
    }
}
