import SwiftUI
import SwiftData
import UIKit

/// A headless, deterministic full-Wall capture — every section (annotation
/// chrome included) rendered to PNG, so cross-screen design consistency can
/// be judged from a handful of artifacts instead of scrolling a live app.
///
/// Triggered by `WALL_CAPTURE=<directory>` (checked once in
/// `DesignWallRootView.onAppear`, after fixtures have had a beat to seed
/// and lay out) — writes into that directory and calls `exit(0)`; this is
/// meant to be driven by `xcrun simctl launch ... WALL_CAPTURE=/tmp/wall`,
/// not used interactively.
///
/// Coordinator refinement (empirically tested): a single 40,000px-tall
/// stitched PNG downsamples ~20x in review and loses all text — so the
/// PRIMARY review unit is now one PNG per section, deterministically named
/// (`01-home-section.png`, `02-session-strength-section.png`, ...), each
/// tiled into `-partN` files if the section itself renders taller than
/// `maxTileHeightPoints`. The single stitched tall PNG is kept too, for
/// the owner's own zoomable Mac viewing, not as the primary review
/// artifact. A reduced-scale contact sheet is also written for a
/// one-glance rhythm check — scoped to one thumbnail per SECTION (not
/// per individual cell inside it): extracting a flat per-cell image list
/// would need `DesignWallRootView` to expose a second, parallel leaf-cell
/// registry alongside `sectionEntries()`, which isn't built yet — noted
/// here rather than silently claiming finer granularity than this
/// produces.
@MainActor
enum WallCaptureCoordinator {
    /// Fixed capture width: one `WallCell` (393pt) plus its section
    /// padding — forces `WallSection`'s adaptive `LazyVGrid` to a single
    /// column, so a capture always reads as one deterministic iPhone-width
    /// column regardless of the window/simulator size the Wall actually
    /// ran at.
    private static let captureWidth: CGFloat = 433
    private static let scale: CGFloat = 2
    /// A section render taller than this (in points; ×`scale` for actual
    /// pixels) is split into multiple `-partN` PNGs instead of one huge
    /// file — matches the coordinator's ~4000px-tall review-unit cap at
    /// `scale == 2`.
    private static let maxTileHeightPoints: CGFloat = 2000
    private static let contactSheetColumns = 4
    private static let contactSheetThumbWidth: CGFloat = 220

