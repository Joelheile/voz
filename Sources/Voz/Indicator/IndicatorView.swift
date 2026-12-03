import LucideSwift
import Observation
import SwiftUI

enum IndicatorMotion {
    static let open = Animation.spring(duration: 0.22, bounce: 0.15)
    static let close = Animation.spring(duration: 0.2, bounce: 0)
    static let reducedMotion = Animation.easeInOut(duration: 0.2)
    static let stateSwap = Animation.snappy(duration: 0.25)
    static let contentEnter = Animation.spring(duration: 0.22, bounce: 0.1)
    static let contentExit = Animation.easeOut(duration: 0.1)
    static let previewUpdate = Animation.smooth(duration: 0.14)
    static let leadingDelay = 0.06
    static let trailingDelay = 0.0
    static let enterBlur: CGFloat = 8
    static let exitBlur: CGFloat = 4
    static let hiddenScaleX: CGFloat = 0.4
    static let hiddenScaleY: CGFloat = 0.85
    static let pillExit = Animation.easeOut(duration: 0.15)
    static let pillHiddenScale: CGFloat = 0.9
    static let pillHiddenOffset: CGFloat = 6
    static let glow = Animation.easeOut(duration: 0.2)
}

struct NotchContentEffect: ViewModifier {
    let blur: CGFloat
    let scale: CGSize
    let opacity: Double
    let anchor: UnitPoint

    func body(content: Content) -> some View {
        content
            .blur(radius: blur)
            .scaleEffect(x: scale.width, y: scale.height, anchor: anchor)
            .opacity(opacity)
    }
}

extension AnyTransition {
    static func notchContent(anchor: UnitPoint, delay: Double) -> AnyTransition {
        let visible = NotchContentEffect(blur: 0, scale: CGSize(width: 1, height: 1), opacity: 1, anchor: anchor)
        let hidden = { (blur: CGFloat) in
            NotchContentEffect(
                blur: blur,
                scale: CGSize(width: IndicatorMotion.hiddenScaleX, height: IndicatorMotion.hiddenScaleY),
                opacity: 0,
                anchor: anchor
            )
        }
        return .asymmetric(
            insertion: AnyTransition.modifier(active: hidden(IndicatorMotion.enterBlur), identity: visible)
                .animation(IndicatorMotion.contentEnter.delay(delay)),
            removal: AnyTransition.modifier(active: hidden(IndicatorMotion.exitBlur), identity: visible)
                .animation(IndicatorMotion.contentExit)
        )
    }

    static var pill: AnyTransition {
        let hidden = AnyTransition.scale(scale: IndicatorMotion.pillHiddenScale, anchor: .bottom)
            .combined(with: .offset(y: IndicatorMotion.pillHiddenOffset))
            .combined(with: .opacity)
        return .asymmetric(
            insertion: hidden.animation(IndicatorMotion.open),
            removal: hidden.animation(IndicatorMotion.pillExit)
        )
    }
}

struct IndicatorView: View {
    let model: IndicatorModel
    let layout: IndicatorLayout
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var animation: Animation {
        if reduceMotion { return IndicatorMotion.reducedMotion }
        return model.isExpanded ? IndicatorMotion.open : IndicatorMotion.close
    }

    var body: some View {
        indicator
            .frame(width: layout.windowFrame.width, height: layout.windowFrame.height, alignment: layout.style == .floating ? .bottom : .top)
            .keyframeAnimator(initialValue: 0.0, trigger: model.shakeCount) { view, offset in
                view.offset(x: reduceMotion ? 0 : offset)
            } keyframes: { _ in
                KeyframeTrack {
                    CubicKeyframe(-5, duration: 0.05)
                    CubicKeyframe(5, duration: 0.08)
                    CubicKeyframe(-3, duration: 0.08)
                    CubicKeyframe(0, duration: 0.08)
                }
            }
    }

    @ViewBuilder private var indicator: some View {
        switch layout.style {
        case .notch, .island: notch
        case .floating: pill
        }
    }

    private func transition(anchor: UnitPoint, delay: Double) -> AnyTransition {
        reduceMotion ? .opacity.animation(IndicatorMotion.reducedMotion) : .notchContent(anchor: anchor, delay: delay)
    }

    private var isOpen: Bool { reduceMotion || model.isExpanded }
    private var surfaceWidth: CGFloat { isOpen ? layout.panelFrame.width : layout.collapsedFrame.width }

