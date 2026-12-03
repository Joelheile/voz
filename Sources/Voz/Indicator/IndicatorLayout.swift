import CoreGraphics

struct ScreenMetrics: Equatable, Sendable {
    let frame: CGRect
    let notchSize: CGSize?
    let visibleMinY: CGFloat

    init(
        frame: CGRect,
        safeAreaTop: CGFloat,
        leftAreaWidth: CGFloat?,
        rightAreaWidth: CGFloat?,
        visibleMinY: CGFloat
    ) {
        var notchSize: CGSize?
        if safeAreaTop > 0, let leftAreaWidth, let rightAreaWidth {
            notchSize = CGSize(width: frame.width - leftAreaWidth - rightAreaWidth, height: safeAreaTop)
        }
        self.frame = frame
        self.notchSize = notchSize
        self.visibleMinY = visibleMinY
    }
}

struct IndicatorLayout: Equatable, Sendable {
    enum Style: String, CaseIterable, Sendable {
        case notch
        case island
        case floating
    }

    static let sideWidth: CGFloat = 68
    static let seamOverlap: CGFloat = 1
    /// The notch shape's top corners curve outward this far on each side of its black body
    static let notchFlare: CGFloat = 6
    /// A camera cutout narrower than this many menu bar heights is a Dynamic Island. A notch is five or more.
    static let islandAspectLimit: CGFloat = 3
    /// How far macOS widens its island past each side of the camera while the microphone is on, measured on the 2026 MacBook Pro
    static let islandSpreadLeading: CGFloat = 41
    static let islandSpreadTrailing: CGFloat = 52
    static let islandGap: CGFloat = 8
    static let islandTopInset: CGFloat = 4
    static let islandWingInset: CGFloat = 12
    static let islandRadius: CGFloat = 22
    /// The resting island starts this share of the menu bar height below the screen edge
    static let islandRestingTop: CGFloat = 0.2
    static let pillSize = CGSize(width: 108, height: 32)
    static let pillGap: CGFloat = 8
    static let bottomGap: CGFloat = 16
    static let shadowMargin: CGFloat = 16
    static let dropShadowRoom: CGFloat = 32

    let style: Style
    let panelFrame: CGRect
    /// Where the black shape rests before it opens: on the notch, or hidden behind the island
    let collapsedFrame: CGRect
    /// The outer edge of each wing that stays empty, because the shape curves there
    let wingInset: CGFloat

    static let previewWidth: CGFloat = 320
    static let previewHeight: CGFloat = 120

    var windowFrame: CGRect {
        let width = max(panelFrame.width + 2 * Self.dropShadowRoom, Self.previewWidth + 2 * Self.shadowMargin)
        return CGRect(
            x: panelFrame.midX - width / 2,
            y: style == .floating ? panelFrame.minY : panelFrame.minY - Self.previewHeight,
            width: width,
            height: panelFrame.height + Self.previewHeight + topInset
        )
    }

    /// The gap between the screen edge and a floating island capsule. The window covers it, so a glow isn't cut off.
    var topInset: CGFloat { style == .island ? Self.islandTopInset : 0 }

    var dropSensorFrame: CGRect {
        style == .floating ? panelFrame : panelFrame.insetBy(dx: Self.sideWidth, dy: 0)
    }

    static func make(screen: ScreenMetrics) -> IndicatorLayout {
        guard let notch = screen.notchSize else { return floating(screen: screen) }
        if notch.width < islandAspectLimit * notch.height { return island(screen: screen, camera: notch) }
        let size = CGSize(width: notch.width + 2 * sideWidth, height: notch.height)
        let panel = CGRect(
            x: screen.frame.midX - size.width / 2,
            y: screen.frame.maxY - size.height,
            width: size.width,
            height: size.height
        )
        return IndicatorLayout(
            style: .notch,
            panelFrame: panel,
            collapsedFrame: panel.insetBy(dx: sideWidth - seamOverlap, dy: 0),
            wingInset: notchFlare
        )
    }

    /// A capsule in the menu bar that wraps the island, with a wing on each side of the width macOS grows it to
    private static func island(screen: ScreenMetrics, camera: CGSize) -> IndicatorLayout {
        let cameraMinX = screen.frame.midX - camera.width / 2
        let minX = cameraMinX - islandSpreadLeading - islandGap - sideWidth
        let maxX = cameraMinX + camera.width + islandSpreadTrailing + islandGap + sideWidth
        let restingTop = (islandRestingTop * camera.height).rounded(.up)
        return IndicatorLayout(
            style: .island,
            panelFrame: CGRect(
                x: minX,
                y: screen.frame.maxY - camera.height,
                width: maxX - minX,
                height: camera.height - islandTopInset
            ),
            collapsedFrame: CGRect(
                x: cameraMinX + seamOverlap,
                y: screen.frame.maxY - camera.height + 2 * seamOverlap,
                width: camera.width - 2 * seamOverlap,
                height: camera.height - restingTop - 3 * seamOverlap
            ),
            wingInset: islandWingInset
        )
    }

    private static func floating(screen: ScreenMetrics) -> IndicatorLayout {
        let pill = CGRect(
            x: screen.frame.midX - pillSize.width / 2,
            y: screen.visibleMinY + bottomGap,
            width: pillSize.width,
            height: pillSize.height
        )
        let panel = pill.insetBy(dx: -shadowMargin, dy: -shadowMargin)
        return IndicatorLayout(style: .floating, panelFrame: panel, collapsedFrame: panel, wingInset: 0)
    }
}

enum ScreenChoice {
    static func index(containing windowFrame: CGRect, in screenFrames: [CGRect]) -> Int? {
        var best: (index: Int, area: CGFloat)?
        for (index, frame) in screenFrames.enumerated() {
            let overlap = frame.intersection(windowFrame)
            let area = overlap.isNull ? 0 : overlap.width * overlap.height
            if area > (best?.area ?? 0) { best = (index, area) }
        }
        return best?.index
    }
}

enum LevelBarsGeometry {
    static let barCount = 10
    static let barWidth: CGFloat = 3
    static let barSpacing: CGFloat = 2
    static let minHeight: CGFloat = 2
    static let maxHeight: CGFloat = 20
    static let secondsPerBar = 0.1
    static let loudnessExponent = 0.7
    static let trailingInset: CGFloat = 6
    static let pitch = barWidth + barSpacing
    static let visibleWidth = CGFloat(barCount) * pitch - barSpacing
    static let taperWidth = visibleWidth / 3

    static func height(level: Float, taper: CGFloat) -> CGFloat {
        minHeight + (maxHeight - minHeight) * loudness(level) * taper
    }

    static func taper(slot: Int, time: Double) -> CGFloat {
        let center = CGFloat(slot - 1) * pitch + barWidth / 2 + scrollOffset(time: time)
        let progress = min(max(center / taperWidth, 0), 1)
        return progress * progress * (3 - 2 * progress)
    }

    static func scrollOffset(time: Double) -> CGFloat {
        let progress = time / secondsPerBar
        return -CGFloat(progress - progress.rounded(.down)) * pitch
    }

    static func sampleWindow(slot: Int, time: Double) -> ClosedRange<Double> {
        let tickEnd = ((time / secondsPerBar).rounded(.down) + 1 - Double(barCount - slot)) * secondsPerBar
        return (tickEnd - secondsPerBar)...min(tickEnd, time)
    }

    private static func loudness(_ level: Float) -> CGFloat {
        CGFloat(pow(Double(min(max(level, 0), 1)), loudnessExponent))
    }
}