    static func capture(_ entries: [WallSectionEntry], toDirectory directoryPath: String, modelContainer: ModelContainer) {
        let fileManager = FileManager.default
        try? fileManager.createDirectory(atPath: directoryPath, withIntermediateDirectories: true)

        var stitchedViews: [AnyView] = []
        var thumbnails: [UIImage] = []
        for (index, entry) in entries.enumerated() {
            let baseName = String(format: "%02d-%@", index + 1, entry.id)
            let sectioned = sectionCaptureView(for: entry)
            if let image = render(sectioned, width: captureWidth, modelContainer: modelContainer) {
                writeTiled(image, baseName: baseName, directoryPath: directoryPath)
                if let thumb = render(sectioned, width: contactSheetThumbWidth, modelContainer: modelContainer) {
                    thumbnails.append(thumb)
                }
            }
            stitchedViews.append(AnyView(sectioned))
        }

        let stitched = VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(stitchedViews.enumerated()), id: \.offset) { _, view in
                view
            }
        }
        .frame(width: captureWidth, alignment: .leading)
        .background(Theme.frame)

        if let stitchedImage = render(stitched, width: captureWidth, modelContainer: modelContainer) {
            write(stitchedImage, to: (directoryPath as NSString).appendingPathComponent("wall-full-stitched.png"))
        }

        if let contactSheet = makeContactSheet(thumbnails) {
            write(contactSheet, to: (directoryPath as NSString).appendingPathComponent("contact-sheet.png"))
        }

        // A manifest is cheap insurance against a silently-truncated
        // capture (e.g. one section's fixture threw mid-layout) — the
        // count here should always match the Wall's own section list.
        let manifest = entries.enumerated().map { "\(String(format: "%02d", $0.offset + 1))-\($0.element.id)" }.joined(separator: "\n")
        try? manifest.write(toFile: (directoryPath as NSString).appendingPathComponent("manifest.txt"), atomically: true, encoding: .utf8)
    }

    private static func sectionCaptureView(for entry: WallSectionEntry) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            // Entries built via `wallSection(...)` (`includesOwnHeaderChrome
            // == true`) already draw this exact title/subtitle inside
            // `WallSection` itself — drawing it again here produces a
            // flat header from this VStack stacked on top of an indented
            // duplicate from `WallSection`'s own padding. Only entries
            // with bare content (`ruleEntry`,
            // the tempo bench) need this VStack to supply the header at
            // all.
            if !entry.includesOwnHeaderChrome {
                Text(entry.title.uppercased())
                    .font(.system(size: 12, weight: .bold))
                    .tracking(1.0)
                    .foregroundStyle(Theme.ink)
                Text(entry.subtitle)
                    .font(.system(size: 10))
                    .foregroundStyle(Theme.dim)
            }
            entry.content
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
        .background(Theme.frame)
    }

    /// SwiftUI's `ImageRenderer` alone rendered `NavigationStack`-wrapped
    /// production screens as the SF Symbols "unsupported view" glyph (a
    /// yellow circle-slash) instead of real content — a known
    /// `ImageRenderer` limitation for view trees that expect a real
    /// window/hosting environment. Re-deriving a second `ImageRenderer`
    /// from the same `View` value doesn't help (it builds its own
    /// rendering tree regardless of what's hosted elsewhere) — the fix
    /// that actually works is bypassing `ImageRenderer` entirely for this
    /// path: host the content in a real, layout-complete `UIWindow` via
    /// `UIHostingController`, then snapshot the materialized `UIView`
    /// with `UIGraphicsImageRenderer` + `drawHierarchy(in:afterScreenUpdates:)`
    /// — the same technique UIKit view snapshotting has always used, and
    /// unaffected by whatever `ImageRenderer`'s SwiftUI-tree quirk is.
    private static func render<V: View>(_ view: V, width: CGFloat, modelContainer: ModelContainer) -> UIImage? {
        // The offscreen `UIHostingController` below has no path back to
        // the app's real `.modelContainer(_:)` environment value (that's
        // only threaded through `WindowGroup`'s own view hierarchy) —
        // every `@Query`-backed cell rendered "No workouts logged yet."/
        // "No entries yet" instead of the seeded fixture data the first
        // time this ran. Re-attaching the SAME container explicitly here
        // is what makes the capture show the real seeded state.
        let hostingController = UIHostingController(rootView: view.frame(width: width, alignment: .leading).modelContainer(modelContainer).preferredColorScheme(.dark))
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: width, height: 100))
        window.rootViewController = hostingController
        window.isHidden = false
        window.layoutIfNeeded()

        let fittingHeight = hostingController.sizeThatFits(in: CGSize(width: width, height: .greatestFiniteMagnitude)).height
        let height = max(fittingHeight, 1)
        hostingController.view.frame = CGRect(x: 0, y: 0, width: width, height: height)
        window.frame = CGRect(x: 0, y: 0, width: width, height: height)
        window.layoutIfNeeded()

        let format = UIGraphicsImageRendererFormat()
        format.scale = scale
        format.opaque = true
        let uiRenderer = UIGraphicsImageRenderer(size: CGSize(width: width, height: height), format: format)
        let image = uiRenderer.image { _ in
            hostingController.view.drawHierarchy(in: CGRect(x: 0, y: 0, width: width, height: height), afterScreenUpdates: true)
        }
        window.rootViewController = nil
        return image
    }

    /// Writes `image` as one PNG if it's within `maxTileHeightPoints`
    /// (at `scale`), otherwise crops it (via `CGImage`, on the already-
    /// rendered bitmap — no re-render needed) into consecutive
    /// `-part1`/`-part2`/... PNGs top to bottom.
    private static func writeTiled(_ image: UIImage, baseName: String, directoryPath: String) {
        let maxTileHeightPixels = maxTileHeightPoints * scale
        guard let cgImage = image.cgImage else { return }
        let totalHeight = CGFloat(cgImage.height)
        guard totalHeight > maxTileHeightPixels else {
            write(image, to: (directoryPath as NSString).appendingPathComponent("\(baseName).png"))
            return
        }

        let tileCount = Int((totalHeight / maxTileHeightPixels).rounded(.up))
        let width = cgImage.width
        for tileIndex in 0..<tileCount {
            let yOrigin = CGFloat(tileIndex) * maxTileHeightPixels
            let tileHeight = min(maxTileHeightPixels, totalHeight - yOrigin)
            let cropRect = CGRect(x: 0, y: yOrigin, width: CGFloat(width), height: tileHeight)
            guard let tileCGImage = cgImage.cropping(to: cropRect) else { continue }
            let tileImage = UIImage(cgImage: tileCGImage, scale: image.scale, orientation: .up)
            let filename = "\(baseName)-part\(tileIndex + 1).png"
            write(tileImage, to: (directoryPath as NSString).appendingPathComponent(filename))
        }
    }

    /// Every cell in the contact sheet's grid — fixed regardless of a
    /// section's actual content height (a short header vs. a multi-round
    /// strength rail can differ by 10x). A tall section overflows this box;
    /// `makeContactSheet` aspect-fits it down (never up) instead of ever
    /// growing the grid to accommodate it.
    private static let contactSheetCellHeight: CGFloat = 300

    /// A reduced-scale grid of every section's thumbnail — a one-glance
    /// rhythm check across the whole Wall, not a substitute for the
    /// per-section files above (which are the actual review unit).
    ///
    /// The bug this replaced: `thumbnails` are full-height renders at a
    /// reduced WIDTH only — each section's natural height (a few hundred
    /// points for a short one, several thousand for a long rail) passes
    /// straight through unconstrained. Sizing grid rows/cells off those
    /// raw heights (whether one global max or a per-row max) makes the
    /// canvas as tall as whatever the tallest section anywhere happens to
    /// be, stranding every shorter thumbnail at the top of a mostly-black
    /// cell — exactly the "clusters at the top" symptom. A real contact
    /// sheet needs a FIXED cell size with each thumbnail aspect-fit
    /// (scaled down, never up) into it, so the canvas height is always
    /// `rows * contactSheetCellHeight`, independent of content height.
    private static func makeContactSheet(_ thumbnails: [UIImage]) -> UIImage? {
        guard !thumbnails.isEmpty else { return nil }
        let columns = contactSheetColumns
        let rows = Int((Double(thumbnails.count) / Double(columns)).rounded(.up))
        let cellWidth = contactSheetThumbWidth
        let cellHeight = contactSheetCellHeight
        let padding: CGFloat = 8

        let sheetSize = CGSize(
            width: CGFloat(columns) * cellWidth + CGFloat(columns + 1) * padding,
            height: CGFloat(rows) * cellHeight + CGFloat(rows + 1) * padding
        )
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1 // thumbnails are already rendered at `scale`
        let renderer = UIGraphicsImageRenderer(size: sheetSize, format: format)
        return renderer.image { context in
            UIColor.black.setFill()
            context.fill(CGRect(origin: .zero, size: sheetSize))
            for (index, thumbnail) in thumbnails.enumerated() {
                let column = index % columns
                let row = index / columns
                let cellOrigin = CGPoint(
                    x: padding + CGFloat(column) * (cellWidth + padding),
                    y: padding + CGFloat(row) * (cellHeight + padding)
                )
                // Aspect-fit, never up — a section shorter than the cell
                // draws at its natural size (top-left in the cell); a
                // section taller than the cell shrinks to fit.
                let fitScale = min(1, cellWidth / thumbnail.size.width, cellHeight / thumbnail.size.height)
                let drawSize = CGSize(width: thumbnail.size.width * fitScale, height: thumbnail.size.height * fitScale)
                thumbnail.draw(in: CGRect(origin: cellOrigin, size: drawSize))
            }
        }
    }

    private static func write(_ image: UIImage, to path: String) {
        guard let data = image.pngData() else { return }
        try? data.write(to: URL(fileURLWithPath: path))
    }
}