    /// Sizes the black shape to the panel when open and to the notch or resting island when closed
    private func placed(_ shape: some View) -> some View {
        let closed = layout.collapsedFrame
        let panel = layout.panelFrame
        return shape
            .padding(.top, isOpen ? 0 : panel.maxY - closed.maxY)
            .padding(.bottom, isOpen ? 0 : closed.minY - panel.minY)
            .frame(width: surfaceWidth)
            .offset(x: isOpen ? 0 : closed.midX - panel.midX)
    }

    private var isOfferingDrop: Bool { model.state == .dropTarget && model.isExpanded }

    private var dropGlow: DropGlow {
        if model.isInvitingDrop { return .invited }
        guard isOfferingDrop else { return .hidden }
        return model.isDropTargeted ? .targeted : .offered
    }


    private var showsPreview: Bool { model.isExpanded && (!model.preview.isEmpty || model.state == .dropTarget) }

    private var surface: IndicatorSurface {
        IndicatorSurface(
            notch: NotchShape(
                topRadius: IndicatorLayout.notchFlare,
                bottomRadius: showsPreview ? 20 : model.isExpanded ? 14 : 10
            ),
            floats: layout.style == .island
        )
    }

    @ViewBuilder private var preview: some View {
        if model.state == .dropTarget {
            DropPrompt(isTargeted: model.isDropTargeted, showsIcons: layout.style == .floating)
        } else {
            TranscriptPreview(text: model.preview)
                .onGeometryChange(for: CGRect.self, of: { $0.frame(in: .global) }) { model.previewFrame = $0 }
        }
    }

    private var notch: some View {
        ZStack(alignment: .top) {
            VStack(spacing: 0) {
                HStack(spacing: 0) {
                    wing(alignment: .trailing, anchor: .trailing, delay: IndicatorMotion.leadingDelay) {
                        IndicatorLeading(model: model)
                    }
                    Spacer(minLength: layout.collapsedFrame.width)
                    wing(alignment: .leading, anchor: .leading, delay: IndicatorMotion.trailingDelay) {
                        IndicatorTrailing(model: model, style: layout.style)
                    }
                }
                .frame(height: layout.panelFrame.height)
                if showsPreview {
                    preview
                        .padding(.horizontal, layout.wingInset + 14)
                        .padding(.top, 2)
                        .padding(.bottom, 14)
                        .transition(transition(anchor: .top, delay: 0))
                }
            }
            .frame(width: layout.panelFrame.width)
            .background { placed(surface.fill(.black)) }
            .overlay {
                if model.state == .dropTarget {
                    placed(surface.stroke(LinearGradient(colors: [.clear, Theme.accent], startPoint: .top, endPoint: .bottom), lineWidth: 3))
                        .animation(IndicatorMotion.glow) { $0.opacity(dropGlow.rim) }
                        .transition(glowExit)
                }
            }
            .mask { placed(surface) }
            .background {
                if model.state == .dropTarget {
                    placed(surface.fill(.black))
                        .animation(IndicatorMotion.glow) { $0.dropGlow(dropGlow) }
                        .transition(glowExit)
                }
            }
            if layout.style == .notch {
                Rectangle()
                    .fill(.black)
                    .frame(width: max(surfaceWidth - 2 * IndicatorLayout.notchFlare, 0), height: 1)
            }
        }
        .padding(.top, layout.topInset)
        .opacity(reduceMotion && !model.isExpanded ? 0 : 1)
        .animation(animation, value: model.isExpanded)
        .animation(previewAnimation, value: model.preview)
        .opensActivity(model)
    }

    private var glowExit: AnyTransition { .opacity.animation(IndicatorMotion.glow) }

    private var previewAnimation: Animation {
        reduceMotion ? IndicatorMotion.reducedMotion : IndicatorMotion.previewUpdate
    }

    private var pill: some View {
        VStack(spacing: IndicatorLayout.pillGap) {
            if showsPreview {
                preview
                    .padding(14)
                    .frame(width: IndicatorLayout.previewWidth)
                    .background {
                        floatingSurface(RoundedRectangle(cornerRadius: 16))
                            .animation(IndicatorMotion.glow) { $0.dropGlow(dropGlow) }
                    }
                    .transition(reduceMotion ? .opacity.animation(IndicatorMotion.reducedMotion) : .pill)
            }
            if model.state != .dropTarget { pillBody }
        }
        .padding(.bottom, IndicatorLayout.shadowMargin)
        .animation(previewAnimation, value: model.preview)
    }

    private func floatingSurface(_ shape: some InsettableShape) -> some View {
        ZStack {
            shape.fill(.black).shadow(color: .black.opacity(0.25), radius: 8, y: 3)
            Color.clear.hud(shape)
        }
    }

    private var pillBody: some View {
        ZStack {
            if model.isExpanded {
                floatingSurface(Capsule())
                .transition(reduceMotion ? .opacity.animation(IndicatorMotion.reducedMotion) : .pill)
            }
            HStack(spacing: 0) {
                revealed(anchor: .trailing, delay: IndicatorMotion.leadingDelay) {
                    IndicatorLeading(model: model)
                }
                Spacer(minLength: 0)
                revealed(anchor: .leading, delay: IndicatorMotion.trailingDelay) {
                    IndicatorTrailing(model: model, style: layout.style)
                }
                .frame(width: LevelBarsGeometry.visibleWidth + LevelBarsGeometry.trailingInset)
            }
            .padding(.leading, 14)
            .padding(.trailing, 8)
        }
        .frame(width: IndicatorLayout.pillSize.width, height: IndicatorLayout.pillSize.height)
        .animation(animation, value: model.isExpanded)
        .opensActivity(model)
    }

    private func revealed<Content: View>(
        anchor: UnitPoint,
        delay: Double,
        @ViewBuilder content: () -> Content
    ) -> some View {
        ZStack {
            if model.isExpanded {
                content().transition(transition(anchor: anchor, delay: delay))
            }
        }
    }

    private func wing<Content: View>(
        alignment: Alignment,
        anchor: UnitPoint,
        delay: Double,
        @ViewBuilder content: () -> Content
    ) -> some View {
        revealed(anchor: anchor, delay: delay, content: content)
        .frame(width: IndicatorLayout.sideWidth - layout.wingInset)
        .frame(width: IndicatorLayout.sideWidth, alignment: alignment)
    }
}

struct DropGlow {
    static let hidden = DropGlow(rim: 0, accent: 0, accentRadius: 0, depth: 0, depthRadius: 0, depthY: 0)
    static let invited = DropGlow(rim: 1, accent: 1, accentRadius: 20, depth: 0, depthRadius: 0, depthY: 0)
    static let offered = DropGlow(rim: 0, accent: 0, accentRadius: 0, depth: 0.3, depthRadius: 14, depthY: 6)
    static let targeted = DropGlow(rim: 0, accent: 0, accentRadius: 0, depth: 0.55, depthRadius: 22, depthY: 10)

    let rim: Double
    let accent: Double
    let accentRadius: CGFloat
    let depth: Double
    let depthRadius: CGFloat
    let depthY: CGFloat
}

extension View {
    func opensActivity(_ model: IndicatorModel) -> some View {
        contentShape(Rectangle()).onTapGesture {
            if model.state == .activity { model.onOpen() }
        }
    }

    func dropGlow(_ glow: DropGlow) -> some View {
        shadow(color: Theme.accent.opacity(glow.accent), radius: glow.accentRadius / 4)
            .shadow(color: Theme.accent.opacity(glow.accent), radius: glow.accentRadius)
            .shadow(color: .black.opacity(glow.depth), radius: glow.depthRadius, y: glow.depthY)
    }
}

enum IndicatorState: Equatable {
    case recording
    case transcribing
    case done
    case discarded
    case failed
    case dropTarget
    case activity
}

@MainActor
@Observable
final class IndicatorModel {
    var state = IndicatorState.recording
    var isExpanded = false
    var shakeCount = 0
    var recordingStart = Date.now
    var recordingEnd: Date?
    var preview = ""
    var isDropTargeted = false
    var isInvitingDrop = false
    var progress: Double?
    var canCancel = false
    var isHovering = false
    var live: LiveStatus?
    var canStop = false
    @ObservationIgnored var previewFrame = CGRect.zero
    @ObservationIgnored var onCancel: () -> Void = {}
    @ObservationIgnored var onOpen: () -> Void = {}
    @ObservationIgnored var onStop: () -> Void = {}
    @ObservationIgnored var levels = LevelHistory()
}

struct IndicatorLeading: View {
    let model: IndicatorModel

    var body: some View {
        if model.state == .dropTarget {
            Icon(.audioLines, size: 15, strokeWidth: 2)
                .foregroundStyle(.primary.opacity(0.9))
        } else {
            timer
        }
    }

    private var timerOpacity: Double {
        return model.state == .recording || model.state == .activity ? 0.9 : 0.4
    }

    private var timer: some View {
        Text(
            timerInterval: model.recordingStart...model.recordingStart.addingTimeInterval(24 * 3600),
            pauseTime: model.recordingEnd,
            countsDown: false,
            showsHours: false
        )
        .font(.ui(12, weight: .medium))
        .monospacedDigit()
        .foregroundStyle(.primary.opacity(timerOpacity))
        .animation(.easeOut(duration: 0.2), value: model.state)
    }
}

struct IndicatorTrailing: View {
    let model: IndicatorModel
    let style: IndicatorLayout.Style
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            switch model.state {
            case .recording, .discarded:
                LevelBars(model: model).transition(swap)
            case .transcribing:
                if model.canCancel {
                    FileProgress(model: model, style: style).transition(swap)
                } else {
                    ProgressDots().transition(swap)
                }
            case .done:
                ResultSymbol(icon: .check, color: Theme.success, effect: .reveal).transition(swap)
            case .failed:
                ResultSymbol(icon: .triangleExclamationPoint, color: Theme.failure, effect: .bounce).transition(swap)
            case .dropTarget:
                DropArrow(isTargeted: model.isDropTargeted).transition(swap)
            case .activity:
                if model.isHovering, model.canStop {
                    ActivityControls(model: model).transition(swap)
                } else if !model.canStop {
                    ProgressDots().transition(swap)
                } else if model.live?.stalled == true {
                    ResultSymbol(icon: .triangleExclamationPoint, color: Theme.failure, effect: .bounce)
                        .help("Voz can't hear the meeting and is reconnecting")
                        .transition(swap)
                } else if model.live?.running == true {
                    ActivityLevel(model: model).transition(swap)
                } else {
                    Icon(.audioLines, size: 15, strokeWidth: 2)
                        .foregroundStyle(.primary.opacity(model.isHovering ? 1 : 0.6))
                        .animation(Theme.Motion.hover, value: model.isHovering)
                        .transition(swap)
                }
            }
        }
        .animation(reduceMotion ? IndicatorMotion.reducedMotion : IndicatorMotion.stateSwap, value: model.state)
        .animation(reduceMotion ? IndicatorMotion.reducedMotion : IndicatorMotion.stateSwap, value: model.live?.stalled)
        .animation(reduceMotion ? IndicatorMotion.reducedMotion : IndicatorMotion.stateSwap, value: model.live?.running)
        .animation(reduceMotion ? IndicatorMotion.reducedMotion : IndicatorMotion.stateSwap, value: model.isHovering)
    }

    private var swap: AnyTransition {
        reduceMotion ? .opacity : AnyTransition(.blurReplace)
    }
}

/// The meeting's sound as one Lucide icon that brightens while someone speaks
struct ActivityLevel: View {
    let model: IndicatorModel

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 15)) { _ in
            Icon(.audioLines, size: 15)
                .foregroundStyle(Theme.accent)
                .opacity(0.45 + 0.55 * Double(min(1, model.levels.latest)))
        }
        .padding(.trailing, LevelBarsGeometry.trailingInset)
    }
}

/// Stop for a running activity, such as a meeting. They show while the pointer is on the notch.
struct ActivityControls: View {
    let model: IndicatorModel

    var body: some View {
        HStack(spacing: 4) {
            if model.canStop {
                control(.square, help: "Stop", color: Theme.recording, action: model.onStop)
            }
        }
    }

    private func control(_ icon: LucideIconName, help: String, color: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Icon(icon, size: 15)
                .foregroundStyle(color)
                .frame(width: 24, height: 24)
                .contentShape(Rectangle())
        }
        .buttonStyle(.pressable(0.9))
        .help(help)
        .accessibilityLabel(help)
    }
}

struct DropPrompt: View {
    let isTargeted: Bool
    let showsIcons: Bool

    var body: some View {
        HStack(spacing: 0) {
            if showsIcons {
                Icon(.audioLines, size: 15, strokeWidth: 2)
                    .foregroundStyle(.primary.opacity(isTargeted ? 1 : 0.6))
            }
            Text("Drop to transcribe")
                .font(.ui(13))
                .foregroundStyle(.primary.opacity(isTargeted ? 1 : 0.7))
                .frame(maxWidth: .infinity)
            if showsIcons { DropArrow(isTargeted: isTargeted) }
        }
        .animation(IndicatorMotion.glow, value: isTargeted)
    }
}

struct DropArrow: View {
    let isTargeted: Bool

    var body: some View {
        Icon(.arrowDown, size: 15, strokeWidth: 2.25)
            .foregroundStyle(.primary.opacity(isTargeted ? 1 : 0.6))
            .animation(IndicatorMotion.glow, value: isTargeted)
    }
}
